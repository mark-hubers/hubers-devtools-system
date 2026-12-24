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
#   bm tabs <tag> [--claude | --continue] [--dry]
#                             One iTerm2 tab per bookmark with that tag; a
#                             folder that already has a tab is skipped
#   bm tab                    Pick a bookmark from a menu. It shows each one's
#                             tab and the AI tool in it (claude, copilot).
#                             Where nothing runs it offers a short list of
#                             things to start: ~/.zsh/bookmarks-start.txt
#   bm tab <name> [--claude]  Go to the iTerm2 tab already in that folder,
#                             or open one. --claude also starts claude in it
#                             (tab = one bookmark's tab. tabs = all of them)
#   bm tabs ls                Every open tab: what runs in it, and where it is
#   bm tabs save              Remember which Claude session runs in which tab
#   bm tabs restore [--dry]   After a reboot: start each one again in its tab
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
# -- What `bm tab` offers to start in a tab where nothing runs. His file:
# -- written once with two rows, never written again.
BM_START_FILE="${BM_START_FILE:-${HOME}/.zsh/bookmarks-start.txt}"
# -- The AI tools, by the job name iTerm2 gives for a tab. A new one is one
# -- more word here. (opencode is not installed on either Mac, so that word
# -- has never met a real tab.)
typeset -ga BM_AI_TOOLS=(claude copilot opencode)
# -- Where Claude Code keeps each folder's saved chats (bm tabs --continue)
BM_CLAUDE_PROJECTS="${BM_CLAUDE_PROJECTS:-${HOME}/.claude/projects}"
# -- Which Claude session ran in which tab (bm tabs save / restore)
BOOKMARK_TABS="${BOOKMARK_TABS:-${HOME}/.zsh/bookmark_tabs.txt}"
_BM_RESERVED=(list ls help -h stats check back edit prune tag untag tags scope tabs tab go)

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

# -- Ask a yes or no question. Every question in this file comes through
# -- here, so the tests can answer it.
# -- REPLY is local on purpose. With no terminal to ask on, read fails and
# -- leaves REPLY as it was, and an old "y" from an earlier question would
# -- count as a yes to this one.
_bm_confirm() {
   local REPLY=""
   read -q "REPLY?   $1 (y/n) "; echo ""
   [[ "$REPLY" == "y" ]]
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

# -- Print the name to look up. A name copied out of a sentence comes with
# -- the comma or period that followed it (`bm tab gh_runners,` 2026-12-23).
# -- When no bookmark has the name as typed and one has it without the
# -- trailing , . ; or : that one is used, and a line on stderr says so.
# -- The name as typed always wins when it exists.
_bm_trim_name() {
   local name="$1" trimmed="$1"
   while [[ "$trimmed" == *[,.\;:] ]]; do trimmed="${trimmed%?}"; done
   if [[ -n "$trimmed" && "$trimmed" != "$name" ]] && ! _bm_exists "$name" && _bm_exists "$trimmed"; then
      echo "💡 '$name' read as '$trimmed'" >&2
      name="$trimmed"
   fi
   print -r -- "$name"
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

# -- Every bookmark the way the list and the menu show it. One line each:
# --    <group>|<mark>|<the bookmark's own line>
# -- group: here   a folder on this Mac
# --        other  a folder on another Mac (bm ssh's you there)
# --        remote a host:/path bookmark
# -- mark:  ✓ the folder is here, ✗ it is missing here, ⇄ reached by ssh
# -- Lines come out in the order they are shown: here, other, remote, and
# -- the most used first inside a group. A remote bookmark that belongs to
# -- another Mac is left out (the MacBook's "studio-tools" points at this
# -- very machine).
# -- The whole list is one pass. It used to ask for each bookmark's group
# -- and mark one at a time, three times over: 1.6 s for 36 bookmarks.
# -- Usage: _bm_rows_grouped [tag]
_bm_rows_grouped() {
   local tag="$1" host row mark
   local -a parts
   host="$(_bm_host)"
   _bm_rows --all ${tag:+"$tag"} | BM_HOST="$host" command awk -F'|' '
      {
         scope   = ($6 == "" ? "any" : $6)
         visible = (scope == "any" || scope == ENVIRON["BM_HOST"])
         remote  = (index($2, ":") > 0 && substr($2, 1, 1) != "/")
         if (remote && !visible) next
         group = (remote ? "remote" : (visible ? "here" : "other"))
         rows[group] = rows[group] group "|" $0 "\n"
      }
      END { printf "%s%s%s", rows["here"], rows["other"], rows["remote"] }' |
   while IFS= read -r row; do
      parts=("${(@s:|:)row}")       # -- 1 = group, 2 = name, 3 = folder
      mark="⇄"
      if [[ "${parts[1]}" == "here" ]]; then
         [[ -d "${parts[3]}" ]] && mark="✓" || mark="✗"
      fi
      print -r -- "${parts[1]}|${mark}|${row#*|}"
   done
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
      tab)       shift; _bm_tab "$@"; return $? ;;
      # -- `bm go` was this command's first name, for one day. Without this
      # -- line `bm go <name>` would SAVE a bookmark called "go" whenever a
      # -- folder of that name sits in the current folder.
      go)        echo "❌ bm go is now bm tab. Type: bm tab ${2:-<name>}"; return 1 ;;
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
  bm tab                     Pick a bookmark from a menu. It shows each one's
                             tab and the AI tool in it (claude, copilot).
                             Where nothing runs it offers a short list of
                             things to start. That list and the args are
                             yours: ~/.zsh/bookmarks-start.txt
  bm tab <name>              Go to the tab already in that bookmark's folder
                             (opens one if there is none)
     ... --claude            Also start claude in it, named after the bookmark.
                             Skipped when claude already runs there
                             tab = one bookmark's tab. tabs = all of them, or a tag
  bm tabs ls                 Every open tab: what runs in it, and where it is
                             claude column: busy = working, idle = waiting for you
  bm tabs save               Remember which Claude session runs in which tab
  bm tabs restore            After a reboot: start each one again in its own tab
     ... --dry               Show what would start, start nothing
  bm tabs <tag>              One tab per bookmark with that tag, each in its folder
                             A folder that already has a tab is skipped,
                             so it is safe to run again at any time
     ... --claude            Also start a new claude in each tab, named after the bookmark
     ... --continue          Same, but pick up the folder's last chat where it has one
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
      _bm_confirm "Continue anyway?" || return 1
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
         # -- Absolute from HERE, with no cd. `cd` also looks under every
         # -- CDPATH folder, so a name with no folder here used to save a
         # -- folder somewhere else.
         # -- $PWD is put in front by hand. A bare ${target:a} asks the
         # -- system where we are and gets the path with symlinks resolved
         # -- (/private/var/... for /var/...), not the path the user is in.
         # -- On a path that is already absolute, :a only tidies . and ..
         [[ "$target" == /* ]] || target="$PWD/$target"
         target="${target:a}"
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
      _bm_confirm "Update?" || { echo "❌ Cancelled"; return 1; }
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
# -- A folder that already has a tab is skipped, so this can be run again at
# -- any time and it only fills in what is missing.
# -- Usage: bm tabs <tag> [--claude | --continue] [--dry]
# --        bm tabs ls | save | restore   (so those three cannot be tags here)
_bm_tabs() {
   case "$1" in
      ls|list) shift; _bm_tabs_ls "$@"; return $? ;;
      save)    shift; _bm_tabs_save "$@"; return $? ;;
      restore) shift; _bm_tabs_restore "$@"; return $? ;;
   esac

   local tag="" start="" dry=0 a
   for a in "$@"; do
      case "$a" in
         --claude)   start="new" ;;
         --continue) start="continue" ;;
         --dry)      dry=1 ;;
         -*)         echo "❌ Unknown option: $a"; return 1 ;;
         *)          tag="$a" ;;
      esac
   done
   [[ -n "$tag" ]] || { echo "Usage: bm tabs <tag> [--claude | --continue] [--dry]"; return 1; }

   # -- From any other terminal this would start iTerm2 and surprise you.
   # -- A dry run needs iTerm2 too: it asks which tabs are open.
   [[ "$TERM_PROGRAM" == "iTerm.app" ]] || { echo "❌ bm tabs only works from inside iTerm2"; return 1; }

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

   if (( ! ${#names} )); then
      # -- `tabs` and `tab` are one letter apart. Say so when a bookmark's
      # -- name was given where a tag belongs.
      if _bm_exists "$tag"; then
         echo "❌ '$tag' is a bookmark, not a tag. Without the s: bm tab $tag"
      else
         echo "❌ No bookmark on this Mac has the tag '$tag'. See: bm tags"
      fi
      return 1
   fi

   # -- If iTerm2 will not say what is open, stop. Opening everything on a
   # -- guess would put a second tab, and a second claude, in the same folder.
   local tab_rows row
   tab_rows="$(_bm_iterm_tabs)" || { echo "❌ iTerm2 did not say which tabs are open. Opened nothing"; return 1; }
   local -a open_folders
   for row in "${(@f)tab_rows}"; do
      open_folders+=("$(_bm_tab_f "$row" 5)")
   done

   local i opened=0 skipped=0
   for (( i = 1; i <= ${#names}; i++ )); do
      # -- (Ie) = position of an exact match, 0 when the folder is not open
      if (( ${open_folders[(Ie)${targets[$i]}]} )); then
         printf "   %-22s %s\n" "${names[$i]}" "already open, skipped"
         (( skipped++ ))
         continue
      fi
      if (( dry )); then
         printf "   %-22s %s\n" "${names[$i]}" "${targets[$i]}"
      else
         _bm_open_tab "${names[$i]}" "${targets[$i]}" "$start" || { echo "❌ Stopped at '${names[$i]}'"; return 1; }
      fi
      (( opened++ ))
   done

   if (( dry )); then
      echo "📋 Would open $opened tabs for tag '$tag', $skipped already open"
   else
      echo "✅ Opened $opened tabs for tag '$tag', $skipped already open"
   fi
}

# -- Every open iTerm2 tab, one line each, in tab order, every window:
# --    window|tab number|tty|job|folder
# -- job is what runs in the tab right now (zsh, claude, tmux, ...). The
# -- folder is last because it is the one field that could hold a '|'.
# -- iTerm2 learns the folder from the shell integration the shells here
# -- load. Measured 2026-12-22: it matched the shell's real folder in 17 of
# -- 17 tabs, with claude running in the tab or not.
# -- This never starts iTerm2: when it is not running, this fails.
# -- iTerm2 answers one question at a time, about 22 ms each (measured
# -- 2026-12-23). It gives every tty of a window in one answer, but a tab's
# -- job and folder only tab by tab. So the ttys are asked for once, and
# -- the two others once per tab.
_bm_iterm_tabs() {
   command osascript \
      -e 'if application "iTerm2" is not running then error "iTerm2 is not running"' \
      -e 'tell application "iTerm2"' \
      -e '   set found to ""' \
      -e '   repeat with w in windows' \
      -e '      set windowId to id of w' \
      -e '      set ttysByTab to tty of every session of every tab of w' \
      -e '      repeat with tabNumber from 1 to count of ttysByTab' \
      -e '         set ttys to item tabNumber of ttysByTab' \
      -e '         repeat with sessionNumber from 1 to count of ttys' \
      -e '            set tabJob to ""' \
      -e '            set tabFolder to ""' \
      -e '            try' \
      -e '               tell session sessionNumber of tab tabNumber of w' \
      -e '                  set tabJob to (variable named "jobName") as text' \
      -e '                  set tabFolder to (variable named "path") as text' \
      -e '               end tell' \
      -e '            end try' \
      -e '            set found to found & windowId & "|" & tabNumber & "|" & (item sessionNumber of ttys) & "|" & tabJob & "|" & tabFolder & linefeed' \
      -e '         end repeat' \
      -e '      end repeat' \
      -e '   end repeat' \
      -e '   return found' \
      -e 'end tell' 2> /dev/null
}

# -- One field of a '|' line that ends in a folder. Two kinds of line use it:
# --    a tab line     (_bm_iterm_tabs):  1 window, 2 tab number, 3 tty, 4 job, 5 folder
# --    a paired line  (_bm_tabs_paired): 1 tty, 2 job, 3 session running now,
# --                                      4 session saved last time, 5 folder
# -- The folder is everything after the fourth '|'.
_bm_tab_f() {
   local -a parts
   parts=("${(@s:|:)1}")
   if (( $2 < 5 )); then
      print -r -- "${parts[$2]}"
   else
      print -r -- "${(j:|:)parts[5,-1]}"
   fi
}

# -- Does Claude Code have a saved chat for this folder? It keeps them in
# -- BM_CLAUDE_PROJECTS/<the folder's path, with every character that is not
# -- a letter or digit turned into '-'>/*.jsonl. Checked 2026-12-22 against
# -- the folders of 14 bookmarks.
_bm_has_chat() {
   local chat_dir="${BM_CLAUDE_PROJECTS}/${1//[^A-Za-z0-9]/-}"
   local -a chats
   chats=("$chat_dir"/*.jsonl(N))
   (( ${#chats} ))
}

# -- The command that starts Claude for a bookmark. <start> is "new" for a
# -- new claude named after the bookmark, or "continue" for the folder's
# -- last chat. A folder with no saved chat gets a new one, so no tab is
# -- left sitting at an error. One place, because a new tab and a tab that
# -- is already open must be started the same way.
_bm_claude_cmd() {
   local name="$1" target="$2" start="$3"
   if [[ "$start" == "continue" ]] && _bm_has_chat "$target"; then
      print -r -- "claude --continue"
   else
      # -- His args, from his start file. A file with no claude row still
      # -- gets a plain named claude: --claude must not come up empty.
      _bm_start_cmd claude "$name" || print -r -- "claude --name $(_bm_shquote "$name")"
   fi
}

# -- The start file's rows, cleaned: label|command, one per line. A comment,
# -- an empty line, a line with no bar, an empty command and a label that is
# -- not a plain word are all skipped. The file is written first when it is
# -- not there, with a row for each AI tool that takes a session name
# -- (copilot --name: its own --help, v1.0.129, read 2026-12-23).
_bm_start_rows() {
   if [[ ! -e "$BM_START_FILE" ]]; then
      command mkdir -p "${BM_START_FILE:h}" 2> /dev/null
      {
         print -r -- "# What \`bm tab\` offers to start in a tab where nothing runs."
         print -r -- "#"
         print -r -- "#    label | command"
         print -r -- "#"
         print -r -- "# The command is typed into the tab as written here."
         print -r -- "# {name} becomes the bookmark's name, in quotes."
         print -r -- "# The claude row is also what \`bm tab NAME --claude\` runs."
         print -r -- "# A line that starts with # is skipped. Yours to change: bm never"
         print -r -- "# writes this file again."
         print -r -- ""
         print -r -- "claude  | claude --name {name}"
         print -r -- "copilot | copilot --name {name}"
      } > "$BM_START_FILE" 2> /dev/null
   fi
   [[ -r "$BM_START_FILE" ]] || return 0
   local line label cmd
   while IFS= read -r line || [[ -n "$line" ]]; do
      [[ "$line" == *'|'* ]] || continue
      label="${${line%%|*}//[[:space:]]/}"
      cmd="${line#*|}"
      # -- trim the spaces around the command, keep the ones inside it
      cmd="${cmd#"${cmd%%[![:space:]]*}"}"
      cmd="${cmd%"${cmd##*[![:space:]]}"}"
      [[ "$label" =~ '^[A-Za-z0-9_-]+$' && -n "$cmd" ]] || continue
      print -r -- "$label|$cmd"
   done < "$BM_START_FILE"
}

# -- The command for one label, with the bookmark's name filled in. Fails
# -- when the file has no such row.
# -- Usage: _bm_start_cmd <label> <bookmark name>
_bm_start_cmd() {
   local label="$1" name="$2" row quoted
   quoted="$(_bm_shquote "$name")"
   for row in "${(@f)$(_bm_start_rows)}"; do
      [[ "${row%%|*}" == "$label" ]] || continue
      row="${row#*|}"
      print -r -- "${row//\{name\}/$quoted}"
      return 0
   done
   return 1
}

# -- Which AI tool is this job name? Prints its name. Fails for anything
# -- else. iTerm2 gives the program's name, so the test is the name's start.
_bm_ai_of_job() {
   local job="$1" tool
   for tool in "${BM_AI_TOOLS[@]}"; do
      [[ "$job" == ${tool}* ]] && { print -r -- "$tool"; return 0; }
   done
   return 1
}

# -- Open one tab. <start> says what runs in it: nothing, "new" for a new
# -- claude named after the bookmark, or "continue" for the folder's last
# -- chat. A folder with no saved chat gets a new one, so no tab is left
# -- sitting at an error.
# -- The name and the command reach AppleScript as arguments. They are never
# -- pasted into the script text, so a quote in a folder name cannot break
# -- the script.
# -- The first thing the line typed into the tab does is say that bm opened
# -- it. A new tab takes the front and prints the shell's startup banner,
# -- and without that line it reads as "my session restarted" (Mark,
# -- 2026-12-23). There is no `clear` any more: on that same tab it cleared
# -- nothing.
# -- The tab is opened the way a tab opened by hand is. Until 2026-12-23 it
# -- was started with NO_TMUX=1, to keep it out of the tmux that every new
# -- tab then started by itself. Nothing starts tmux by itself any more.
# -- <run> is a whole command to start in it, picked from the start list.
# -- It wins over <start>.
# -- Usage: _bm_open_tab <name> <folder> [start] [run]
_bm_open_tab() {
   local name="$1" target="$2" start="$3" run_cmd="$4"
   local hello="bm: this is a NEW tab, opened for $name. The tab you were in is still open."
   local cmd="cd $(_bm_shquote "$target") && echo $(_bm_shquote "$hello")"
   if [[ -n "$run_cmd" ]]; then
      cmd+=" && $run_cmd"
   elif [[ -n "$start" ]]; then
      cmd+=" && $(_bm_claude_cmd "$name" "$target" "$start")"
   fi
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

# -- Bring the tab with this tty to the front. The tty is looked up in the
# -- one answer that holds every tty of a window, so nothing is asked tab
# -- by tab.
_bm_select_tab() {
   command osascript \
      -e 'on run argv' \
      -e '   tell application "iTerm2"' \
      -e '      repeat with w in windows' \
      -e '         set ttysByTab to tty of every session of every tab of w' \
      -e '         repeat with tabNumber from 1 to count of ttysByTab' \
      -e '            set ttys to item tabNumber of ttysByTab' \
      -e '            repeat with sessionNumber from 1 to count of ttys' \
      -e '               if (item sessionNumber of ttys) is (item 1 of argv) then' \
      -e '                  tell w to select' \
      -e '                  tell tab tabNumber of w to select' \
      -e '                  tell session sessionNumber of tab tabNumber of w to select' \
      -e '                  return' \
      -e '               end if' \
      -e '            end repeat' \
      -e '         end repeat' \
      -e '      end repeat' \
      -e '   end tell' \
      -e '   error "no tab has that tty"' \
      -e 'end run' \
      "$1" > /dev/null 2>&1
}

# -- Type a command into the tab with this tty and press return. The text
# -- reaches AppleScript as an argument, never as part of the script.
_bm_type_in_tab() {
   command osascript \
      -e 'on run argv' \
      -e '   tell application "iTerm2"' \
      -e '      repeat with w in windows' \
      -e '         set ttysByTab to tty of every session of every tab of w' \
      -e '         repeat with tabNumber from 1 to count of ttysByTab' \
      -e '            set ttys to item tabNumber of ttysByTab' \
      -e '            repeat with sessionNumber from 1 to count of ttys' \
      -e '               if (item sessionNumber of ttys) is (item 1 of argv) then' \
      -e '                  tell session sessionNumber of tab tabNumber of w to write text (item 2 of argv)' \
      -e '                  return' \
      -e '               end if' \
      -e '            end repeat' \
      -e '         end repeat' \
      -e '      end repeat' \
      -e '   end tell' \
      -e '   error "no tab has that tty"' \
      -e 'end run' \
      "$1" "$2" > /dev/null 2>&1
}

# -- The Claude Code sessions running in a terminal on this Mac, one line each:
# --    tty|status|session id
# -- status is Claude's own word: busy, idle. A tab and a session belong
# -- together when they have the same tty. Prints nothing when claude or jq
# -- is missing, so the callers still work, just without the Claude column.
_bm_claude_sessions() {
   (( $+commands[claude] && $+commands[jq] )) || return 0
   local pid session_state session_id tty
   command claude agents --json 2> /dev/null < /dev/null \
      | command jq -r '.[] | select(.pid != null) | "\(.pid)|\(.status // "")|\(.sessionId)"' 2> /dev/null \
      | while IFS='|' read -r pid session_state session_id; do
           tty="$(command ps -o tty= -p "$pid" 2> /dev/null)"
           tty="${tty// /}"
           [[ "$tty" == ttys* ]] && print -r -- "/dev/${tty}|${session_state}|${session_id}"
        done
}

# -- From those session lines, one field for a tty: 2 status, 3 session id
_bm_session_f() {
   local sessions="$1" tty="$2" n="$3" line
   local -a parts
   for line in "${(@f)sessions}"; do
      parts=("${(@s:|:)line}")
      [[ "${parts[1]}" == "$tty" ]] && { print -r -- "${parts[$n]}"; return 0; }
   done
}

# -- The tty of this shell. Its own function so the tests can say "no tty":
# -- run in an iTerm2 tab, they would otherwise rename that tab.
_bm_this_tty() {
   print -r -- "$TTY"
}

# -- After a jump: the iTerm2 tab this shell sits in takes the name of where
# -- it now is. A tab opened for gh_platform that jumped to melanoma went on
# -- saying gh_platform (Mark, 2026-12-24).
# -- A tab with a title typed by hand is left alone: that title is his, and
# -- it is what the tab bar shows anyway.
# -- The script finds the tab by its tty. That took 517 ms with 17 tabs, so
# -- it runs behind the jump, in a subshell so the shell prints no job line.
# -- The title escape codes (OSC 0, 1, 2) were tried twice and move nothing
# -- on this profile.
# -- Only a jump made with bm does this. A plain cd does not.
# -- Usage: _bm_tab_follow <name>
_bm_tab_follow() {
   local name="$1" tty
   [[ "$TERM_PROGRAM" == "iTerm.app" && -n "$name" ]] || return 0
   tty="$(_bm_this_tty)"
   [[ "$tty" == /dev/* ]] || return 0
   (
      command osascript \
         -e 'on run argv' \
         -e '   tell application "iTerm2"' \
         -e '      repeat with w in windows' \
         -e '         repeat with t in tabs of w' \
         -e '            repeat with s in sessions of t' \
         -e '               tell s' \
         -e '                  if tty is (item 1 of argv) then' \
         -e '                     set typed to ""' \
         -e '                     try' \
         -e '                        set typed to (variable named "tab.titleOverride")' \
         -e '                     end try' \
         -e '                     if typed is missing value then set typed to ""' \
         -e '                     if typed is "" then set name to (item 2 of argv)' \
         -e '                     return' \
         -e '                  end if' \
         -e '               end tell' \
         -e '            end repeat' \
         -e '         end repeat' \
         -e '      end repeat' \
         -e '   end tell' \
         -e 'end run' \
         "$tty" "$name" > /dev/null 2>&1 &
   )
   return 0
}

# -- What to call a folder: its bookmark's name, or the folder itself
_bm_name_for_folder() {
   local name
   name="$(BM_T="$1" command awk -F'|' '$2 == ENVIRON["BM_T"] { print $1; exit }' "$BOOKMARKS_FILE" 2> /dev/null)"
   print -r -- "${name:-${1/#$HOME/~}}"
}

# -- Is this job name a shell sitting at its prompt? Only such a tab is
# -- typed into. One place for the test, so the menu, `bm tab --claude` and
# -- the question after a pick cannot disagree about it.
_bm_job_is_shell() {
   [[ "$1" == (zsh|-zsh|bash|-bash) ]]
}

# -- A menu of the bookmarks that are folders on this Mac, each with the
# -- number of the tab that sits in it, or "-" when no tab does. Prints the
# -- name picked. <tab rows> is what _bm_iterm_tabs gave. Name order, the
# -- same order `bm tab <TAB>` lists them in. Two short columns and no
# -- preview pane: nothing to scan sideways for.
# -- Usage: _bm_tab_pick <tab rows> <start>
_bm_tab_pick() {
   local tab_rows="$1" start="$2"
   local sessions
   sessions="$(_bm_claude_sessions)"
   # -- Third column, for a bookmark that has a tab: what runs in it.
   # --    claude idle | claude busy   Claude's own word for its session
   # --    claude | copilot | ...      an AI tool runs, and gave no word.
   # --                                Only Claude reports idle and busy
   # --    no AI                       a shell prompt: something can be started
   # --    runs <job>                  something else has the tab
   local row job session_state ai_tool
   local -a open_folders open_numbers open_runs
   for row in "${(@f)tab_rows}"; do
      [[ -n "$row" ]] || continue
      open_folders+=("$(_bm_tab_f "$row" 5)")
      open_numbers+=("$(_bm_tab_f "$row" 2)")
      job="$(_bm_tab_f "$row" 4)"
      session_state="$(_bm_session_f "$sessions" "$(_bm_tab_f "$row" 3)" 2)"
      if [[ -n "$session_state" ]]; then
         open_runs+=("claude $session_state")
      elif ai_tool="$(_bm_ai_of_job "$job")"; then
         open_runs+=("$ai_tool")
      elif _bm_job_is_shell "$job"; then
         open_runs+=("no AI")
      else
         open_runs+=("runs $job")
      fi
   done

   local line menu="" i width=0
   local -a parts
   while IFS= read -r line; do
      parts=("${(@s:|:)line}")
      [[ -d "${parts[2]}" ]] || continue
      (( ${#parts[1]} > width )) && width=${#parts[1]}
      # -- (Ie) = position of an exact match, 0 when no tab is in the folder
      i=${open_folders[(Ie)${parts[2]}]}
      if (( i )); then
         menu+="${parts[1]}"$'\t'"tab ${open_numbers[$i]}"$'\t'"${open_runs[$i]}"$'\n'
      else
         menu+="${parts[1]}"$'\t'"-"$'\n'
      fi
   done < <(_bm_rows | command sort -t'|' -k1,1)
   [[ -n "$menu" ]] || { echo "❌ No bookmark on this Mac is a folder" >&2; return 1; }

   # -- What is shown: name<TAB>one line of text. The three columns are
   # -- packed as close as the longest name allows. With a tab stop per
   # -- column the Claude word sat at column 52, a long way to look
   # -- sideways. The name before the TAB is what comes back.
   local shown
   shown="$(print -rn -- "$menu" | command awk -F'\t' -v w="$width" '{
      text = sprintf("%-*s  %-6s  %s", w, $1, $2, $3)
      sub(/ +$/, "", text)
      print $1 "\t" text
   }')"

   if ! command -v fzf &> /dev/null; then
      echo "Usage: bm tab <name> [--claude]     The names (install fzf to pick from a menu):" >&2
      print -r -- "$shown" | command awk -F'\t' '{ print "   " $2 }' >&2
      return 1
   fi
   local header="Enter = go to its tab, or open one"
   [[ -n "$start" ]] && header="Enter = go to its tab, or open one. Claude starts in it"
   local pick
   pick="$(print -r -- "$shown" | fzf --height=60% --reverse --delimiter='\t' --with-nth=2 \
      --prompt='tab> ' --header="$header")"
   [[ -n "$pick" ]] || return 1
   print -r -- "${pick%%$'\t'*}"
}

# -- A short list of what to start in a tab where nothing runs. The rows
# -- come from his start file, with the bookmark's name filled in, under a
# -- first row that starts nothing. So Enter, Enter is a plain jump, and a
# -- start is always a choice he made. Prints the label picked, or "-" for
# -- the first row. Fails when the list is closed with Escape.
# -- Usage: _bm_start_pick <bookmark name> <where: "tab 12" or "a new tab">
_bm_start_pick() {
   local name="$1" where="$2"
   local row label quoted width=1
   local -a labels cmds
   quoted="$(_bm_shquote "$name")"
   for row in "${(@f)$(_bm_start_rows)}"; do
      [[ -n "$row" ]] || continue
      label="${row%%|*}"
      labels+=("$label")
      cmds+=("${${row#*|}//\{name\}/$quoted}")
      (( ${#label} > width )) && width=${#label}
   done

   local shown i
   shown="-"$'\t'"${(r:$width:)${:--}}  just go there"
   for (( i = 1; i <= ${#labels}; i++ )); do
      shown+=$'\n'"${labels[$i]}"$'\t'"${(r:$width:)labels[$i]}  ${cmds[$i]}"
   done

   local pick
   pick="$(print -r -- "$shown" | fzf --height=40% --reverse --delimiter='\t' --with-nth=2 \
      --prompt='start> ' \
      --header="Nothing runs in $name ($where). Start what?"$'\n'"This list is yours: ${BM_START_FILE/#$HOME/~}")"
   [[ -n "$pick" ]] || return 1
   print -r -- "${pick%%$'\t'*}"
}

# -- Go to the iTerm2 tab that already sits in a bookmark's folder. With 15
# -- tabs open, finding the right one by eye is the slow part. When no tab
# -- is in the folder, a new one is opened there.
# -- With --claude the tab also gets Claude, named after the bookmark:
# --   no tab in the folder        a new tab, and Claude starts in it
# --   a tab at a shell prompt     go there, and the start is typed into it
# --   a tab where Claude runs     go there, nothing is typed
# --   a tab that runs anything else (an editor, tmux): go there, nothing is
# --   typed, and it says so. A line typed into a running program lands in
# --   that program, not in a shell.
# -- Usage: bm tab [<name>] [--claude]      no name = pick from a menu
_bm_tab() {
   local name="" start="" a
   for a in "$@"; do
      case "$a" in
         --claude) start="new" ;;
         -*)       echo "❌ Unknown option: $a"; return 1 ;;
         *)        name="$a" ;;
      esac
   done
   [[ "$TERM_PROGRAM" == "iTerm.app" ]] || { echo "❌ bm tab only works from inside iTerm2"; return 1; }

   # -- No name given: pick one from a menu. Nobody should have to remember
   # -- 36 names (Mark, 2026-12-23). The tab list read for the menu is kept
   # -- and used again below, so iTerm2 is asked once.
   # -- offer = 1 after a pick from the menu with no --claude. Then, where
   # -- nothing runs and something could be started, he gets the short list
   # -- from his start file. A name typed by hand gets no list: `bm tab NAME`
   # -- stays a plain jump.
   # -- run_label and run_cmd are what he picked there. They win over --claude,
   # -- which cannot be set at the same time.
   local tab_rows="" offer=0 run_label="" run_cmd=""
   if [[ -z "$name" ]]; then
      tab_rows="$(_bm_iterm_tabs)" || { echo "❌ iTerm2 did not say which tabs are open"; return 1; }
      name="$(_bm_tab_pick "$tab_rows" "$start")" || return 1
      [[ -z "$start" ]] && offer=1
   fi
   name="$(_bm_trim_name "$name")"

   local line target
   line="$(_bm_get "$name")"
   if [[ -z "$line" ]]; then
      # -- `bm tab ls` and `bm tab list` are what gets typed to see what
      # -- there is. They show the open tabs, as `bm tabs ls` does.
      if [[ "$name" == (ls|list) ]]; then
         _bm_tabs_ls
         return $?
      fi
      # -- `tab` and `tabs` are one letter apart. Say so when the word given
      # -- belongs to `tabs`: one of its commands that act, or a tag.
      if [[ "$name" == (save|restore) || -n "$(_bm_rows "$name")" ]]; then
         echo "❌ '$name' is not a bookmark. With an s: bm tabs $name"
      else
         echo "❌ Bookmark '$name' not found on this Mac"
      fi
      return 1
   fi
   target="$(_bm_f "$line" 2)"
   [[ -d "$target" ]] || { echo "❌ '$name' is not a folder on this Mac: $target"; return 1; }

   local row
   if [[ -z "$tab_rows" ]]; then
      tab_rows="$(_bm_iterm_tabs)" || { echo "❌ iTerm2 did not say which tabs are open"; return 1; }
   fi
   for row in "${(@f)tab_rows}"; do
      [[ "$(_bm_tab_f "$row" 5)" == "$target" ]] || continue
      local job
      job="$(_bm_tab_f "$row" 4)"
      # -- Asked HERE, before the switch: after it this tab is out of sight
      # -- and the list would sit where nobody is looking. Escape in the
      # -- list stops everything, the switch too.
      if (( offer )) && _bm_job_is_shell "$job"; then
         run_label="$(_bm_start_pick "$name" "tab $(_bm_tab_f "$row" 2)")" || return 1
         [[ "$run_label" == "-" ]] || run_cmd="$(_bm_start_cmd "$run_label" "$name")"
      fi
      _bm_select_tab "$(_bm_tab_f "$row" 3)" || { echo "❌ Could not switch to tab $(_bm_tab_f "$row" 2)"; return 1; }
      echo "✅ $name is tab $(_bm_tab_f "$row" 2)"
      if [[ -n "$run_cmd" ]]; then
         _bm_type_in_tab "$(_bm_tab_f "$row" 3)" "$run_cmd" || { echo "❌ Could not type into that tab"; return 1; }
         echo "   Started $run_label in it"
         return 0
      fi
      [[ -n "$start" ]] || return 0
      # -- The same test `bm tabs restore` uses before it types into a tab
      local ai_tool
      if ai_tool="$(_bm_ai_of_job "$job")"; then
         if [[ "$ai_tool" == "claude" ]]; then
            echo "   Claude already runs in it"
         else
            echo "   ${(C)ai_tool} already runs in it, so Claude was not started"
         fi
      elif _bm_job_is_shell "$job"; then
         _bm_type_in_tab "$(_bm_tab_f "$row" 3)" "$(_bm_claude_cmd "$name" "$target" "$start")" || { echo "❌ Could not type into that tab"; return 1; }
         echo "   Started Claude in it"
      else
         echo "❌ It runs $job, so Claude was not started. Start it there yourself: claude"
         return 1
      fi
      return 0
   done

   if (( offer )); then
      run_label="$(_bm_start_pick "$name" "a new tab")" || return 1
      [[ "$run_label" == "-" ]] || run_cmd="$(_bm_start_cmd "$run_label" "$name")"
   fi
   _bm_open_tab "$name" "$target" "$start" "$run_cmd" || { echo "❌ Could not open a tab for '$name'"; return 1; }
   if [[ -n "$run_cmd" ]]; then
      echo "✅ No tab was in $name, so a new one is open, with $run_label"
   elif [[ -n "$start" ]]; then
      echo "✅ No tab was in $name, so a new one is open, with Claude"
   else
      echo "✅ No tab was in $name, so a new one is open"
   fi
}

# -- Every open tab: its number, what runs in it, Claude's word for the
# -- session in it, and where it is. A folder that is a bookmark shows by
# -- its bookmark name.
# -- Usage: bm tabs ls
_bm_tabs_ls() {
   local tab_rows sessions
   tab_rows="$(_bm_iterm_tabs)" || { echo "❌ iTerm2 did not say which tabs are open"; return 1; }
   sessions="$(_bm_claude_sessions)"

   printf "  %3s  %-7s %-6s %s\n" "tab" "runs" "claude" "where"
   # -- other_ai counts the tabs of each AI tool that is not Claude. Claude
   # -- keeps its own count, of sessions that gave a word: those are the
   # -- ones `bm tabs save` can bring back.
   local row session_state ai_tool last_window="" windows=0 total=0 with_claude=0
   local -A other_ai
   for row in "${(@f)tab_rows}"; do
      [[ -n "$row" ]] || continue
      # -- Tab numbers start again in each window, so say when one begins
      if [[ "$(_bm_tab_f "$row" 1)" != "$last_window" ]]; then
         last_window="$(_bm_tab_f "$row" 1)"
         (( ++windows > 1 )) && echo "  window $windows"
      fi
      session_state="$(_bm_session_f "$sessions" "$(_bm_tab_f "$row" 3)" 2)"
      [[ -n "$session_state" ]] && (( with_claude++ ))
      if ai_tool="$(_bm_ai_of_job "$(_bm_tab_f "$row" 4)")" && [[ "$ai_tool" != "claude" ]]; then
         (( other_ai[$ai_tool]++ ))
      fi
      printf "  %3s  %-7s %-6s %s\n" "$(_bm_tab_f "$row" 2)" "$(_bm_tab_f "$row" 4)" "${session_state:--}" "$(_bm_name_for_folder "$(_bm_tab_f "$row" 5)")"
      (( total++ ))
   done
   local summary="$total tabs, $with_claude with a Claude session"
   for ai_tool in "${BM_AI_TOOLS[@]}"; do
      (( ${other_ai[$ai_tool]:-0} )) && summary+=", ${other_ai[$ai_tool]} with $ai_tool"
   done
   echo "📋 $summary"
}

# -- Every open tab next to what is known about its Claude session:
# --    tty|job|session running now|session saved last time|folder
# -- A saved line goes to the first tab in the same folder that has not been
# -- given one yet. So two tabs in one folder each keep their own session.
_bm_tabs_paired() {
   local tab_rows sessions
   tab_rows="$(_bm_iterm_tabs)" || return 1
   sessions="$(_bm_claude_sessions)"
   local -a saved
   [[ -s "$BOOKMARK_TABS" ]] && saved=("${(@f)$(< "$BOOKMARK_TABS")}")

   local row tty folder saved_id i
   for row in "${(@f)tab_rows}"; do
      [[ -n "$row" ]] || continue
      tty="$(_bm_tab_f "$row" 3)"
      folder="$(_bm_tab_f "$row" 5)"
      saved_id=""
      for (( i = 1; i <= ${#saved}; i++ )); do
         [[ "${saved[$i]#*|}" == "$folder" ]] || continue
         saved_id="${saved[$i]%%|*}"
         # -- used up: the next tab in this folder gets the next saved line
         saved[$i]=()
         break
      done
      print -r -- "${tty}|$(_bm_tab_f "$row" 4)|$(_bm_session_f "$sessions" "$tty" 3)|${saved_id}|${folder}"
   done
}

# -- Remember which Claude session runs in which tab, so `bm tabs restore`
# -- can start each one again after a reboot. iTerm2 brings the tabs and
# -- their folders back by itself. It does not bring Claude back.
# -- The file has one line per tab, in tab order:  <session id>|<folder>
# -- A tab with no Claude in it right now KEEPS the session saved for it last
# -- time. After a reboot no tab runs Claude, and a save made then must not
# -- wipe what was remembered.
# -- Usage: bm tabs save
_bm_tabs_save() {
   local paired
   paired="$(_bm_tabs_paired)" || { echo "❌ iTerm2 did not say which tabs are open. Saved nothing"; return 1; }
   # -- Never replace a good save with an empty one
   [[ -n "$paired" ]] || { echo "❌ No tabs found. Saved nothing"; return 1; }

   local tmp row session_id total=0 with_session=0
   tmp="$(command mktemp "${BOOKMARK_TABS}.XXXXXX")" || { echo "❌ bm: mktemp failed"; return 1; }
   for row in "${(@f)paired}"; do
      session_id="$(_bm_tab_f "$row" 3)"
      [[ -n "$session_id" ]] || session_id="$(_bm_tab_f "$row" 4)"
      print -r -- "${session_id}|$(_bm_tab_f "$row" 5)"
      (( total++ ))
      [[ -n "$session_id" ]] && (( with_session++ ))
   done > "$tmp"
   command mv "$tmp" "$BOOKMARK_TABS" || { command rm -f "$tmp"; echo "❌ Could not write $BOOKMARK_TABS"; return 1; }
   echo "✅ Saved $total tabs, $with_session with a Claude session to bring back"
}

# -- Start each remembered Claude session again, in its own tab. The command
# -- is typed into the tab, so only a tab that sits at a shell prompt is
# -- touched. A tab that runs anything else (claude, tmux, an editor) is left
# -- alone. It shows what it will do and asks before it types.
# -- Usage: bm tabs restore [--dry]
_bm_tabs_restore() {
   local dry=0
   [[ "$1" == "--dry" ]] && dry=1
   [[ -s "$BOOKMARK_TABS" ]] || { echo "❌ Nothing is saved yet. Save with: bm tabs save"; return 1; }
   local paired
   paired="$(_bm_tabs_paired)" || { echo "❌ iTerm2 did not say which tabs are open. Started nothing"; return 1; }

   local row saved_id where
   local -a todo
   for row in "${(@f)paired}"; do
      saved_id="$(_bm_tab_f "$row" 4)"
      # -- Skip a tab where Claude runs now, and one nothing was saved for
      [[ -z "$(_bm_tab_f "$row" 3)" && -n "$saved_id" ]] || continue
      # -- Skip a tab that is not at a shell prompt
      _bm_job_is_shell "$(_bm_tab_f "$row" 2)" || continue
      where="$(_bm_name_for_folder "$(_bm_tab_f "$row" 5)")"
      # -- The file can be edited by hand and this id is typed into a shell,
      # -- so it may hold nothing but the characters of a session id
      if [[ "$saved_id" == *[^0-9a-f-]* ]]; then
         echo "⚠ $where: the saved line does not hold a session id, skipped"
         continue
      fi
      todo+=("$row")
      printf "   %-22s %s\n" "$where" "session ${saved_id[1,8]}"
   done

   (( ${#todo} )) || { echo "✅ Nothing to bring back"; return 0; }
   if (( dry )); then
      echo "📋 Would start Claude in ${#todo} tabs"
      return 0
   fi
   _bm_confirm "Start Claude in ${#todo} tabs?" || { echo "❌ Cancelled"; return 1; }
   for row in "${todo[@]}"; do
      _bm_type_in_tab "$(_bm_tab_f "$row" 1)" "claude --resume $(_bm_tab_f "$row" 4)" || { echo "❌ Stopped: could not type into a tab"; return 1; }
   done
   echo "✅ Started Claude in ${#todo} tabs"
}

# ============================================================================
# Jump
# ============================================================================

_bm_jump() {
   local name
   name="$(_bm_trim_name "$1")"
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
         local n t c ts tg sc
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
   _BM_BACK="$PWD"
   pwd > "$BOOKMARK_STACK"
   echo "📂 Jumping to: $target"
   cd -- "$target" || return 1
   _bm_tab_follow "$matched_name"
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
   local rows="" grp mark name target count ts tags scope
   while IFS='|' read -r grp mark name target count ts tags scope; do
      rows+="$mark @$(_bm_label "$scope")"$'\t'"$name"$'\t'"$target"$'\t'"${tags:--}"$'\n'
   done < <(_bm_rows_grouped)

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
      # -- The rows arrive group by group, so a group's heading is printed
      # -- when the group changes. A group with no rows gets no heading.
      local grp mark name target count ts tags scope extra last_grp=""
      while IFS='|' read -r grp mark name target count ts tags scope; do
         if [[ "$grp" != "$last_grp" ]]; then
            echo ""
            case "$grp" in
               here)   echo "  THIS MAC ($me)   ✓ cd   ✗ missing here" ;;
               other)  echo "  OTHER MACS   ⇄ bm <name> ssh's you there" ;;
               remote) echo "  REMOTE HOSTS   ⇄ ssh into host:/path" ;;
            esac
            last_grp="$grp"
         fi
         extra=""
         [[ -n "$tags" ]] && extra+="  [$tags]"
         case "$grp" in
            here)   [[ "$scope" == "any" ]] && extra+="  (all Macs)" ;;
            other)  extra+="  @$(_bm_label "$scope")" ;;
         esac
         [[ "$count" == <-> && "$count" -gt 0 ]] && extra+="  (used $count)"
         printf "  %s %-18s → %s%s\n" "$mark" "$name" "$target" "$extra"
      done < <(_bm_rows_grouped "$tag")
      echo ""
      echo "💡 Jump: bm <name>  |  Tags: bm tags  |  Remove: bmrm <name>  |  Save here-only: bm n .   all Macs: bm n . --any"
   fi

   if command -v zoxide &> /dev/null && [[ -z "$tag" ]]; then
      echo ""
      echo "🕐 Recent Directories (from zoxide)"
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      local dir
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
   _bm_confirm "Confirm?" || { echo "❌ Cancelled"; return 1; }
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
   local name target count ts tags scope extra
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
   local name target count ts tags scope rest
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
   _bm_confirm "Remove ${#broken_names[@]} broken bookmark(s)?" || { echo "❌ Cancelled"; return 1; }
   local n
   for n in "${broken_names[@]}"; do _bm_delete_line "$n"; done
   echo "✅ Removed ${#broken_names[@]} broken bookmark(s)"
}

bmstats() {
   [[ -s "$BOOKMARKS_FILE" ]] || { echo "📚 No bookmarks yet"; return 0; }
   # -- In zsh the last part of a pipe runs in this shell, not in a copy of
   # -- it. Without this line the two loops below leave their variables in
   # -- the shell of whoever typed the command.
   local name target count ts rest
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

# -- Back to where THIS shell was before its last jump. _BM_BACK is the
# -- shell's own. The file is one for all tabs: with only the file, `bm back`
# -- in one tab went to the place another tab had jumped from. The file is
# -- still written, and a shell that has not jumped yet falls back to it.
bmback() {
   local prev="${_BM_BACK:-}"
   [[ -z "$prev" && -s "$BOOKMARK_STACK" ]] && prev="$(command cat "$BOOKMARK_STACK")"
   [[ -n "$prev" ]] || { echo "❌ No previous location saved"; return 1; }
   [[ -d "$prev" ]] || { echo "❌ Previous directory no longer exists: $prev"; return 1; }
   echo "⬅️  Returning to: $prev"
   cd -- "$prev" || return 1
   # -- The tab's name goes back too: the bookmark of that folder, or the
   # -- folder's own name when it is no bookmark.
   local back_name
   back_name="$(BM_T="$prev" command awk -F'|' '$2 == ENVIRON["BM_T"] { print $1; exit }' "$BOOKMARKS_FILE" 2> /dev/null)"
   _bm_tab_follow "${back_name:-${prev:t}}"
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
   local name target count ts tags scope
   # -- _describe reads each entry as word:description. A colon in the name
   # -- needs a backslash, or the name is cut at it.
   [[ -s "$BOOKMARKS_FILE" ]] && while IFS='|' read -r name target count ts tags scope; do
      [[ -z "$name" ]] && continue
      out+=("${name//:/\\:}:${target}${tags:+ [$tags]}")
   done < "$BOOKMARKS_FILE"
   _describe 'bookmarks' out
}

_bm_completion() {
   if (( CURRENT == 2 )); then
      local -a subs
      subs=('ls:List bookmarks' 'tag:Set tags' 'untag:Clear tags' 'tags:List tags' 'scope:Set machine scope' 'stats:Statistics' 'check:Validate' 'prune:Remove broken' 'edit:Edit file' 'back:Go back' 'help:Help' 'tab:Go to one bookmark tab in iTerm2' 'tabs:All iTerm2 tabs, or one per tagged bookmark')
      _describe 'subcommands' subs
      _bm_names_desc
   elif (( CURRENT == 3 )); then
      case "${words[2]}" in
         ls|list)
            local -a tags
            tags=(${(f)"$(command awk -F'|' '$5 != "" { n = split($5, t, ","); for (i = 1; i <= n; i++) print t[i] }' "$BOOKMARKS_FILE" 2>/dev/null | command sort -u)"})
            _describe 'tags' tags
            ;;
         tag|untag|scope|tab) _bm_names_desc ;;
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
