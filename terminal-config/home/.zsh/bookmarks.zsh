#!/bin/zsh
# ============================================================================
# Bookmark System (v2: tags, per-machine scope, remote bookmarks)
# ============================================================================
# Main command (bm) with subcommands:
#   bm                        Interactive fzf menu (with preview)
#   bm <name>                 Jump (local: cd; remote: ssh into host at path)
#   bm <name> <target>        Save. target = /path | . | host:/path | host:
#   bm <name> . --tag a,b     Save current dir with tags
#   bm <name> . --here        Save, visible only on THIS machine
#   bm .                      Quick save (uses folder name)
#   bm list | ls [tag] [--all]  List (filter by tag; --all shows other machines')
#   bm tag <name> <a,b>       Set tags        bm untag <name>   Clear tags
#   bm tags                   Tags with counts
#   bm scope <name> here|any|<host>   Which machine(s) see this bookmark
#   bm tabs <tag> [--claude] [--dry]  One iTerm2 tab per bookmark with that tag
#   bm help | stats | check | edit | back | prune
#
# Standalone commands:
#   bml [tag] [--all]         List bookmarks + recent dirs from zoxide
#   bmrm <name>               Remove bookmark
#   bmrename <old> <new>      Rename bookmark
#   bmcode <name>             Open in VS Code (remote: via Remote-SSH)
#   bmhelp                    Show help
#
# File format (v2, pipe-delimited, one per line):
#   name|target|count|timestamp|tags|scope
#   target : /abs/path            local directory
#            host:/abs/path       remote, host is an ssh config Host alias
#            host:                remote, home directory
#   tags   : comma list, may be empty
#   scope  : any | <short hostname, lowercase>
# A v1 file (name:path:count:timestamp) is migrated on first load; the
# original is kept as bookmarks.txt.v1-<date>.
#
# Where a bookmark works (2026-09-20, after Mark found one merged list of
# every Mac's bookmarks hard to read):
#   - A local path is machine-specific, so saving one scopes it to THIS Mac
#     unless you say --any (a repo you have cloned on every Mac).
#   - A remote host:/path works from anywhere, so it is scope any.
#   - The list is grouped: THIS MAC / OTHER MACS / REMOTE HOSTS, each entry
#     tagged @studio, @mbp or @host.
#   - `bm <name>` for something on the OTHER Mac ssh's you there, into that
#     directory, using the BM_HOST_SSH alias for that machine. So every
#     bookmark works from every Mac; the grouping only tells you how.
#
# Safety rules (each one closed a reviewed bug, 2026-09-19):
#   - Every field is validated before it is written: no '|', newline or tab
#     anywhere; names also reject ','. That holds for save, tag, scope, rename.
#   - awk gets user data through ENVIRON[], never -v: -v expands backslash
#     escapes and turned "a\b" into "a" + backspace.
#   - Rewrites take a lock and use a temp file in the same directory, so two
#     shells jumping at once cannot lose each other's write.
#   - Remote hosts must match [A-Za-z0-9][A-Za-z0-9._-]* (no leading dash: ssh
#     would read it as an option) and remote paths are single-quote-escaped
#     before they reach the remote shell.
#   - Jumps honour scope. A bookmark scoped to another machine is listed only
#     with --all and is never jumped to from here.
#   - Never use 'path' as a variable (breaks ZSH $PATH); 'command' prefix
#     bypasses aliases.
# ============================================================================

# -- Respect a pre-set location (tests point these at a temp dir)
BOOKMARKS_FILE="${BOOKMARKS_FILE:-${HOME}/.zsh/bookmarks.txt}"
BOOKMARK_STACK="${BOOKMARK_STACK:-${HOME}/.zsh/bookmark_stack.txt}"
_BM_RESERVED=(list ls help -h stats check back edit prune tag untag tags scope tabs)

[[ -d "${BOOKMARKS_FILE:h}" ]] || command mkdir -p "${BOOKMARKS_FILE:h}"
[[ -f "$BOOKMARKS_FILE" ]] || command touch "$BOOKMARKS_FILE"
[[ -f "$BOOKMARK_STACK" ]] || command touch "$BOOKMARK_STACK"

zmodload zsh/system 2>/dev/null

# ============================================================================
# Internals
# ============================================================================

# -- Short lowercase hostname, the key used for per-machine scope.
# -- macOS renames a Mac to "<name>-2" on its own when Bonjour sees a name
# -- clash; on 2026-12-14 the Studio became marks-mac-studio-2 and bm ssh'd
# -- to itself. Fold a "-N" suffix back, but only onto a known Mac, and never
# -- when the full name is a known Mac in its own right (build and build-2).
_bm_host() {
   local h base
   h="$(command hostname -s 2>/dev/null | command tr '[:upper:]' '[:lower:]')"
   base="${h%-<->}"
   if [[ "$base" != "$h" && -z "${BM_HOST_LABELS[$h]:-}" && -n "${BM_HOST_LABELS[$base]:-}" ]]; then
      h="$base"
   fi
   echo "$h"
}

# -- Mark's machines: short label for display, and the ssh alias that reaches
# -- each one from the others. Override or extend in ~/.zshrc_local:
# --    BM_HOST_LABELS[my-new-mac]=mini; BM_HOST_SSH[my-new-mac]=mini
typeset -gA BM_HOST_LABELS BM_HOST_SSH
(( ${#BM_HOST_LABELS} )) || BM_HOST_LABELS=(marks-mac-studio studio marks-macbook-pro mbp)
(( ${#BM_HOST_SSH} ))    || BM_HOST_SSH=(marks-mac-studio studio marks-macbook-pro macbook)

# -- Display label for a scope: "any" stays "any", known hosts get their label
_bm_label() {
   local scope="$1"
   [[ -z "$scope" || "$scope" == "any" ]] && { echo "any"; return; }
   echo "${BM_HOST_LABELS[$scope]:-$scope}"
}

# -- ssh alias for another Mac's scope, or nothing if we do not know it
_bm_ssh_alias() {
   echo "${BM_HOST_SSH[$1]:-}"
}

_bm_now() {
   command date +%s 2>/dev/null || python3 -c "import time; print(int(time.time()))"
}

# -- Reject characters that would break the record format.
# -- _bm_validate <what> <value>; prints the reason and returns 1 on failure.
_bm_validate() {
   local what="$1" value="$2"
   if [[ "$value" == *'|'* || "$value" == *$'\n'* || "$value" == *$'\t'* ]]; then
      echo "❌ $what cannot contain '|', newline or tab"
      return 1
   fi
   if [[ "$what" == "name" && ( -z "$value" || "$value" == *,* || "$value" == -* ) ]]; then
      echo "❌ name must be non-empty, cannot contain ',' and cannot start with '-'"
      return 1
   fi
   return 0
}

# -- Single-quote a string for a remote POSIX shell: every ' becomes '\''
# -- (close quote, escaped quote, reopen). Spelled out with variables so the
# -- backslash levels are unambiguous.
_bm_shquote() {
   local s="$1"
   local sq="'"
   local rep="'\\''"
   s="${s//$sq/$rep}"
   printf "'%s'" "$s"
}

# -- v1 (colon) -> v2 (pipe). Runs once; a v2 file always contains a pipe.
_bm_migrate() {
   [[ -s "$BOOKMARKS_FILE" ]] || return 0
   command grep -q '|' "$BOOKMARKS_FILE" && return 0
   local backup="${BOOKMARKS_FILE}.v1-$(command date +%Y%m%d-%H%M%S)"
   command cp "$BOOKMARKS_FILE" "$backup" || return 1
   local tmp
   tmp="$(command mktemp "${BOOKMARKS_FILE}.XXXXXX")" || return 1
   if command awk -F: 'NF >= 2 { printf "%s|%s|%s|%s||any\n", $1, $2, ($3 == "" ? 0 : $3), ($4 == "" ? 0 : $4) }' "$backup" > "$tmp"; then
      command chmod 644 "$tmp"
      command mv "$tmp" "$BOOKMARKS_FILE"
      echo "📚 bm: bookmarks migrated to v2 format (tags + scope). Backup: $backup"
   else
      command rm -f "$tmp"
      echo "❌ bm: migration failed; original left untouched"
      return 1
   fi
}
_bm_migrate

# -- Print the full line for an exact name, or nothing. Visible-only unless
# -- the second argument is "all".
_bm_get() {
   local name="$1" want="${2:-visible}" host
   host="$(_bm_host)"
   BM_N="$name" BM_ALL="$want" BM_HOST="$host" command awk -F'|' '
      $1 == ENVIRON["BM_N"] {
         scope = ($6 == "" ? "any" : $6)
         if (ENVIRON["BM_ALL"] == "all" || scope == "any" || scope == ENVIRON["BM_HOST"]) { print; exit }
      }' "$BOOKMARKS_FILE" 2>/dev/null
}

_bm_exists() {
   [[ -n "$(_bm_get "$1" all)" ]]
}

# -- Field accessors on a line: _bm_f <line> <n>  (zsh split, empties kept)
_bm_f() {
   local line="$1" n="$2"
   local -a parts
   parts=("${(@s:|:)line}")
   print -r -- "${parts[$n]}"
}

# -- Remote targets look like host:/path or host: and never start with /
_bm_is_remote() {
   [[ "$1" == *:* && "$1" != /* ]]
}

# -- Host alias must be safe to hand to ssh as a bare argument: starts with a
# -- letter or digit, and holds nothing outside [A-Za-z0-9._-]. Written without
# -- extendedglob (the `#` quantifier needs it and it is off by default).
_bm_valid_host() {
   [[ -n "$1" && "$1" == [A-Za-z0-9]* && "$1" != *[^A-Za-z0-9._-]* ]]
}

# -- Visible on this machine: scope any, or scope == this host
_bm_visible() {
   local scope="$1"
   [[ -z "$scope" || "$scope" == "any" || "$scope" == "$(_bm_host)" ]]
}

# -- One mark per entry: ✓ local dir here, ✗ missing here, ⇄ reached by ssh
# -- (a remote host, or a path that lives on another Mac)
_bm_status_mark() {
   local target="$1" scope="${2:-any}"
   if _bm_is_remote "$target"; then
      echo "⇄"
   elif ! _bm_visible "$scope"; then
      echo "⇄"
   elif [[ -d "$target" ]]; then
      echo "✓"
   else
      echo "✗"
   fi
}

# -- Which group an entry belongs to for display: here | other | remote,
# -- or nothing for a remote bookmark scoped to another Mac (e.g. the
# -- MacBook's "studio-tools" pointing at this very machine).
_bm_group() {
   local target="$1" scope="${2:-any}"
   if _bm_is_remote "$target"; then
      _bm_visible "$scope" && echo remote
   elif _bm_visible "$scope"; then
      echo here
   else
      echo other
   fi
}

# -- Rows for listing: filtered by tag and scope, sorted by use count.
# -- Usage: _bm_rows [tag] [--all]
_bm_rows() {
   local tag="" show_all=0 a
   for a in "$@"; do
      case "$a" in
         --all) show_all=1 ;;
         *)     tag="$a" ;;
      esac
   done
   local host
   host="$(_bm_host)"
   command sort -t'|' -k3,3nr "$BOOKMARKS_FILE" | BM_TAG="$tag" BM_ALL="$show_all" BM_HOST="$host" command awk -F'|' '
      NF < 2 { next }
      {
         scope = ($6 == "" ? "any" : $6)
         if (ENVIRON["BM_ALL"] != "1" && scope != "any" && scope != ENVIRON["BM_HOST"]) next
         if (ENVIRON["BM_TAG"] != "") {
            n = split($5, t, ",")
            hit = 0
            for (i = 1; i <= n; i++) if (t[i] == ENVIRON["BM_TAG"]) hit = 1
            if (!hit) next
         }
         print
      }'
}

# -- Locked, atomic rewrite. $1 = awk program text; the program reads the
# -- current file and prints the new one. Locks BOOKMARKS_FILE.lock, writes
# -- a temp file in the same directory, sets mode 644, renames into place.
_bm_rewrite() {
   local prog="$1" lockfd tmp rc=0
   local lockfile="${BOOKMARKS_FILE}.lock"
   if (( $+builtins[zsystem] )); then
      # -- zsystem flock opens an EXISTING file; it will not create one
      [[ -f "$lockfile" ]] || : > "$lockfile"
      zsystem flock -t 5 -f lockfd "$lockfile" 2>/dev/null || { echo "❌ bm: could not lock $lockfile"; return 1; }
   fi
   tmp="$(command mktemp "${BOOKMARKS_FILE}.XXXXXX")" || { echo "❌ bm: mktemp failed"; rc=1; }
   if [[ $rc -eq 0 ]]; then
      if command awk -F'|' "$prog" "$BOOKMARKS_FILE" > "$tmp"; then
         command chmod 644 "$tmp"
         command mv "$tmp" "$BOOKMARKS_FILE" || rc=1
      else
         command rm -f "$tmp"
         echo "❌ bm: rewrite failed, file untouched"
         rc=1
      fi
   fi
   [[ -n "$lockfd" ]] && zsystem flock -u "$lockfd" 2>/dev/null
   return $rc
}

# -- Replace the line for <name> with <newline>, or append if absent.
# -- `local -x` exports for the call's duration so awk sees them in ENVIRON;
# -- a VAR=x prefix on a FUNCTION call is not exported to children in zsh.
_bm_put() {
   local -x BM_N="$1" BM_REPL="$2"
   _bm_rewrite '
      $1 == ENVIRON["BM_N"] { if (!done) { print ENVIRON["BM_REPL"]; done = 1 }; next }
      { print }
      END { if (!done) print ENVIRON["BM_REPL"] }'
}

_bm_delete_line() {
   local -x BM_N="$1"
   _bm_rewrite '$1 != ENVIRON["BM_N"]'
}

# -- Warn if a remote host alias is not in ~/.ssh/config (still allowed)
_bm_check_host() {
   local host="$1"
   [[ -f "$HOME/.ssh/config" ]] || return 0
   command grep -qE "^Host[[:space:]]+(.*[[:space:]])?${host}([[:space:]]|$)" "$HOME/.ssh/config" && return 0
   echo "⚠️  '$host' is not a Host alias in ~/.ssh/config (ssh may still resolve it)"
}

# ============================================================================
# Main Command
# ============================================================================

bm() {
   if [[ -z "$1" ]]; then
      _bm_interactive
      return $?
   fi

   if [[ "$1" == "." && -z "$2" ]]; then
      _bm_save "$(basename "$(pwd)")" "."
      return $?
   fi

   case "$1" in
      list|ls)   shift; bml "$@"; return $? ;;
      help|-h)   _bm_help; return $? ;;
      stats)     bmstats; return $? ;;
      check)     bmcheck; return $? ;;
      back)      bmback; return $? ;;
      edit)      bmedit; return $? ;;
      prune)     _bm_prune; return $? ;;
      tag)       shift; _bm_tag "$@"; return $? ;;
      untag)     shift; _bm_tag "$1" ""; return $? ;;
      tags)      _bm_tags; return $? ;;
      scope)     shift; _bm_scope "$@"; return $? ;;
      tabs)      shift; _bm_tabs "$@"; return $? ;;
   esac

   if [[ -z "$2" ]]; then
      _bm_jump "$1"
      return $?
   fi

   _bm_save "$@"
}

# ============================================================================
# Help
# ============================================================================

_bm_help() {
   cat << 'EOF'
📚 Bookmark System - Quick Reference

JUMP / SAVE:
  bm                         Interactive fzf menu (preview: files + git status)
  bm <name>                  Jump. Here = cd. Other Mac or remote host = ssh into that dir
  bm <name> <path>           Save a local directory (scoped to THIS Mac)
  bm <name> . --any          Save current dir, and it exists on every Mac (git clone)
  bm .                       Quick save (uses folder name)
  bm <name> host:/path       Save a REMOTE directory (host = ssh config alias)
  bm <name> host:            Remote home directory
     ... --tag a,b           Tags on save
     ... --any               Present on all Macs      ... --scope <host|any>

WHERE THINGS ARE (the list is grouped):
  THIS MAC       ✓ local paths that exist here (✗ = missing here)
  OTHER MACS     ⇄ paths on the other Mac; bm <name> ssh's you there
  REMOTE HOSTS   ⇄ host:/path bookmarks (work Mac etc.)

FILTER / ORGANISE:
  bm ls [tag]                List, grouped; optional tag filter
  bm tag <name> <a,b>        Set tags           bm untag <name>   Clear tags
  bm tags                    Every tag with its count
  bm scope <name> here|any|<host>

TABS (iTerm2 only):
  bm tabs <tag>              One tab per bookmark with that tag, each in its folder
     ... --claude            Also start claude in each tab, named after the bookmark
     ... --dry               Show what would open, open nothing

MAINTAIN:
  bm stats | check | prune | edit | back | help

OTHER COMMANDS:
  bml [tag]                  List + zoxide recent dirs
  bmrm <name>                Remove             bmrename <old> <new>
  bmcode <name>              Open in VS Code (remote via Remote-SSH)

EXAMPLES:
  bm devtools ~/my-tools/hubers-devtools-system --any   # cloned on both Macs
  bm ace ~/.claude                                     # this Mac only
  bm wgit work-mac:/Users/mhubers/git --tag work        # remote host
  bm ls work
  bm wgit                    # ssh work-mac, lands in /Users/mhubers/git
  bm ace                     # from the other Mac: ssh's to this one, lands in ~/.claude
EOF
}

# ============================================================================
# Save
# ============================================================================

_bm_save() {
   local name="$1" target="$2"
   shift 2
   local tags="" scope="" scope_given=0
   while [[ $# -gt 0 ]]; do
      case "$1" in
         --tag|--tags) [[ -n "${2:-}" ]] || { echo "❌ $1 needs a value"; return 1; }; tags="$2"; shift 2 ;;
         --here)       scope="here"; scope_given=1; shift ;;
         --any)        scope="any"; scope_given=1; shift ;;
         --scope)      [[ -n "${2:-}" ]] || { echo "❌ --scope needs a value"; return 1; }; scope="$2"; scope_given=1; shift 2 ;;
         *)            echo "❌ Unknown option: $1"; return 1 ;;
      esac
   done

   _bm_validate name "$name" || return 1
   tags="${tags//[[:space:]]/}"
   _bm_validate tags "$tags" || return 1
   if [[ "$scope" == "here" ]]; then
      scope="$(_bm_host)"
      [[ -n "$scope" ]] || { echo "❌ --here: cannot determine this machine's hostname"; return 1; }
   fi
   scope="$(echo "$scope" | command tr '[:upper:]' '[:lower:]')"
   _bm_validate scope "$scope" || return 1

   if (( ${_BM_RESERVED[(I)$name]} )); then
      echo "⚠️  '$name' is a subcommand; 'bm $name' would run it instead of jumping"
      read -q "REPLY?   Continue anyway? (y/n) "; echo ""
      [[ "$REPLY" != "y" ]] && return 1
   fi

   if _bm_is_remote "$target"; then
      local host="${target%%:*}" rpath="${target#*:}"
      _bm_valid_host "$host" || { echo "❌ Remote host must be a plain ssh alias (letters, digits, . _ -), got: '$host'"; return 1; }
      [[ -z "$rpath" || "$rpath" == /* ]] || { echo "❌ Remote path must be absolute (or empty for home): $target"; return 1; }
      _bm_validate target "$target" || return 1
      _bm_check_host "$host"
   else
      if [[ "$target" == "." ]]; then
         target="$(pwd)"
      else
         target="${target/#\~/$HOME}"
         target="$(cd "$target" 2>/dev/null && pwd || echo "$target")"
      fi
      if [[ ! -d "$target" ]]; then
         echo "❌ Directory not found: $target"
         echo "💡 For a remote directory use host:/path"
         return 1
      fi
      _bm_validate target "$target" || return 1
   fi

   local existing count=0
   existing="$(_bm_get "$name" all)"
   if [[ -n "$existing" ]]; then
      echo "⚠️  Bookmark '$name' already exists:"
      echo "   Current: $(_bm_f "$existing" 2)"
      echo "   New:     $target"
      read -q "REPLY?   Update? (y/n) "; echo ""
      [[ "$REPLY" != "y" ]] && { echo "❌ Cancelled"; return 1; }
      count="$(_bm_f "$existing" 3)"
      [[ -z "$tags" ]] && tags="$(_bm_f "$existing" 5)"
      # -- keep the old scope unless the caller set one
      [[ $scope_given -eq 0 ]] && scope="$(_bm_f "$existing" 6)"
   fi
   # -- Default: a local path belongs to THIS Mac; a remote target works anywhere
   if [[ -z "$scope" ]]; then
      if _bm_is_remote "$target"; then
         scope="any"
      else
         scope="$(_bm_host)"
         [[ -n "$scope" ]] || scope="any"
      fi
   fi
   [[ "$count" == <-> ]] || count=0

   _bm_put "$name" "${name}|${target}|${count}|$(_bm_now)|${tags}|${scope}" || return 1
   local extra=""
   [[ -n "$tags" ]] && extra+="  tags: $tags"
   if _bm_is_remote "$target"; then
      extra+="  (remote host, works from any Mac)"
   elif [[ "$scope" == "any" ]]; then
      extra+="  (marked present on every Mac)"
   else
      extra+="  @$(_bm_label "$scope") only; from another Mac 'bm $name' will ssh here"
   fi
   echo "✅ Bookmarked: $name → $target${extra}"
   echo "   Jump with: bm $name"
}

# ============================================================================
# Tags and scope
# ============================================================================

_bm_tag() {
   local name="$1" tags="${2-}"
   [[ -z "$name" ]] && { echo "Usage: bm tag <name> <tag1,tag2>   |   bm untag <name>"; return 1; }
   local line
   line="$(_bm_get "$name" all)"
   [[ -z "$line" ]] && { echo "❌ Bookmark '$name' not found"; return 1; }
   tags="${tags//[[:space:]]/}"
   _bm_validate tags "$tags" || return 1
   _bm_put "$name" "${name}|$(_bm_f "$line" 2)|$(_bm_f "$line" 3)|$(_bm_f "$line" 4)|${tags}|$(_bm_f "$line" 6)" || return 1
   if [[ -n "$tags" ]]; then
      echo "✅ $name tags: $tags"
   else
      echo "✅ $name: tags cleared"
   fi
}

_bm_tags() {
   if [[ ! -s "$BOOKMARKS_FILE" ]]; then
      echo "📚 No bookmarks yet"
      return 0
   fi
   echo "🏷  Tags"
   echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
   command awk -F'|' '$5 != "" { n = split($5, t, ","); for (i = 1; i <= n; i++) c[t[i]]++ } END { for (k in c) printf "  %-16s %d\n", k, c[k] }' "$BOOKMARKS_FILE" | command sort
   local untagged
   untagged="$(command awk -F'|' 'NF >= 2 && $5 == "" { n++ } END { print n + 0 }' "$BOOKMARKS_FILE")"
   echo ""
   echo "  ($untagged untagged)   Filter: bm ls <tag>"
}

_bm_scope() {
   local name="$1" scope="$2"
   [[ -z "$name" || -z "$scope" ]] && { echo "Usage: bm scope <name> here|any|<host>"; return 1; }
   local line
   line="$(_bm_get "$name" all)"
   [[ -z "$line" ]] && { echo "❌ Bookmark '$name' not found"; return 1; }
   if [[ "$scope" == "here" ]]; then
      scope="$(_bm_host)"
      [[ -n "$scope" ]] || { echo "❌ here: cannot determine this machine's hostname"; return 1; }
   fi
   scope="$(echo "$scope" | command tr '[:upper:]' '[:lower:]')"
   _bm_validate scope "$scope" || return 1
   _bm_put "$name" "${name}|$(_bm_f "$line" 2)|$(_bm_f "$line" 3)|$(_bm_f "$line" 4)|$(_bm_f "$line" 5)|${scope}" || return 1
   echo "✅ $name scope: $scope"
}

# ============================================================================
# Tabs (iTerm2)
# ============================================================================

# -- One iTerm2 tab per bookmark that has <tag>, each sitting in its folder
# -- and named after its bookmark. The tabs are added to the window you are
# -- in. A new window is never opened: one that appears somewhere else on the
# -- screen is easy to miss.
# -- Usage: bm tabs <tag> [--claude] [--dry]
_bm_tabs() {
   local tag="" run_claude=0 dry=0 a
   for a in "$@"; do
      case "$a" in
         --claude) run_claude=1 ;;
         --dry)    dry=1 ;;
         -*)       echo "❌ Unknown option: $a"; return 1 ;;
         *)        tag="$a" ;;
      esac
   done
   [[ -n "$tag" ]] || { echo "Usage: bm tabs <tag> [--claude] [--dry]"; return 1; }

   # -- Only a folder that exists on this Mac can become a tab here. That
   # -- also leaves out remote bookmarks: host:/path is not a local folder.
   local line target
   local -a names targets
   while IFS= read -r line; do
      target="$(_bm_f "$line" 2)"
      [[ -d "$target" ]] || continue
      names+=("$(_bm_f "$line" 1)")
      targets+=("$target")
   done < <(_bm_rows "$tag" | command sort -t'|' -k1,1)

   (( ${#names} )) || { echo "❌ No bookmark on this Mac has the tag '$tag'. See: bm tags"; return 1; }

   local i
   if (( dry )); then
      echo "📋 Would open ${#names} tabs:"
      for (( i = 1; i <= ${#names}; i++ )); do
         printf "   %-22s %s\n" "${names[$i]}" "${targets[$i]}"
      done
      return 0
   fi

   # -- From any other terminal this would start iTerm2 and surprise you
   [[ "$TERM_PROGRAM" == "iTerm.app" ]] || { echo "❌ bm tabs only works from inside iTerm2"; return 1; }

   for (( i = 1; i <= ${#names}; i++ )); do
      _bm_open_tab "${names[$i]}" "${targets[$i]}" "$run_claude" || { echo "❌ Stopped at '${names[$i]}'"; return 1; }
   done
   echo "✅ Opened ${#names} tabs for tag '$tag'"
}

# -- Open one tab. The name and the command reach AppleScript as arguments.
# -- They are never pasted into the script text, so a quote in a folder name
# -- cannot break the script.
_bm_open_tab() {
   local name="$1" target="$2" run_claude="$3"
   local cmd="cd $(_bm_shquote "$target") && clear"
   (( run_claude )) && cmd+=" && claude --name $(_bm_shquote "$name")"
   command osascript \
      -e 'on run argv' \
      -e '   tell application "iTerm2"' \
      -e '      tell current window' \
      -e '         set newTab to (create tab with default profile)' \
      -e '         tell current session of newTab' \
      -e '            set name to (item 1 of argv)' \
      -e '            write text (item 2 of argv)' \
      -e '         end tell' \
      -e '      end tell' \
      -e '   end tell' \
      -e 'end run' \
      "$name" "$cmd" > /dev/null
}

# ============================================================================
# Jump
# ============================================================================

_bm_jump() {
   local name="$1"
   local line
   line="$(_bm_get "$name" all)"

   if [[ -z "$line" ]]; then
      # -- Fuzzy: case-insensitive substring on the NAME field only, every
      # -- entry (all of them are reachable: here by cd, elsewhere by ssh)
      local matches match_count
      matches="$(_bm_rows --all | BM_Q="$name" command awk -F'|' 'index(tolower($1), tolower(ENVIRON["BM_Q"])) > 0')"
      match_count="$(printf '%s' "$matches" | command grep -c '' 2>/dev/null)"
      if [[ "$match_count" -eq 1 ]]; then
         line="$matches"
         echo "🔍 Fuzzy matched: '$name' → '$(_bm_f "$line" 1)'"
      elif [[ "$match_count" -gt 1 ]]; then
         echo "🔍 Multiple matches for '$name':"
         printf '%s\n' "$matches" | while IFS='|' read -r n t c ts tg sc; do
            echo "   • $n → $t  @$(_bm_label "$sc")"
         done
         echo ""
         echo "💡 Be more specific or use: bm <TAB>"
         return 1
      fi
   fi

   if [[ -z "$line" ]]; then
      echo "❌ Bookmark '$name' not found"
      echo "💡 Create it: bm $name /path   or   bm $name .   or   bm $name host:/path"
      return 1
   fi

   local matched_name target count tags scope
   matched_name="$(_bm_f "$line" 1)"
   target="$(_bm_f "$line" 2)"
   count="$(_bm_f "$line" 3)"
   tags="$(_bm_f "$line" 5)"
   scope="$(_bm_f "$line" 6)"
   [[ "$count" == <-> ]] || count=0
   (( count++ ))
   _bm_put "$matched_name" "${matched_name}|${target}|${count}|$(_bm_now)|${tags}|${scope}"

   # -- A local path that lives on the OTHER Mac: turn it into a remote jump
   if ! _bm_is_remote "$target" && ! _bm_visible "$scope"; then
      local via
      via="$(_bm_ssh_alias "$scope")"
      if [[ -z "$via" ]]; then
         echo "❌ '$matched_name' is on $scope and I have no ssh alias for that machine"
         echo "   Add one: BM_HOST_SSH[$scope]=<ssh Host alias>  (in ~/.zshrc_local)"
         return 1
      fi
      echo "⇄  '$matched_name' is on $(_bm_label "$scope"); ssh $via → $target"
      target="${via}:${target}"
   fi

   if _bm_is_remote "$target"; then
      local host="${target%%:*}" rpath="${target#*:}"
      # -- The file is hand-editable and synced, so re-check the host here too
      _bm_valid_host "$host" || { echo "❌ Refusing to ssh to '$host' (not a plain host alias). Fix with: bm edit"; return 1; }
      echo "⇄  ssh $host${rpath:+ → $rpath}"
      # -- plain `ssh`, not `command ssh`: an ssh wrapper function or alias in
      # -- the user's shell should apply here, and tests stub it the same way
      if [[ -n "$rpath" ]]; then
         local q
         q="$(_bm_shquote "$rpath")"
         ssh -t -- "$host" "cd -- $q 2>/dev/null || echo '-ERROR- no such dir on $host: '$q; exec \"\${SHELL:-/bin/sh}\" -l"
      else
         ssh -- "$host"
      fi
      return $?
   fi

   if [[ ! -d "$target" ]]; then
      echo "❌ Path no longer exists: $target"
      echo "💡 Remove with: bmrm $matched_name"
      return 1
   fi
   pwd > "$BOOKMARK_STACK"
   echo "📂 Jumping to: $target"
   cd -- "$target" || return 1
}

# ============================================================================
# Interactive fzf menu
# ============================================================================

_bm_interactive() {
   if ! command -v fzf &> /dev/null; then
      echo "💡 Install fzf for interactive bookmark selection"
      bml
      return 1
   fi
   if [[ ! -s "$BOOKMARKS_FILE" ]]; then
      echo "📚 No bookmarks yet!  Create one: bm name /path   or   bm name ."
      return 1
   fi

   # -- Tab-delimited rows: mark+where, name, target, tags. Every entry is
   # -- listed (here first, then the other Mac, then remote hosts) because
   # -- every entry can be jumped to.
   local rows line name target tags scope grp
   rows=""
   for grp in here other remote; do
      while IFS= read -r line; do
         [[ -z "$line" ]] && continue
         name="$(_bm_f "$line" 1)"; target="$(_bm_f "$line" 2)"; tags="$(_bm_f "$line" 5)"; scope="$(_bm_f "$line" 6)"
         [[ "$(_bm_group "$target" "$scope")" == "$grp" ]] || continue
         rows+="$(printf '%s @%s\t%s\t%s\t%s' "$(_bm_status_mark "$target" "$scope")" "$(_bm_label "$scope")" "$name" "$target" "${tags:--}")"$'\n'
      done < <(_bm_rows --all)
   done

   # -- Preview runs under $SHELL -c with no rc file, so keep it plain sh.
   local preview='t={3}; case "$t" in
      /*) if [ -d "$t" ]; then
            if command -v eza >/dev/null 2>&1; then eza -la --git --group-directories-first --color=always "$t" | head -40; else ls -la "$t" | head -40; fi
            echo; git -C "$t" status -sb 2>/dev/null | head -8
          else echo "✗ missing: $t"; fi ;;
      *)  echo "⇄ remote bookmark"; echo "host: ${t%%:*}"; echo "path: ${t#*:}"; echo; echo "Enter = ssh in" ;;
   esac'

   local selection
   selection="$(printf '%s' "$rows" | fzf --height=70% --reverse --delimiter='\t' \
      --with-nth=1,2,3,4 --tabstop=2 \
      --prompt='📚 Bookmark> ' --header='where  name  target  tags   (✓ here  ⇄ via ssh  ✗ missing here)' \
      --preview="$preview" --preview-window=right:55%:wrap)"
   [[ -z "$selection" ]] && return 1
   _bm_jump "$(printf '%s' "$selection" | command cut -f2)"
}

# ============================================================================
# List
# ============================================================================

bml() {
   local tag="" a
   for a in "$@"; do
      case "$a" in
         --all) ;;            # -- kept for muscle memory; every entry is listed now
         *)     tag="$a" ;;
      esac
   done
   local me
   me="$(_bm_label "$(_bm_host)")"
   local title="📚 Your Bookmarks  (you are on: $me)"
   [[ -n "$tag" ]] && title+="  (tag: $tag)"
   echo "$title"
   echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

   if [[ ! -s "$BOOKMARKS_FILE" ]]; then
      echo ""
      echo "  (no bookmarks yet)"
      echo "💡 Create one: bm name /path   or   bm .   or   bm name host:/path"
   else
      local grp header shown line name target count ts tags scope mark extra
      for grp in here other remote; do
         case "$grp" in
            here)   header="THIS MAC ($me)   ✓ cd   ✗ missing here" ;;
            other)  header="OTHER MACS   ⇄ bm <name> ssh's you there" ;;
            remote) header="REMOTE HOSTS   ⇄ ssh into host:/path" ;;
         esac
         shown=0
         while IFS= read -r line; do
            [[ -z "$line" ]] && continue
            name="$(_bm_f "$line" 1)"; target="$(_bm_f "$line" 2)"; count="$(_bm_f "$line" 3)"
            tags="$(_bm_f "$line" 5)"; scope="$(_bm_f "$line" 6)"
            [[ "$(_bm_group "$target" "$scope")" == "$grp" ]] || continue
            if [[ $shown -eq 0 ]]; then echo ""; echo "  $header"; shown=1; fi
            mark="$(_bm_status_mark "$target" "$scope")"
            extra=""
            [[ -n "$tags" ]] && extra+="  [$tags]"
            case "$grp" in
               here)   [[ "$scope" == "any" ]] && extra+="  (all Macs)" ;;
               other)  extra+="  @$(_bm_label "$scope")" ;;
            esac
            [[ "$count" == <-> && "$count" -gt 0 ]] && extra+="  (used $count)"
            printf "  %s %-18s → %s%s\n" "$mark" "$name" "$target" "$extra"
         done < <(_bm_rows --all ${tag:+"$tag"})
      done
      echo ""
      echo "💡 Jump: bm <name>  |  Tags: bm tags  |  Remove: bmrm <name>  |  Save here-only: bm n .   all Macs: bm n . --any"
   fi

   if command -v zoxide &> /dev/null && [[ -z "$tag" ]]; then
      echo ""
      echo "🕐 Recent Directories (from zoxide)"
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      zoxide query -l 2>/dev/null | command head -10 | while read -r dir; do
         [[ -d "$dir" ]] && printf "  %s\n" "$dir"
      done
      echo ""
      echo "💡 Jump: z <partial-path>  |  Promote: bm name <path>"
   fi
}

# ============================================================================
# Remove / Rename / Edit
# ============================================================================

bmrm() {
   [[ -z "$1" ]] && { echo "Usage: bmrm <name>"; return 1; }
   local line
   line="$(_bm_get "$1" all)"
   [[ -z "$line" ]] && { echo "❌ Bookmark '$1' not found"; return 1; }
   echo "🗑️  Remove bookmark '$1'?"
   echo "   Target: $(_bm_f "$line" 2)"
   read -q "REPLY?   Confirm? (y/n) "; echo ""
   [[ "$REPLY" != "y" ]] && { echo "❌ Cancelled"; return 1; }
   _bm_delete_line "$1" || return 1
   echo "✅ Removed: $1"
}

bmrename() {
   [[ -z "$1" || -z "$2" ]] && { echo "Usage: bmrename <old-name> <new-name>"; return 1; }
   _bm_validate name "$2" || return 1
   local line
   line="$(_bm_get "$1" all)"
   [[ -z "$line" ]] && { echo "❌ Bookmark '$1' not found"; return 1; }
   _bm_exists "$2" && { echo "❌ Bookmark '$2' already exists"; return 1; }
   # -- One locked rewrite: rename in place, nothing is lost if it fails
   local -x BM_N="$1" BM_REPL="${2}|$(_bm_f "$line" 2)|$(_bm_f "$line" 3)|$(_bm_f "$line" 4)|$(_bm_f "$line" 5)|$(_bm_f "$line" 6)"
   _bm_rewrite '$1 == ENVIRON["BM_N"] { print ENVIRON["BM_REPL"]; next } { print }' || return 1
   echo "✅ Renamed: $1 → $2"
}

bmedit() {
   local editor="${EDITOR:-vim}"
   echo "📝 Opening bookmarks in $editor"
   echo "   Format: name|target|count|timestamp|tags|scope"
   # -- ${=editor} word-splits, so EDITOR="code --wait" works
   ${=editor} "$BOOKMARKS_FILE" || { echo "❌ editor exited with an error"; return 1; }
   echo "✅ Done. Run 'bml' to see changes."
}

# ============================================================================
# Check / Prune / Stats / Back
# ============================================================================

bmcheck() {
   [[ -s "$BOOKMARKS_FILE" ]] || { echo "📚 No bookmarks to check"; return 0; }
   echo "🔍 Checking bookmark targets (remote ones are not probed)"
   echo ""
   local broken=0 valid=0 remote=0 malformed=0
   while IFS='|' read -r name target count ts tags scope extra; do
      [[ -z "$name" ]] && continue
      if [[ -n "$extra" || -z "$target" ]]; then
         echo "⚠️  $name → malformed record (bm edit to fix)"; (( malformed++ )); continue
      fi
      if _bm_is_remote "$target"; then
         echo "⇄  $name → $target"; (( remote++ ))
      elif [[ -d "$target" ]]; then
         echo "✅ $name → $target"; (( valid++ ))
      else
         echo "❌ $name → $target (missing)"; (( broken++ ))
      fi
   done < "$BOOKMARKS_FILE"
   echo ""
   echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
   echo "📊 $valid valid, $remote remote, $broken broken, $malformed malformed"
   [[ $broken -gt 0 ]] && echo "💡 Remove broken ones: bm prune"
   return 0
}

_bm_prune() {
   [[ -s "$BOOKMARKS_FILE" ]] || { echo "📚 No bookmarks to prune"; return 0; }
   local broken_names=()
   while IFS='|' read -r name target count ts tags scope rest; do
      [[ -z "$name" ]] && continue
      _bm_is_remote "$target" && continue
      # -- Only prune entries visible here: a path missing on this Mac may be
      # -- perfectly valid on the machine it was scoped to.
      _bm_visible "$scope" || continue
      if [[ ! -d "$target" ]]; then
         broken_names+=("$name")
         echo "❌ $name → $target"
      fi
   done < "$BOOKMARKS_FILE"
   if [[ ${#broken_names[@]} -eq 0 ]]; then
      echo "✅ All local bookmarks valid - nothing to prune"
      return 0
   fi
   echo ""
   read -q "REPLY?Remove ${#broken_names[@]} broken bookmark(s)? (y/n) "; echo ""
   [[ "$REPLY" != "y" ]] && { echo "❌ Cancelled"; return 1; }
   local n
   for n in "${broken_names[@]}"; do _bm_delete_line "$n"; done
   echo "✅ Removed ${#broken_names[@]} broken bookmark(s)"
}

bmstats() {
   [[ -s "$BOOKMARKS_FILE" ]] || { echo "📚 No bookmarks yet"; return 0; }
   echo "📊 Bookmark Statistics"
   echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
   echo ""
   command awk -F'|' 'NF >= 2 { total++; jumps += $3; if ($2 !~ /^\//) remote++; if ($6 != "" && $6 != "any") scoped++; if ($5 != "") tagged++ }
      END { printf "📚 Total bookmarks: %d   (%d remote, %d machine-scoped, %d tagged)\n🚀 Total jumps: %d\n", total, remote, scoped, tagged, jumps }' "$BOOKMARKS_FILE"
   echo ""
   echo "🏆 Most Used:"
   command sort -t'|' -k3,3nr "$BOOKMARKS_FILE" | command head -5 | while IFS='|' read -r name target count rest; do
      [[ "$count" == <-> && "$count" -gt 0 ]] && printf "   %-20s %d jumps\n" "$name" "$count"
   done
   echo ""
   echo "🕐 Recently Used:"
   command sort -t'|' -k4,4nr "$BOOKMARKS_FILE" | command head -5 | while IFS='|' read -r name target count ts rest; do
      if [[ "$ts" == <-> && "$ts" -gt 0 ]]; then
         printf "   %-20s %s\n" "$name" "$(command date -r "$ts" "+%Y-%m-%d" 2>/dev/null || command date -d "@$ts" "+%Y-%m-%d" 2>/dev/null || echo unknown)"
      else
         printf "   %-20s\n" "$name"
      fi
   done
}

bmback() {
   [[ -s "$BOOKMARK_STACK" ]] || { echo "❌ No previous location saved"; return 1; }
   local prev
   prev="$(command cat "$BOOKMARK_STACK")"
   [[ -d "$prev" ]] || { echo "❌ Previous directory no longer exists: $prev"; return 1; }
   echo "⬅️  Returning to: $prev"
   cd -- "$prev"
}

# ============================================================================
# VS Code
# ============================================================================

bmcode() {
   command -v code &> /dev/null || { echo "❌ VS Code 'code' command not found"; return 1; }
   [[ -z "$1" ]] && { echo "Usage: bmcode <name>"; return 1; }
   local line
   line="$(_bm_get "$1")"
   [[ -z "$line" ]] && { echo "❌ Bookmark '$1' not found (or scoped to another machine)"; return 1; }
   local target
   target="$(_bm_f "$line" 2)"
   if _bm_is_remote "$target"; then
      local host="${target%%:*}" rpath="${target#*:}"
      _bm_valid_host "$host" || { echo "❌ Refusing: '$host' is not a plain host alias"; return 1; }
      echo "⇄  Opening in VS Code via Remote-SSH: $host ${rpath:-~}"
      command code --remote "ssh-remote+${host}" "${rpath:-~}"
      return $?
   fi
   [[ -d "$target" ]] || { echo "❌ Path no longer exists: $target"; return 1; }
   echo "📂 Opening in VS Code: $target"
   command code "$target"
}

# ============================================================================
# Tab completion (only when the completion system is loaded)
# ============================================================================

_bm_names_desc() {
   local -a out
   [[ -s "$BOOKMARKS_FILE" ]] && while IFS='|' read -r name target count ts tags scope; do
      [[ -z "$name" ]] && continue
      out+=("${name}:${target}${tags:+ [$tags]}")
   done < "$BOOKMARKS_FILE"
   _describe 'bookmarks' out
}

_bm_completion() {
   if (( CURRENT == 2 )); then
      local -a subs
      subs=('ls:List bookmarks' 'tag:Set tags' 'untag:Clear tags' 'tags:List tags' 'scope:Set machine scope' 'stats:Statistics' 'check:Validate' 'prune:Remove broken' 'edit:Edit file' 'back:Go back' 'help:Help')
      _describe 'subcommands' subs
      _bm_names_desc
   elif (( CURRENT == 3 )); then
      case "${words[2]}" in
         ls|list)
            local -a tags
            tags=(${(f)"$(command awk -F'|' '$5 != "" { n = split($5, t, ","); for (i = 1; i <= n; i++) print t[i] }' "$BOOKMARKS_FILE" 2>/dev/null | command sort -u)"})
            _describe 'tags' tags
            ;;
         tag|untag|scope) _bm_names_desc ;;
         *) _files -/ ;;
      esac
   fi
}
if (( $+functions[compdef] )); then
   compdef _bm_completion bm
   compdef _bm_names_desc bmrm bmcode bmrename
fi

# ============================================================================
# Aliases
# ============================================================================

alias bookmarks='bml'
alias bookmark='bm'
alias bmlist='bml'
alias bmhelp='_bm_help'

if [[ -z "$_BOOKMARKS_LOADED" ]]; then
   export _BOOKMARKS_LOADED=1
fi
