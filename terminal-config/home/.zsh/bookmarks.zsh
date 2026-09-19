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
# Critical notes:
#   - Never use 'path' as a variable (breaks ZSH $PATH)
#   - Always use 'command' prefix to bypass aliases
#   - Paths may hold spaces; every rewrite goes through awk -v, never sed
# ============================================================================

# -- Respect a pre-set location (tests point these at a temp dir)
BOOKMARKS_FILE="${BOOKMARKS_FILE:-${HOME}/.zsh/bookmarks.txt}"
BOOKMARK_STACK="${BOOKMARK_STACK:-${HOME}/.zsh/bookmark_stack.txt}"
_BM_RESERVED=(list ls help -h stats check back edit prune tag untag tags scope)

[[ -f "$BOOKMARKS_FILE" ]] || command touch "$BOOKMARKS_FILE"
[[ -f "$BOOKMARK_STACK" ]] || command touch "$BOOKMARK_STACK"

# ============================================================================
# Internals
# ============================================================================

# -- Short lowercase hostname, the key used for per-machine scope
_bm_host() {
   command hostname -s 2>/dev/null | command tr '[:upper:]' '[:lower:]'
}

_bm_now() {
   command date +%s 2>/dev/null || python3 -c "import time; print(int(time.time()))"
}

# -- v1 (colon) -> v2 (pipe). Runs once; a v2 file always contains a pipe.
_bm_migrate() {
   [[ -s "$BOOKMARKS_FILE" ]] || return 0
   command grep -q '|' "$BOOKMARKS_FILE" && return 0
   local backup="${BOOKMARKS_FILE}.v1-$(command date +%Y%m%d)"
   command cp "$BOOKMARKS_FILE" "$backup"
   command awk -F: 'NF >= 2 { printf "%s|%s|%s|%s||any\n", $1, $2, ($3 == "" ? 0 : $3), ($4 == "" ? 0 : $4) }' "$backup" > "$BOOKMARKS_FILE"
   echo "📚 bm: bookmarks migrated to v2 format (tags + scope). Backup: $backup"
}
_bm_migrate

# -- Print the full line for an exact name, or nothing
_bm_get() {
   command awk -F'|' -v n="$1" '$1 == n { print; exit }' "$BOOKMARKS_FILE" 2>/dev/null
}

_bm_exists() {
   [[ -n "$(_bm_get "$1")" ]]
}

# -- Field accessors on a line: _bm_f <line> <n>
_bm_f() {
   local line="$1" n="$2"
   echo "$line" | command awk -F'|' -v n="$n" '{ print $n }'
}

# -- Remote targets look like host:/path or host: and never start with /
_bm_is_remote() {
   [[ "$1" == *:* && "$1" != /* ]]
}

# -- Visible on this machine: scope any, or scope == this host
_bm_visible() {
   local scope="$1"
   [[ -z "$scope" || "$scope" == "any" || "$scope" == "$(_bm_host)" ]]
}

# -- Local dir exists, or remote (not checked). Prints ✓ / ✗ / ⇄
_bm_status_mark() {
   local target="$1"
   if _bm_is_remote "$target"; then
      echo "⇄"
   elif [[ -d "$target" ]]; then
      echo "✓"
   else
      echo "✗"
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
   command sort -t'|' -k3,3nr "$BOOKMARKS_FILE" | command awk -F'|' -v tag="$tag" -v all="$show_all" -v host="$host" '
      NF < 2 { next }
      {
         scope = ($6 == "" ? "any" : $6)
         if (!all && scope != "any" && scope != host) next
         if (tag != "") {
            n = split($5, t, ",")
            hit = 0
            for (i = 1; i <= n; i++) if (t[i] == tag) hit = 1
            if (!hit) next
         }
         print
      }'
}

# -- Replace the line for <name> with <newline>, or append if absent.
# -- awk -v keeps slashes, spaces and ampersands in paths safe.
_bm_put() {
   local name="$1" newline="$2" tmp
   tmp="$(command mktemp)"
   command awk -F'|' -v n="$name" -v repl="$newline" '
      $1 == n { if (!done) { print repl; done = 1 }; next }
      { print }
      END { if (!done) print repl }' "$BOOKMARKS_FILE" > "$tmp" && command mv "$tmp" "$BOOKMARKS_FILE"
}

_bm_delete_line() {
   local name="$1" tmp
   tmp="$(command mktemp)"
   command awk -F'|' -v n="$name" '$1 != n' "$BOOKMARKS_FILE" > "$tmp" && command mv "$tmp" "$BOOKMARKS_FILE"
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
  bm <name>                  Jump. Local = cd. Remote = ssh into host at that path
  bm <name> <path>           Save a local directory
  bm <name> .                Save current directory
  bm .                       Quick save (uses folder name)
  bm <name> host:/path       Save a REMOTE directory (host = ssh config alias)
  bm <name> host:            Remote home directory
     ... --tag a,b           Tags on save
     ... --here              Visible only on this machine
     ... --scope <host|any>  Explicit scope

FILTER / ORGANISE:
  bm ls [tag] [--all]        List; by tag; --all includes other machines' entries
  bm tag <name> <a,b>        Set tags           bm untag <name>   Clear tags
  bm tags                    Every tag with its count
  bm scope <name> here|any|<host>

MAINTAIN:
  bm stats | check | prune | edit | back | help

OTHER COMMANDS:
  bml [tag]                  List + zoxide recent dirs
  bmrm <name>                Remove             bmrename <old> <new>
  bmcode <name>              Open in VS Code (remote via Remote-SSH)

EXAMPLES:
  bm devtools ~/my-tools/hubers-devtools-system --tag tools
  bm wgit work-mac:/Users/mhubers/git --tag work
  bm ace ~/.claude --here
  bm ls work
  bm wgit                    # ssh work-mac, lands in /Users/mhubers/git
EOF
}

# ============================================================================
# Save
# ============================================================================

_bm_save() {
   local name="$1" target="$2"
   shift 2
   local tags="" scope="any"
   while [[ $# -gt 0 ]]; do
      case "$1" in
         --tag|--tags) tags="$2"; shift 2 ;;
         --here)       scope="$(_bm_host)"; shift ;;
         --scope)      scope="$2"; shift 2 ;;
         *)            echo "❌ Unknown option: $1"; return 1 ;;
      esac
   done
   [[ "$scope" == "here" ]] && scope="$(_bm_host)"

   if [[ "$name" == *'|'* || "$name" == *,* ]]; then
      echo "❌ Bookmark names cannot contain '|' or ','"
      return 1
   fi
   if (( ${_BM_RESERVED[(I)$name]} )); then
      echo "⚠️  '$name' is a subcommand; 'bm $name' would run it instead of jumping"
      read -q "REPLY?   Continue anyway? (y/n) "; echo ""
      [[ "$REPLY" != "y" ]] && return 1
   fi

   if _bm_is_remote "$target"; then
      local host="${target%%:*}" rpath="${target#*:}"
      [[ -n "$host" ]] || { echo "❌ Remote target needs a host: host:/path"; return 1; }
      [[ -z "$rpath" || "$rpath" == /* || "$rpath" == '~'* ]] || { echo "❌ Remote path must be absolute (or empty for home): $target"; return 1; }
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
   fi

   local existing count=0
   existing="$(_bm_get "$name")"
   if [[ -n "$existing" ]]; then
      echo "⚠️  Bookmark '$name' already exists:"
      echo "   Current: $(_bm_f "$existing" 2)"
      echo "   New:     $target"
      read -q "REPLY?   Update? (y/n) "; echo ""
      [[ "$REPLY" != "y" ]] && { echo "❌ Cancelled"; return 1; }
      count="$(_bm_f "$existing" 3)"
      [[ -z "$tags" ]] && tags="$(_bm_f "$existing" 5)"
   fi

   _bm_put "$name" "${name}|${target}|${count:-0}|$(_bm_now)|${tags}|${scope}"
   local extra=""
   [[ -n "$tags" ]] && extra+="  tags: $tags"
   [[ "$scope" != "any" ]] && extra+="  scope: $scope"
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
   line="$(_bm_get "$name")"
   [[ -z "$line" ]] && { echo "❌ Bookmark '$name' not found"; return 1; }
   tags="${tags//[[:space:]]/}"
   _bm_put "$name" "${name}|$(_bm_f "$line" 2)|$(_bm_f "$line" 3)|$(_bm_f "$line" 4)|${tags}|$(_bm_f "$line" 6)"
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
   line="$(_bm_get "$name")"
   [[ -z "$line" ]] && { echo "❌ Bookmark '$name' not found"; return 1; }
   [[ "$scope" == "here" ]] && scope="$(_bm_host)"
   scope="$(echo "$scope" | command tr '[:upper:]' '[:lower:]')"
   _bm_put "$name" "${name}|$(_bm_f "$line" 2)|$(_bm_f "$line" 3)|$(_bm_f "$line" 4)|$(_bm_f "$line" 5)|${scope}"
   echo "✅ $name scope: $scope"
}

# ============================================================================
# Jump
# ============================================================================

_bm_jump() {
   local name="$1"
   local line
   line="$(_bm_get "$name")"

   if [[ -z "$line" ]]; then
      local matches
      matches="$(_bm_rows --all | command grep -i -- "$name")"
      local match_count
      match_count="$(echo -n "$matches" | command grep -c '|' 2>/dev/null)"
      if [[ "$match_count" -eq 1 ]]; then
         line="$matches"
         echo "🔍 Fuzzy matched: '$name' → '$(_bm_f "$line" 1)'"
      elif [[ "$match_count" -gt 1 ]]; then
         echo "🔍 Multiple matches for '$name':"
         echo "$matches" | while IFS='|' read -r n t rest; do
            echo "   • $n → $t"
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
   (( count++ ))
   _bm_put "$matched_name" "${matched_name}|${target}|${count}|$(_bm_now)|${tags}|${scope}"

   if _bm_is_remote "$target"; then
      local host="${target%%:*}" rpath="${target#*:}"
      echo "⇄  ssh $host${rpath:+ → $rpath}"
      if [[ -n "$rpath" ]]; then
         ssh -t "$host" "cd '${rpath}' 2>/dev/null || { echo '-ERROR- no such dir on $host: ${rpath}'; }; exec \$SHELL -l"
      else
         ssh "$host"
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
   cd "$target"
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

   # -- Tab-delimited rows: name, target, tags, scope-marker
   local rows
   rows="$(_bm_rows | command awk -F'|' '{ printf "%s\t%s\t%s\t%s\n", $1, $2, ($5 == "" ? "-" : $5), ($6 == "" || $6 == "any" ? "" : "@" $6) }')"

   # -- Preview runs under $SHELL -c with no rc file, so keep it plain sh.
   local preview='t={2}; case "$t" in
      /*) if [ -d "$t" ]; then
            if command -v eza >/dev/null 2>&1; then eza -la --git --group-directories-first --color=always "$t" | head -40; else ls -la "$t" | head -40; fi
            echo; git -C "$t" status -sb 2>/dev/null | head -8
          else echo "✗ missing: $t"; fi ;;
      *)  echo "⇄ remote bookmark"; echo "host: ${t%%:*}"; echo "path: ${t#*:}"; echo; echo "Enter = ssh in" ;;
   esac'

   local selection
   selection="$(echo "$rows" | fzf --height=70% --reverse --delimiter='\t' \
      --with-nth=1,2,3,4 --tabstop=2 \
      --prompt='📚 Bookmark> ' --header='name  target  tags  scope' \
      --preview="$preview" --preview-window=right:55%:wrap)"
   [[ -z "$selection" ]] && return 1
   _bm_jump "$(echo "$selection" | command cut -f1)"
}

# ============================================================================
# List
# ============================================================================

bml() {
   local tag="" show_all=0 a
   for a in "$@"; do
      case "$a" in
         --all) show_all=1 ;;
         *)     tag="$a" ;;
      esac
   done
   local title="📚 Your Bookmarks"
   [[ -n "$tag" ]] && title+="  (tag: $tag)"
   [[ $show_all -eq 1 ]] && title+="  (all machines)"
   echo "$title"
   echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

   if [[ ! -s "$BOOKMARKS_FILE" ]]; then
      echo ""
      echo "  (no bookmarks yet)"
      echo "💡 Create one: bm name /path   or   bm .   or   bm name host:/path"
   else
      echo ""
      local shown=0
      _bm_rows "$@" | while IFS='|' read -r name target count ts tags scope; do
         local mark extra=""
         mark="$(_bm_status_mark "$target")"
         [[ -n "$tags" ]] && extra+="  [$tags]"
         [[ -n "$scope" && "$scope" != "any" ]] && extra+="  @$scope"
         [[ "$count" -gt 0 ]] && extra+="  (used $count)"
         printf "  %s %-18s → %s%s\n" "$mark" "$name" "$target" "$extra"
      done
      local hidden
      hidden="$(( $(command awk -F'|' 'NF >= 2' "$BOOKMARKS_FILE" | command wc -l) - $(_bm_rows "$@" | command wc -l) ))"
      echo ""
      [[ $hidden -gt 0 && $show_all -eq 0 ]] && echo "  ($hidden hidden by tag/scope; bm ls --all shows every machine's)"
      echo "💡 Jump: bm <name>  |  Tags: bm tags  |  Remove: bmrm <name>  |  ✓ local ⇄ remote ✗ missing"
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
   line="$(_bm_get "$1")"
   [[ -z "$line" ]] && { echo "❌ Bookmark '$1' not found"; return 1; }
   echo "🗑️  Remove bookmark '$1'?"
   echo "   Target: $(_bm_f "$line" 2)"
   read -q "REPLY?   Confirm? (y/n) "; echo ""
   [[ "$REPLY" != "y" ]] && { echo "❌ Cancelled"; return 1; }
   _bm_delete_line "$1"
   echo "✅ Removed: $1"
}

bmrename() {
   [[ -z "$1" || -z "$2" ]] && { echo "Usage: bmrename <old-name> <new-name>"; return 1; }
   local line
   line="$(_bm_get "$1")"
   [[ -z "$line" ]] && { echo "❌ Bookmark '$1' not found"; return 1; }
   _bm_exists "$2" && { echo "❌ Bookmark '$2' already exists"; return 1; }
   _bm_delete_line "$1"
   _bm_put "$2" "${2}|$(_bm_f "$line" 2)|$(_bm_f "$line" 3)|$(_bm_f "$line" 4)|$(_bm_f "$line" 5)|$(_bm_f "$line" 6)"
   echo "✅ Renamed: $1 → $2"
}

bmedit() {
   local editor="${EDITOR:-vim}"
   echo "📝 Opening bookmarks in $editor"
   echo "   Format: name|target|count|timestamp|tags|scope"
   $editor "$BOOKMARKS_FILE"
   echo "✅ Done. Run 'bml' to see changes."
}

# ============================================================================
# Check / Prune / Stats / Back
# ============================================================================

bmcheck() {
   [[ -s "$BOOKMARKS_FILE" ]] || { echo "📚 No bookmarks to check"; return 0; }
   echo "🔍 Checking bookmark targets (remote ones are not probed)"
   echo ""
   local broken=0 valid=0 remote=0
   while IFS='|' read -r name target rest; do
      [[ -z "$name" ]] && continue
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
   echo "📊 $valid valid, $remote remote, $broken broken"
   [[ $broken -gt 0 ]] && echo "💡 Remove broken ones: bm prune"
   return 0
}

_bm_prune() {
   [[ -s "$BOOKMARKS_FILE" ]] || { echo "📚 No bookmarks to prune"; return 0; }
   local broken_names=()
   while IFS='|' read -r name target rest; do
      [[ -z "$name" ]] && continue
      _bm_is_remote "$target" && continue
      # -- Only prune entries scoped to this machine or to any: a path that is
      # -- missing here may be perfectly valid on the machine it was scoped to.
      local scope
      scope="$(_bm_f "$(_bm_get "$name")" 6)"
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
      [[ "$count" -gt 0 ]] && printf "   %-20s %d jumps\n" "$name" "$count"
   done
   echo ""
   echo "🕐 Recently Added:"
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
   cd "$prev"
}

# ============================================================================
# VS Code
# ============================================================================

bmcode() {
   command -v code &> /dev/null || { echo "❌ VS Code 'code' command not found"; return 1; }
   [[ -z "$1" ]] && { echo "Usage: bmcode <name>"; return 1; }
   local line
   line="$(_bm_get "$1")"
   [[ -z "$line" ]] && { echo "❌ Bookmark '$1' not found"; return 1; }
   local target
   target="$(_bm_f "$line" 2)"
   if _bm_is_remote "$target"; then
      local host="${target%%:*}" rpath="${target#*:}"
      echo "⇄  Opening in VS Code via Remote-SSH: $host ${rpath:-~}"
      code --remote "ssh-remote+${host}" "${rpath:-~}"
      return $?
   fi
   [[ -d "$target" ]] || { echo "❌ Path no longer exists: $target"; return 1; }
   echo "📂 Opening in VS Code: $target"
   code "$target"
}

# ============================================================================
# Tab completion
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
compdef _bm_completion bm
compdef _bm_names_desc bmrm bmcode bmrename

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
