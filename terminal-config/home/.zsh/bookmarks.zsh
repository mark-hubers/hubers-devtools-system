#!/bin/zsh
# ============================================================================
# Bookmark System (v2: labels, notes, per-machine scope, remote bookmarks)
# ============================================================================
# One command, bm. What it takes is written down in ONE place: the help
# text (_bm_help below, `bm help` at the prompt). It is not repeated here.
# The copy that stood in this comment went stale with every new command
# (on 2026-12-26 it was missing note, here, tree, next, peek and undo).
# Beside bm: bml (the list), bmrm, bmrename, bmcode.
#
# File format (v2, pipe-delimited, one per line):
#   name|target|count|timestamp|tags|scope|note
#   note   : one short line, optional. A row with no note has six fields.
#   target : /abs/path            local directory
#            host:/abs/path       remote, host is an ssh config Host alias
#            host:                remote, home directory
#   tags   : the bookmark's labels, a comma list, may be empty. The field
#            keeps its old name in the file and in this code's variables.
#   scope  : any | <short hostname, lowercase>
# A v1 file (name:path:count:timestamp) is migrated on first load; the
# original is kept as bookmarks.txt.v1-<date>.
#
# "tag" became "label" on 2026-12-24 (Mark's choice, after a review). `bm tab`
# and `bm tag` were one letter apart, and the tag side wrote with no question:
# `bm tag NAME` with nothing after it wiped every tag. Now a tab is on the
# screen and a label is on a bookmark, and the two words share no letters
# past the first. The old words (tag, tags, untag, --tag) say the new word
# and change nothing. A label is letters, digits, _ . and - only.
#
# Where a bookmark works (2026-09-20, after Mark found one merged list of
# every Mac's bookmarks hard to read):
#   - A local path is machine-specific, so saving one scopes it to THIS Mac
#     unless you say --any (a repo you have cloned on every Mac).
#   - A remote host:/path works from anywhere, so it is scope any.
#   - The list is this Mac's: THIS MAC, then REMOTE HOSTS. A row this file
#     holds for another Mac is counted in one line at the end and listed
#     with `bm ls --all` (2026-12-26; before that it had a group of its own).
#   - `bm <name>` for a row that is for the OTHER Mac ssh's you there, into
#     that directory, using the BM_HOST_SSH alias for that machine.
#   - Each Mac has its own file. bm never copies it, or anything else,
#     between Macs (Mark, 2026-12-26). `bm ls @mbp` reads the other Mac's
#     list live and keeps nothing.
#
# Safety rules (each one closed a reviewed bug, 2026-09-19):
#   - Every field is validated before it is written: no '|', newline or tab
#     anywhere; names also reject ','. That holds for save, tag, scope, rename.
#   - awk gets user data through ENVIRON[], never -v: -v expands backslash
#     escapes and turned "a\b" into "a" + backspace.
#   - Rewrites take a lock and use a temp file in the same directory, so two
#     shells jumping at once cannot lose each other's write.
#   - A command that reads a row, changes it and writes it back does all
#     three under that one lock (_bm_locked), or lets awk change the row it
#     finds in the file (_bm_touch). Until 2026-12-24 the read came before
#     the lock, and a forced overlap of two shells lost one shell's label.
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
# -- The tab `bm next` went to last, so the next one goes on from there. One
# -- line, a tty. A file and not a variable: `bm next` is typed in whatever
# -- shell tab is at hand, and each tab has its own variables.
BM_NEXT_FILE="${BM_NEXT_FILE:-${HOME}/.zsh/bookmark_next.txt}"
# -- iTerm2's own command line tool. It comes inside iTerm2.app (3.7.10
# -- here), and gives every tab with its state. Set to nothing to never use it
# -- (BM_IT2= in ~/.zshrc_local): the AppleScript way is then used, as it
# -- is when it2 is missing or gives no answer.
# -- Measured 2026-12-26 on the Studio, 15 tabs: it2 about 100 ms, the
# -- AppleScript walk 700 ms. Tab numbers and folders the same, 15 of 15.
BM_IT2="${BM_IT2-it2}"
# -- A note is one short line: the list stays narrow with it under a folder
# -- (kept when the file is loaded again, so a value set by hand stays)
(( ${+BM_NOTE_MAX} )) || typeset -gi BM_NOTE_MAX=60
# -- The list as it was before the last change to it, for `bm undo`. One
# -- copy, next to the list. A jump only counts a use and is no change.
BM_UNDO_FILE="${BM_UNDO_FILE:-${BOOKMARKS_FILE}.undo}"
# -- rm, rename and code are not commands (bmrm, bmrename, bmcode are).
# -- They are in this list so that none of them can be a bookmark's name.
_BM_RESERVED=(list ls help -h stats check back edit prune undo label labels waiting next peek note here tree tag untag tags scope tabs tab go rm rename code)
# -- Words a label cannot be: `bm tabs <label>` and `bm label <name> <word>`
# -- read them as commands.
_BM_NOT_A_LABEL=(ls list save restore set clear)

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

# -- A list of labels as typed, made tidy: spaces out, empty pieces out, a
# -- label named twice kept once. Prints the comma list.
_bm_labels_tidy() {
   local -aU list
   list=(${(s:,:)${1//[[:space:]]/}})
   print -r -- "${(j:,:)list}"
}

# -- May these labels be ADDED to a bookmark? A label is a plain word:
# -- letters, digits, _ . and -, not starting with - or a dot. A star or a
# -- space in one is a typing slip, and `--all` is an option, not a label.
# -- Dropping is not checked here: a label that got into the file by hand
# -- has to be droppable whatever it holds.
# -- Usage: _bm_labels_ok <comma list>; prints the reason and fails
_bm_labels_ok() {
   local one
   for one in ${(s:,:)1}; do
      if [[ "$one" == *[^A-Za-z0-9_.-]* || "$one" == [-.]* ]]; then
         echo "❌ A label is letters, digits, _ . and - only. Not: '$one'"
         return 1
      fi
      if (( ${_BM_NOT_A_LABEL[(Ie)$one]} )); then
         echo "❌ '$one' is a command word of bm, so it cannot be a label"
         return 1
      fi
   done
   return 0
}

# -- A folder the way it is shown: ~ for the home folder and what is under
# -- it. A plain ${x/#$HOME/~} also turned /Users/mark-other into ~-other.
_bm_tilde() {
   if [[ "$1" == "$HOME" ]]; then
      print -r -- "~"
   elif [[ "$1" == "$HOME"/* ]]; then
      print -r -- "~${1#"$HOME"}"
   else
      print -r -- "$1"
   fi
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

# -- A row from its seven pieces:
# --    name|target|count|time|labels|scope|note
# -- The note is only written when there is one. A bookmark with no note is
# -- the six fields it always was.
# -- Every command that writes a whole row builds it here. Built by hand in
# -- four places, the first one to forget the note would have dropped it.
# -- Usage: _bm_row <name> <target> <count> <time> <labels> <scope> <note>
_bm_row() {
   print -r -- "${1}|${2}|${3}|${4}|${5}|${6}${7:+|$7}"
}

# -- The same row with a new name, new labels, a new scope or a new note:
# -- _bm_row_with <row> <field number> <value>. Everything else stays.
_bm_row_with() {
   local -a parts
   parts=("${(@s:|:)1}")
   parts[$2]="$3"
   _bm_row "${parts[1]}" "${parts[2]}" "${parts[3]}" "${parts[4]}" "${parts[5]}" "${parts[6]}" "${parts[7]}"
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
   _bm_locked _bm_rewrite_now "$1"
}

# -- The rows of file $1 with the use count and the time of use left out, in
# -- REPLY (no copy of the shell is made: this runs on every write). Two
# -- files with the same REPLY differ only in what a jump writes.
_bm_plain_rows() {
   local line
   local -a parts out
   REPLY=""
   [[ -s "$1" ]] || return 0
   for line in "${(@f)$(< "$1")}"; do
      parts=("${(@s:|:)line}")
      parts[3]=""
      parts[4]=""
      out+=("${(j:|:)parts}")
   done
   REPLY="${(F)out}"
}

# -- Before a write that CHANGES the list (not one that only counts a jump):
# -- keep the list as it is now, for `bm undo`. Called with the lock held,
# -- $1 = the file about to take the list's place. A copy that cannot be
# -- made does not stop the save; the save says so.
_bm_keep_for_undo() {
   local REPLY was
   [[ -e "$BOOKMARKS_FILE" ]] || return 0
   _bm_plain_rows "$BOOKMARKS_FILE"
   was="$REPLY"
   _bm_plain_rows "$1"
   [[ "$was" == "$REPLY" ]] && return 0
   if command cp "$BOOKMARKS_FILE" "${BM_UNDO_FILE}.new" 2> /dev/null && command mv "${BM_UNDO_FILE}.new" "$BM_UNDO_FILE" 2> /dev/null; then
      return 0
   fi
   command rm -f "${BM_UNDO_FILE}.new" 2> /dev/null
   echo "⚠ bm: could not keep a copy for bm undo. This change cannot be undone"
}

# -- The rewrite itself. Only _bm_rewrite calls it, with the lock held.
_bm_rewrite_now() {
   local prog="$1" tmp
   tmp="$(command mktemp "${BOOKMARKS_FILE}.XXXXXX")" || { echo "❌ bm: could not make a temporary file. Nothing was saved"; return 1; }
   if command awk -F'|' "$prog" "$BOOKMARKS_FILE" > "$tmp"; then
      command chmod 644 "$tmp"
      _bm_keep_for_undo "$tmp"
      if command mv "$tmp" "$BOOKMARKS_FILE"; then
         # -- the ~names follow the file: a save, a rename, a removal
         _bm_named_dirs
         return 0
      fi
   fi
   command rm -f "$tmp"
   echo "❌ bm: could not save. The bookmarks are as they were"
   return 1
}

# -- Run a command with the bookmark file locked: _bm_locked <function> [args].
# -- A command that reads a row, works out a new one and writes it back runs
# -- all of it in here. Then no other shell can write between the read and
# -- the write.
# -- _bm_lock_held is local to this call, and zsh lets every function called
# -- from here see it. So a _bm_rewrite further down does not ask for the
# -- lock a second time. It would wait 5 seconds for itself and then fail.
_bm_locked() {
   if [[ -n "${_bm_lock_held:-}" ]]; then
      "$@"
      return $?
   fi
   local _bm_lock_held=1 lockfd="" rc=0
   local lockfile="${BOOKMARKS_FILE}.lock"
   if (( $+builtins[zsystem] )); then
      # -- zsystem flock opens an EXISTING file; it will not create one
      [[ -f "$lockfile" ]] || : > "$lockfile"
      zsystem flock -t 5 -f lockfd "$lockfile" 2>/dev/null || { echo "❌ bm: another bm is writing the bookmarks. Nothing was saved. Try again"; return 1; }
   fi
   "$@"
   rc=$?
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

# -- A jump was made: one more use, and the time of it. awk changes the row
# -- it finds in the file at that moment, with the lock held. So a label
# -- another shell added a moment ago stays, and a bookmark removed a moment
# -- ago is not written back. Until 2026-12-24 the jump wrote back the whole
# -- row as it had read it earlier.
_bm_touch() {
   local -x BM_N="$1" BM_NOW
   BM_NOW="$(_bm_now)"
   _bm_rewrite '
      BEGIN { OFS = "|" }
      $1 == ENVIRON["BM_N"] && !done { $3 = ($3 ~ /^[0-9]+$/ ? $3 + 1 : 1); $4 = ENVIRON["BM_NOW"]; done = 1 }
      { print }'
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
      help|-h)   shift; _bm_help "$@"; return $? ;;
      # -- Taken out on 2026-12-26 (Mark, after a look at what he types:
      # -- never this). The word stays reserved, so it says where to look
      # -- and can never become a bookmark's name by accident.
      stats)     echo "❌ bm has no stats any more. The list, most used first: bm ls"; return 1 ;;
      check)     bmcheck; return $? ;;
      back)      bmback; return $? ;;
      edit)      bmedit; return $? ;;
      prune)     _bm_prune; return $? ;;
      label)     shift; _bm_label_edit "$@"; return $? ;;
      labels)    shift; _bm_label_list "$@"; return $? ;;
      waiting)   _bm_waiting; return $? ;;
      # -- It switches tabs, so a word it does not know is refused: until
      # -- 2026-12-26 `bm next --dry` went to a tab all the same.
      next)      (( $# == 1 )) || { echo "❌ bm next takes no other word. It went nowhere"; return 1; }
                 _bm_next; return $? ;;
      peek)      shift; _bm_peek "$@"; return $? ;;
      note)      shift; _bm_note "$@"; return $? ;;
      # -- More words after it: not a save of a bookmark called "here"
      here)      (( $# == 1 )) || { echo "❌ bm here takes no other word. Save this folder: bm <name> ."; return 1; }
                 _bm_here; return $? ;;
      tree)      shift; _bm_tree "$@"; return $? ;;
      # -- The words from before 2026-12-24. They say the new word and write
      # -- nothing. Without these lines `bm tag NAME x` would SAVE a bookmark
      # -- called "tag" whenever a folder called NAME sits in this folder.
      tag)       echo "❌ bm tag is now bm label. Nothing was changed"
                 echo "   Add, drop:  bm label ${2:-<name>} +new -old"
                 echo "   Replace:    bm label ${2:-<name>} set a,b"
                 return 1 ;;
      untag)     echo "❌ bm untag is now: bm label ${2:-<name>} clear. Nothing was changed"; return 1 ;;
      tags)      echo "❌ bm tags is now bm labels. Type: bm labels${2:+ $2}${3:+ $3}"; return 1 ;;
      scope)     shift; _bm_scope "$@"; return $? ;;
      tabs)      shift; _bm_tabs "$@"; return $? ;;
      tab)       shift; _bm_tab "$@"; return $? ;;
      # -- `bm go` was this command's first name, for one day. Without this
      # -- line `bm go <name>` would SAVE a bookmark called "go" whenever a
      # -- folder of that name sits in the current folder.
      go)        echo "❌ bm go is now bm tab. Type: bm tab ${2:-<name>}"; return 1 ;;
      undo)      (( $# == 1 )) || { echo "❌ bm undo takes no other word. Nothing was changed"; return 1; }
                 _bm_undo; return $? ;;
      # -- Not commands. Until 2026-12-26 `bm rm .` saved this folder as a
      # -- bookmark called "rm", and `bm rm NAME` looked for a folder NAME.
      rm)        echo "❌ bm has no rm. Remove a bookmark: bmrm ${2:-<name>}"
                 echo "   Nothing was saved or removed"; return 1 ;;
      rename)    echo "❌ bm has no rename. Rename a bookmark: bmrename ${2:-<old>} ${3:-<new>}"
                 echo "   Nothing was saved or renamed"; return 1 ;;
      code)      echo "❌ bm has no code. Open a bookmark in VS Code: bmcode ${2:-<name>}"
                 echo "   Nothing was saved or opened"; return 1 ;;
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

# -- Two sizes (Mark, 2026-12-26: the one help was 113 lines).
# --    bm help       the commands for every day, on one screen
# --    bm help all   every command
# -- A new command goes into the long one. Into the short one only when it
# -- is for every day: the test holds it to 30 lines.
# -- Usage: bm help [all]
_bm_help() {
   case "${1:-}" in
      "")           _bm_help_short ;;
      all|--all|-a) _bm_help_all ;;
      *)            echo "❌ bm help, or bm help all. Not: bm help $1"; return 1 ;;
   esac
}

_bm_help_short() {
   cat << 'EOF'
📚 bm: bookmarks for folders, and the tabs they are open in

  bm                    Pick a bookmark from a list, jump to it
  bm <name>             Jump there
  bm <name>/<sub>       Jump to a folder under it
  bm <name> .           Save the folder you are in
  bm .                  The same, named after the folder
  bm here               Which bookmark is this folder?
  bm ls [label]         The list
  bm note <name> words  A short note on a bookmark
  bm labels             Each label and its bookmarks

  bm tab                Pick a bookmark, go to its tab
  bm tab <name>         Go to that tab. Opens one if none
  bm tabs ls            Every open tab and what runs in it
  bm waiting            The AI sessions that wait on you
  bm next               Go to the first one that waits
  bm peek <name>        Print the last lines of that tab

  bm undo               Take back the last change to the list
  bmrm <name>           Remove one
  bmrename <old> <new>  Rename one

💡 Every command: bm help all
EOF
}

_bm_help_all() {
   cat << 'EOF'
📚 Bookmark System - every command   (the short one: bm help)

A tab is on your screen. A label is on a bookmark, to group bookmarks.

JUMP / SAVE:
  bm                    Pick a bookmark from a list, jump to it
  bm <name>             Jump. A folder here: cd. Another Mac or
                        a remote host: ssh into that folder
  bm <name>/<sub>       Jump to a folder under a bookmark
  ~<name>               The bookmark's folder, in any command:
                        cp notes.md ~ace/   ls ~ace/<TAB>
  bm back               Back to where this shell was before
  bm here               Which bookmark is this folder?
  bm <name> <folder>    Save a folder, for THIS Mac
  bm <name> .           Save the folder you are in
  bm .                  The same, named after the folder
  bm <name> host:/path  Save a folder on a remote host
                        (host = a name from ~/.ssh/config)
     ... --label a,b    Labels, when you save
     ... --any          The same folder is on every Mac
  bm tree [folder] +label   A bookmark for each folder right
                        under one. Lists them and asks first
     ... --dry          Show what it would add. Adds nothing

THE LIST (bm ls):
  THIS MAC       ✓ the folder is here   ✗ it is missing here
  REMOTE HOSTS   ⇄ bm <name> ssh's into host:/path
  bm ls <label>         Only the bookmarks with that label
  bm ls --all           Also the rows this file holds for
                        another Mac (bm <name> ssh's there)
  bm ls @mbp            The other Mac's own list, read from
                        it over ssh right now. Nothing is
                        copied or kept. @studio from the mbp

NOTES:
  bm note <name>              Show a bookmark's note
  bm note <name> a few words  Set it: one short line, shown
                              under the folder in the list
  bm note <name> clear        Take it off

LABELS:
  bm labels             Every label and the names under it
  bm labels <label>     One label: each bookmark's tab and note
  bm labels --all       Every label that way (long)
  bm label <name>       Show one bookmark's labels
  bm label <name> +a -b     Add a, drop b. The rest stay
  bm label <name> set a,b   The list becomes a,b
  bm label <name> clear     Drop all labels of that bookmark
  bm labels clear <label>   Take one label off every
                            bookmark. Asks first

TABS (iTerm2 only):
  bm tab                Pick a bookmark, go to its tab. The
                        list shows each tab and what runs in
                        it. At a tab with no AI it offers
                        things to start. That list is yours:
                        ~/.zsh/bookmarks-start.txt
  bm tab <name>         Go to that bookmark's tab. Opens one
                        when there is none
     ... --claude       Also start claude there, named after
                        the bookmark. Only at a shell prompt
  bm waiting            The AI sessions that are not at work,
                        what needs you first. Under each:
                        Claude's own line on where it stands
  bm next               Go to the one that waits on you, or
                        is done. Again: the one after it
  bm peek <name> [n]    Print the last lines of that tab
                        here. You stay where you are
  bm tabs ls            Every open tab: what runs, and where
                        waiting = blocked until you act
                        done    = finished, not looked at
                        idle    = nothing new for you
                        working = at work
                        no AI   = a shell prompt
                        (Claude and Copilot report these to
                        iTerm2. Without iTerm2's it2: only
                        Claude, as busy or idle)
  bm tabs <label>       A tab for each bookmark with that
                        label. Skips a folder that has a tab.
                        Asks before it opens more than one
     ... --claude       Also start a new claude in each
     ... --continue     The same, and pick up the folder's
                        last chat where it has one
     ... --dry          Show what would open. Opens nothing
  bm tabs save          Remember which Claude session runs in
                        which tab. Keeps the save before it
  bm tabs restore       After a reboot: start each one again
     ... --dry          Show what would start. Starts nothing

KEEP IT TIDY:
  bm check              Which folders are still there
  bm prune              Remove bookmarks whose folder is gone
                        from this Mac. Asks first
  bm undo               Put the list back as it was before the
                        last change to it. Shows it, asks first.
                        Typed again: the change is back
  bm scope <name> here|any|<mac>
                        Which Mac a bookmark is for
  bm edit               Open the file in your editor
  bmrm <name>           Remove one
  bmrename <old> <new>  Rename one
  bmcode <name>         Open it in VS Code

EXAMPLES:
  bm ace ~/.claude
  bm devtools ~/my-tools/hubers-devtools-system --any
  bm wgit work-mac:/Users/mhubers/git --label work
  bm ls work
  bm label ace +now
  bm tab ace --claude
  bm note ace my Claude setup and rules
  bm ace/scripts
  bm tree ~/work/ghe +gh --dry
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
         --label|--labels) [[ -n "${2:-}" ]] || { echo "❌ $1 needs a value"; return 1; }; tags="$2"; shift 2 ;;
         --tag|--tags) echo "❌ $1 is now --label. Nothing was saved"; return 1 ;;
         --here)       scope="here"; scope_given=1; shift ;;
         --any)        scope="any"; scope_given=1; shift ;;
         --scope)      [[ -n "${2:-}" ]] || { echo "❌ --scope needs a value"; return 1; }; scope="$2"; scope_given=1; shift 2 ;;
         *)            echo "❌ Unknown option: $1"; return 1 ;;
      esac
   done

   _bm_validate name "$name" || return 1
   tags="$(_bm_labels_tidy "$tags")"
   _bm_labels_ok "$tags" || return 1
   if [[ "$scope" == "here" ]]; then
      scope="$(_bm_host)"
      [[ -n "$scope" ]] || { echo "❌ --here: cannot determine this machine's hostname"; return 1; }
   fi
   scope="$(echo "$scope" | command tr '[:upper:]' '[:lower:]')"
   _bm_validate scope "$scope" || return 1

   if (( ${_BM_RESERVED[(I)$name]} )); then
      echo "⚠️  '$name' is a command word of bm: 'bm $name' would run that, not jump"
      _bm_confirm "Save a bookmark called '$name' anyway?" || return 1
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

   local existing
   existing="$(_bm_get "$name" all)"
   if [[ -n "$existing" ]]; then
      echo "⚠️  Bookmark '$name' already exists:"
      echo "   Now: $(_bm_f "$existing" 2)"
      echo "   New: $target"
      _bm_confirm "Point '$name' at the new one?" || { echo "❌ Cancelled"; return 1; }
   fi
   # -- The question is asked with no lock held: it can sit there a minute.
   # -- The row is read again under the lock, and that one is built on.
   _bm_locked _bm_save_write "$name" "$target" "$tags" "$scope" "$scope_given"
}

# -- The write of a save, with the lock held. An existing bookmark of the
# -- name keeps its use count, and its labels and scope unless new ones came.
# -- Usage: _bm_save_write <name> <target> <labels> <scope> <scope given: 0|1>
_bm_save_write() {
   local name="$1" target="$2" tags="$3" scope="$4" scope_given="$5"
   local existing count=0 note=""
   existing="$(_bm_get "$name" all)"
   if [[ -n "$existing" ]]; then
      count="$(_bm_f "$existing" 3)"
      [[ -z "$tags" ]] && tags="$(_bm_f "$existing" 5)"
      # -- keep the old scope unless the caller set one
      [[ $scope_given -eq 0 ]] && scope="$(_bm_f "$existing" 6)"
      note="$(_bm_f "$existing" 7)"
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

   _bm_put "$name" "$(_bm_row "$name" "$target" "$count" "$(_bm_now)" "$tags" "$scope" "$note")" || return 1
   echo "✅ Bookmarked: $name"
   echo "   $(_bm_tilde "$target")"
   [[ -n "$tags" ]] && echo "   Labels: $tags"
   if _bm_is_remote "$target"; then
      echo "   A remote host. Works from any Mac"
   elif [[ "$scope" == "any" ]]; then
      echo "   Marked as the same folder on every Mac"
   else
      echo "   For $(_bm_label "$scope") only. From another Mac, bm takes you here by ssh"
   fi
   echo "   Jump:  bm $(_bm_shquote_if_needed "$name")"
}

# -- A name the way it can be typed back: as it is when it is a plain word,
# -- in single quotes when it holds a space or a character the shell reads.
# -- A hint that prints `bm my name` is not a line that can be pasted.
_bm_shquote_if_needed() {
   if [[ "$1" == *[^A-Za-z0-9_.,:@%+=/-]* ]]; then
      _bm_shquote "$1"
   else
      print -r -- "$1"
   fi
}

# ============================================================================
# Labels and scope
# ============================================================================

# -- One bookmark's labels. Every form that writes names what it does:
# --    bm label NAME             show them. Writes nothing
# --    bm label NAME +c -a       add c, drop a, the rest stay. A comma list
# --                              may follow one sign: +c,d
# --    bm label NAME set a,b     the list BECOMES a,b
# --    bm label NAME clear       drop them all
# -- Until 2026-12-24 a bare name wiped the list and a word with no sign
# -- replaced it. One was a letter away from `bm tab NAME`, the other a
# -- forgotten +. Both write nothing now.
# -- Usage: bm label <name> [+a -b | set a,b | clear]
_bm_label_edit() {
   local name="$1"
   if [[ -z "$name" ]]; then
      echo "Usage: bm label <name>            show its labels"
      echo "       bm label <name> +a -b      add a, drop b"
      echo "       bm label <name> set a,b    replace the list"
      echo "       bm label <name> clear      drop them all"
      return 1
   fi
   shift
   if ! _bm_exists "$name"; then
      # -- A label given where a bookmark belongs: say which is which
      if [[ "$name" != -* && -n "$(_bm_rows "$name" --all)" ]]; then
         echo "❌ '$name' is a label, not a bookmark. What has it: bm labels $name"
      else
         echo "❌ Bookmark '$name' not found"
      fi
      return 1
   fi

   if (( $# == 0 )); then
      local now
      now="$(_bm_f "$(_bm_get "$name" all)" 5)"
      echo "🏷  $name: ${now:-no labels}"
      echo "   Add, drop:  bm label $name +new -old"
      return 0
   fi

   # -- Read the whole line first. Nothing is written when any word is wrong.
   local mode="edit" word adds="" drops=""
   if [[ "$1" == "set" ]]; then
      mode="set"
      shift
      adds="$(_bm_labels_tidy "${(j:,:)@}")"
      [[ -n "$adds" ]] || { echo "❌ set needs the labels: bm label $name set a,b"; return 1; }
   elif [[ "$1" == "clear" && $# -eq 1 ]]; then
      mode="clear"
   else
      for word in "$@"; do
         case "$word" in
            +?*) adds+=",${word:1}" ;;
            -?*) drops+=",${word:1}" ;;
            +|-) echo "❌ A label has to follow the $word: bm label $name ${word}now"; return 1 ;;
            *)   echo "❌ Put + or - in front of each label. Nothing was changed"
                 echo "   Add it:           bm label $name +$word"
                 echo "   Replace the list: bm label $name set $word"
                 return 1 ;;
         esac
      done
      adds="$(_bm_labels_tidy "$adds")"
      drops="$(_bm_labels_tidy "$drops")"
      [[ -n "$adds$drops" ]] || { echo "❌ No label was given: bm label $name +now"; return 1; }
   fi
   _bm_validate labels "$adds$drops" || return 1
   _bm_labels_ok "$adds" || return 1
   _bm_locked _bm_label_write "$name" "$mode" "$adds" "$drops"
}

# -- The write of `bm label`, with the lock held. The row is read HERE, so
# -- what another shell wrote a moment ago is what gets built on.
# -- Usage: _bm_label_write <name> <edit|set|clear> <labels to add> <labels to drop>
_bm_label_write() {
   local name="$1" mode="$2" adds="$3" drops="$4"
   local line old tags
   line="$(_bm_get "$name" all)"
   [[ -n "$line" ]] || { echo "❌ Bookmark '$name' is gone: another shell removed it"; return 1; }
   old="$(_bm_f "$line" 5)"

   local -a list kept notes
   local piece have
   case "$mode" in
      set)   list=(${(s:,:)adds}) ;;
      clear) list=() ;;
      *)
         list=(${(s:,:)old})
         for piece in ${(s:,:)adds}; do
            if (( ${list[(Ie)$piece]} )); then
               notes+=("💡 $name already has the label '$piece'")
            else
               list+=("$piece")
            fi
         done
         for piece in ${(s:,:)drops}; do
            if (( ${list[(Ie)$piece]} )); then
               # -- Compared as plain text, one by one. A pattern here left
               # -- a label holding a star in place and said nothing.
               kept=()
               for have in "${list[@]}"; do
                  [[ "$have" == "$piece" ]] || kept+=("$have")
               done
               list=("${kept[@]}")
            else
               notes+=("💡 $name has no label '$piece'")
            fi
         done
         ;;
   esac
   tags="${(j:,:)list}"
   (( ${#notes} )) && print -rl -- "${notes[@]}"
   if [[ "$tags" == "$old" ]]; then
      echo "   $name labels: ${old:-none}. Nothing to change"
      return 0
   fi

   _bm_put "$name" "$(_bm_row_with "$line" 5 "$tags")" || return 1
   # -- set and clear replace a list, so they say what was there
   local was=""
   [[ "$mode" != "edit" && -n "$old" ]] && was="   (was: $old)"
   if [[ -n "$tags" ]]; then
      echo "✅ $name labels: $tags$was"
   else
      echo "✅ $name has no labels now$was"
   fi
}

# -- What each label points to: every label, the bookmarks that carry it,
# -- and for each one the tab it has and what runs there. Three forms:
# --    bm labels                 all of them, the ones with no label last
# --    bm labels <label>         one
# --    bm labels clear <label>   take that label off every bookmark, after a yes
# -- A bookmark with two labels is listed under both. One that is not a
# -- folder on this Mac is listed with where it is: it counts, so it shows.
# -- A bookmark's note is on a line of its own under the row.
# -- Outside iTerm2 the list is the same with no tab column.
_bm_label_list() {
   if [[ ! -s "$BOOKMARKS_FILE" ]]; then
      echo "📚 No bookmarks yet"
      return 0
   fi
   if [[ "$1" == "clear" ]]; then
      _bm_label_clear_all "$2"
      return $?
   fi
   # -- With no label after it the list is the SHORT one: each label, how
   # -- many, and the names. No tab, no note, and iTerm2 is not asked. Mark
   # -- chose it on 2026-12-26: with every tab and note the list was 105
   # -- lines on his Mac (37 rows for 21 labelled bookmarks, one with two
   # -- labels being listed twice). `--all` is that full list, and one
   # -- label after it is the full list for that label.
   local only="$1" short=0
   case "$1" in
      "")    short=1 ;;
      --all) only="" ;;
      -*)    echo "❌ Unknown option: $1. bm labels, bm labels <label>, or bm labels --all"; return 1 ;;
   esac

   # -- folder -> "tab N|what runs". The first tab in a folder is the one
   # -- `bm tab` goes to, so it is the one shown.
   local -A tab_of
   local have_tabs=0 no_answer=0 tab_rows state
   # -- iTerm2 is asked once, for the tabs and their states (see _bm_it2_rows)
   local _bm_it2_seen=""
   [[ "$TERM_PROGRAM" == "iTerm.app" ]] && (( ! short )) && _bm_it2_seen="$(_bm_it2_read)"
   if [[ "$TERM_PROGRAM" == "iTerm.app" ]] && (( ! short )); then
      if tab_rows="$(_bm_iterm_tabs)"; then
         have_tabs=1
         local -a fact
         for state in "${(@f)$(_bm_tab_facts "$tab_rows")}"; do
            [[ -n "$state" ]] || continue
            fact=("${(@s:|:)state}")
            state="${(j:|:)fact[8,-1]}"
            [[ -n "${tab_of[$state]}" ]] || tab_of+=("$state" "tab ${fact[2]}|${fact[6]}")
         done
      else
         # -- The labels are still right, so the list still comes. It says
         # -- why it has no tabs: silence here read as "no tab is open".
         no_answer=1
      fi
   fi

   # -- One pass over the rows, by name: where each one is, and which tags
   # -- list it.
   local -A where_of members note_of
   local -a untagged parts
   local line one_tag width=0
   while IFS= read -r line; do
      parts=("${(@s:|:)line}")
      [[ -n "${parts[1]}" ]] || continue
      (( ${#parts[1]} > width )) && width=${#parts[1]}
      [[ -n "${parts[7]}" ]] && note_of+=("${parts[1]}" "${parts[7]}")
      if _bm_is_remote "${parts[2]}"; then
         where_of+=("${parts[1]}" "on ${parts[2]%%:*}")
      elif ! _bm_visible "${parts[6]}"; then
         where_of+=("${parts[1]}" "on $(_bm_label "${parts[6]}")")
      elif (( have_tabs )); then
         where_of+=("${parts[1]}" "${tab_of[${parts[2]}]:--}")
      else
         where_of+=("${parts[1]}" "")
      fi
      if [[ -z "${parts[5]}" ]]; then
         untagged+=("${parts[1]}")
      else
         # -- (u) = a label written twice on one row lists the row once
         for one_tag in ${(us:,:)parts[5]}; do
            members[$one_tag]+="${parts[1]}"$'\n'
         done
      fi
   done < <(_bm_rows --all | command sort -t'|' -k1,1)

   if [[ -n "$only" && -z "${members[$only]}" ]]; then
      # -- A bookmark's name given where a label belongs: say which is which
      if _bm_exists "$only"; then
         echo "❌ '$only' is a bookmark, not a label. Its labels: bm label $only"
      else
         echo "❌ No bookmark has the label '$only'. See them all: bm labels"
      fi
      return 1
   fi

   if (( have_tabs )); then
      echo "🏷  Labels   (a dash = no tab open)"
   else
      echo "🏷  Labels"
      (( no_answer )) && echo "⚠ iTerm2 did not say which tabs are open, so no tab is shown"
   fi
   local -a names
   local name where
   for one_tag in ${(ko)members} "(no label)"; do
      if [[ "$one_tag" == "(no label)" ]]; then
         [[ -z "$only" ]] || continue
         names=("${untagged[@]}")
      else
         [[ -z "$only" || "$one_tag" == "$only" ]] || continue
         names=(${(f)members[$one_tag]})
      fi
      (( ${#names} )) || continue
      echo ""
      echo "$one_tag  (${#names})"
      if (( short )); then
         # -- the names, by name, on lines of 60 at most
         _bm_print_under 3 "${names[*]}"
         continue
      fi
      for name in "${names[@]}"; do
         where="${where_of[$name]}"
         if [[ "$where" == *'|'* ]]; then
            print -r -- "   ${(r:$width:)name}  ${(r:6:)${where%%|*}}  ${where#*|}"
         elif [[ -n "$where" ]]; then
            print -r -- "   ${(r:$width:)name}  $where"
         else
            print -r -- "   $name"
         fi
         # -- the note under its row, written as `bm ls` writes it
         [[ -n "${note_of[$name]}" ]] && print -r -- "      # ${note_of[$name]}"
      done
   done
   if (( short )); then
      echo ""
      echo "💡 One label, with tabs and notes:  bm labels <label>"
      echo "   All of them that way:            bm labels --all"
      echo "   Add, drop:                       bm label <name> +new -old"
   elif [[ -z "$only" ]]; then
      echo ""
      echo "💡 One label:     bm labels <label>"
      echo "   Add, drop:     bm label <name> +new -old"
      echo "   Off them all:  bm labels clear <label>"
   fi
}

# -- Take one label off every bookmark that has it. The bookmarks stay. It
# -- lists them and asks first: one line here changes many rows.
# -- All the rows change in ONE write of the file. Until 2026-12-24 it was a
# -- write per bookmark, and a stop half way left the label on some of them.
# -- awk compares the label as plain text, so one that holds a star (put in
# -- by hand) comes off like any other.
# -- Usage: bm labels clear <label>
_bm_label_clear_all() {
   local tag="$1"
   [[ -n "$tag" ]] || { echo "Usage: bm labels clear <label>"; return 1; }
   # -- A word that starts with a dash is an option, never a label. `--all`
   # -- here used to list every bookmark and report the label off them all.
   [[ "$tag" != -* ]] || { echo "❌ '$tag' is not a label. Usage: bm labels clear <label>"; return 1; }
   _bm_validate label "$tag" || return 1
   local -a names
   names=(${(f)"$(_bm_rows "$tag" --all | command cut -d'|' -f1)"})
   (( ${#names} )) || { echo "❌ No bookmark has the label '$tag'. See them all: bm labels"; return 1; }
   echo "🏷  '$tag' is on:"
   print -rl -- "   "${^names}
   _bm_confirm "Take the label '$tag' off these ${#names} bookmarks?" || { echo "❌ Cancelled"; return 1; }
   local -x BM_TAG="$tag"
   _bm_rewrite '
      BEGIN { OFS = "|" }
      {
         n = split($5, have, ",")
         kept = ""
         hit = 0
         for (i = 1; i <= n; i++) {
            if (have[i] == ENVIRON["BM_TAG"]) { hit = 1; continue }
            kept = kept (kept == "" ? "" : ",") have[i]
         }
         if (hit) $5 = kept
         print
      }' || return 1
   # -- Look, do not assume: is it off every one of them now?
   local left
   left="$(_bm_rows "$tag" --all | command grep -c '')"
   if (( left )); then
      echo "❌ '$tag' is still on $left bookmarks. See: bm labels $tag"
      return 1
   fi
   echo "✅ '$tag' is off ${#names} bookmarks. The bookmarks are still there"
}

_bm_scope() {
   local name="$1" scope="$2"
   [[ -z "$name" || -z "$scope" ]] && { echo "Usage: bm scope <name> here|any|<mac>"; return 1; }
   _bm_exists "$name" || { echo "❌ Bookmark '$name' not found"; return 1; }
   if [[ "$scope" == "here" ]]; then
      scope="$(_bm_host)"
      [[ -n "$scope" ]] || { echo "❌ here: cannot determine this machine's hostname"; return 1; }
   fi
   scope="$(echo "$scope" | command tr '[:upper:]' '[:lower:]')"
   _bm_validate scope "$scope" || return 1
   _bm_locked _bm_scope_write "$name" "$scope"
}

# -- The write of `bm scope`, with the lock held: the row is read here.
_bm_scope_write() {
   local name="$1" scope="$2" line
   line="$(_bm_get "$name" all)"
   [[ -n "$line" ]] || { echo "❌ Bookmark '$name' is gone: another shell removed it"; return 1; }
   _bm_put "$name" "$(_bm_row_with "$line" 6 "$scope")" || return 1
   if [[ "$scope" == "any" ]]; then
      echo "✅ $name is for every Mac now"
   else
      echo "✅ $name is for $(_bm_label "$scope") now"
   fi
}

# ============================================================================
# Note, here, tree
# ============================================================================

# -- One bookmark's note: a short line on what the folder is for. The list
# -- shows it under the folder, the menu under the list.
# --    bm note NAME              show it. Writes nothing
# --    bm note NAME a few words  set it
# --    bm note NAME clear        take it off
# -- It is the seventh field of the row. A bar, a tab or any other control
# -- character is refused: the first would move a field, the others would
# -- reach the terminal every time the list is shown.
# -- Usage: bm note <name> [the note | clear]
_bm_note() {
   [[ -n "$1" ]] || { echo "Usage: bm note <name> [the note | clear]"; return 1; }
   local name line
   name="$(_bm_trim_name "$1")"
   shift
   line="$(_bm_get "$name" all)"
   [[ -n "$line" ]] || { echo "❌ Bookmark '$name' not found"; return 1; }
   if (( $# == 0 )); then
      local have
      have="$(_bm_f "$line" 7)"
      if [[ -n "$have" ]]; then
         print -r -- "📋 $name: $have"
      else
         echo "📋 $name has no note. Set one: bm note $(_bm_shquote_if_needed "$name") <a few words>"
      fi
      return 0
   fi

   local note="$*"
   # -- spaces at either end are typing, not part of the note. They go
   # -- first: "clear " is the word clear, not a note that says "clear".
   note="${note#"${note%%[^ ]*}"}"
   note="${note%"${note##*[^ ]}"}"
   [[ "$note" == "clear" ]] && note=""
   _bm_validate note "$note" || return 1
   if [[ "$note" == *[[:cntrl:]]* ]]; then
      echo "❌ note cannot contain a control character"
      return 1
   fi
   if (( ${#note} > BM_NOTE_MAX )); then
      echo "❌ A note is one short line: $BM_NOTE_MAX characters at most. This one has ${#note}"
      return 1
   fi
   _bm_locked _bm_note_write "$name" "$note"
}

# -- The write of `bm note`, with the lock held: the row is read here.
_bm_note_write() {
   local name="$1" note="$2" line
   line="$(_bm_get "$name" all)"
   [[ -n "$line" ]] || { echo "❌ Bookmark '$name' is gone: another shell removed it"; return 1; }
   _bm_put "$name" "$(_bm_row_with "$line" 7 "$note")" || return 1
   if [[ -n "$note" ]]; then
      print -r -- "✅ $name: $note"
   else
      echo "✅ $name has no note now"
   fi
}

# -- Which bookmark is the folder this shell is in? Its name, labels, folder
# -- and note. When the folder is no bookmark it names the nearest one above
# -- it, and fails, so a script can ask too.
# -- Mark, 2026-12-08: "what is this session and folder we in for this?"
# -- Usage: bm here
_bm_here() {
   local line found=0 above="" above_target=""
   local -a parts
   while IFS= read -r line; do
      parts=("${(@s:|:)line}")
      _bm_is_remote "${parts[2]}" && continue
      if [[ "${parts[2]}" == "$PWD" ]]; then
         print -r -- "📂 ${parts[1]}${parts[5]:+   [${parts[5]}]}"
         print -r -- "   $(_bm_tilde "${parts[2]}")"
         [[ -n "${parts[7]}" ]] && print -r -- "   # ${parts[7]}"
         found=1
      elif [[ "$PWD" == "${parts[2]%/}"/* ]] && (( ${#parts[2]} > ${#above_target} )); then
         # -- the longest folder that holds this one is the nearest above
         above="${parts[1]}"
         above_target="${parts[2]}"
      fi
   done < <(_bm_rows)
   (( found )) && return 0

   echo "📂 This folder is no bookmark"
   print -r -- "   $(_bm_tilde "$PWD")"
   [[ -n "$above" ]] && print -r -- "   Inside: $above  ($(_bm_tilde "$above_target"))"
   echo "💡 Save it: bm <name> ."
   return 1
}

# -- A bookmark for every folder right under one folder, in one go.
# -- Mark, 2026-12-22: "make our bm tool bookmark all those new folder".
# -- Each bookmark takes its folder's own name, with any character a name
# -- cannot hold turned into _. It lists what it would add and asks first.
# -- Left alone, and said so: a folder that has a bookmark already, a name
# -- another bookmark has, a hidden folder. Files are not folders.
# -- One level only: the folders under those are for another run.
# -- Usage: bm tree [folder] [+label ...] [--dry]      no folder = this one
_bm_tree() {
   local folder="" dry=0 a
   local -a add_labels
   for a in "$@"; do
      case "$a" in
         --dry) dry=1 ;;
         -*)    echo "❌ Unknown option: $a"; return 1 ;;
         +?*)   add_labels+=("${a#+}") ;;
         *)     [[ -z "$folder" ]] || { echo "❌ One folder at a time. A label is written with a plus: +$a"; return 1; }
                folder="$a" ;;
      esac
   done
   local tags
   tags="$(_bm_labels_tidy "${(j:,:)add_labels}")"
   _bm_labels_ok "$tags" || return 1

   folder="${folder:-.}"
   folder="${folder/#\~/$HOME}"
   # -- absolute from here, the way a save does it (no cd, no CDPATH)
   [[ "$folder" == /* ]] || folder="$PWD/$folder"
   folder="${folder:a}"
   [[ -d "$folder" ]] || { echo "❌ Directory not found: $folder"; return 1; }

   # -- what is bookmarked already: folder -> name, and every name in use
   local -A name_of_folder name_used
   local line host
   local -a parts
   host="$(_bm_host)"
   for line in "${(@f)$(< "$BOOKMARKS_FILE")}"; do
      parts=("${(@s:|:)line}")
      [[ -n "${parts[1]}" ]] || continue
      name_used[${parts[1]}]=1
      # -- only a row for THIS Mac says the folder here has a bookmark
      [[ -z "${parts[6]}" || "${parts[6]}" == "any" || "${parts[6]}" == "$host" ]] || continue
      [[ -n "${name_of_folder[${parts[2]}]:-}" ]] || name_of_folder[${parts[2]}]="${parts[1]}"
   done

   local sub name width=0
   local -a new_names new_targets skipped
   # -- (N) no folder under it is not an error. (-/) folders, and links to
   # -- folders. (on) by name. Hidden ones are not matched by *.
   for sub in "$folder"/*(N-/on); do
      name="${sub:t}"
      name="${name//[^A-Za-z0-9_.-]/_}"
      [[ "$name" == [-.]* ]] && name="_$name"
      if [[ -n "${name_of_folder[$sub]:-}" ]]; then
         skipped+=("${sub:t}: has the bookmark ${name_of_folder[$sub]}")
      elif [[ -n "${name_used[$name]:-}" ]] || (( ${new_names[(Ie)$name]} )); then
         skipped+=("${sub:t}: the name $name is taken")
      elif (( ${_BM_RESERVED[(Ie)$name]} )); then
         skipped+=("${sub:t}: $name is a command word of bm")
      elif [[ "$sub" == *'|'* || "$sub" == *[[:cntrl:]]* ]]; then
         skipped+=("${sub:t}: its path holds a character a bookmark cannot")
      else
         new_names+=("$name")
         new_targets+=("$sub")
         (( ${#name} > width )) && width=${#name}
      fi
   done

   print -r -- "📋 Folders under $(_bm_tilde "$folder")${tags:+   (label: $tags)}"
   local i
   for (( i = 1; i <= ${#new_names}; i++ )); do
      print -r -- "   + ${(r:$width:)new_names[$i]}  ${new_targets[$i]:t}"
   done
   if (( ${#skipped} )); then
      echo "   Left alone:"
      for line in "${skipped[@]}"; do
         print -r -- "     $line"
      done
   fi
   if (( ! ${#new_names} )); then
      echo "✅ Nothing to add"
      return 0
   fi
   if (( dry )); then
      echo "💡 Would add ${#new_names} bookmarks. Nothing was written"
      return 0
   fi
   _bm_confirm "Add these ${#new_names} bookmarks?" || { echo "❌ Cancelled. Nothing was written"; return 1; }

   local scope="${host:-any}" now rows=""
   now="$(_bm_now)"
   for (( i = 1; i <= ${#new_names}; i++ )); do
      rows+="$(_bm_row "${new_names[$i]}" "${new_targets[$i]}" 0 "$now" "$tags" "$scope" "")"$'\n'
   done
   # -- All of them in ONE write, with the lock held. A name another shell
   # -- took since the question was asked is left out, not written twice.
   # -- So is a folder another shell bookmarked since, under any name: the
   # -- list above left out folders that had a bookmark, and this keeps it
   # -- true at the moment of the write.
   # -- As above, only a row for THIS Mac says the folder has a bookmark.
   local -x BM_ROWS="${rows%$'\n'}" BM_TREE_HOST="$host"
   _bm_rewrite '
      { print; seen[$1] = 1; if ($6 == "" || $6 == "any" || $6 == ENVIRON["BM_TREE_HOST"]) has[$2] = 1 }
      END {
         n = split(ENVIRON["BM_ROWS"], row, "\n")
         for (i = 1; i <= n; i++) { split(row[i], f, "|"); if (!(f[1] in seen) && !(f[2] in has)) print row[i] }
      }' || { echo "❌ Nothing was added"; return 1; }
   # -- Counted in the file, not assumed: a name taken meanwhile was left out
   local added=0
   for (( i = 1; i <= ${#new_names}; i++ )); do
      [[ "$(_bm_f "$(_bm_get "${new_names[$i]}" all)" 2)" == "${new_targets[$i]}" ]] && (( added++ ))
   done
   if (( added == ${#new_names} )); then
      echo "✅ Added $added bookmarks"
   else
      echo "⚠ Added $added of ${#new_names}: another shell bookmarked the rest meanwhile"
   fi
   if [[ -n "$tags" ]]; then
      echo "💡 See them: bm ls ${tags%%,*}     A tab for each: bm tabs ${tags%%,*}"
   else
      echo "💡 See them: bm ls"
   fi
}

# ============================================================================
# Tabs (iTerm2)
# ============================================================================

# -- One iTerm2 tab per bookmark that has <label>, each sitting in its folder
# -- and named after its bookmark. The tabs are added to the window you are
# -- in. A new window is never opened: one that appears somewhere else on the
# -- screen is easy to miss.
# -- A folder that already has a tab is skipped, so this can be run again
# -- and it only fills in what is missing. Two bookmarks on one folder get
# -- one tab.
# -- Usage: bm tabs <label> [--claude | --continue] [--dry]
# --        bm tabs ls | save | restore   (those words cannot be labels)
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
         # -- One label. Until 2026-12-26 a second one took the place of the
         # -- first without a word: `bm tabs work personal` opened personal.
         *)          [[ -z "$tag" ]] || { echo "❌ bm tabs takes one label, and got two: $tag $a"; echo "   Opened nothing"; return 1; }
                     tag="$a" ;;
      esac
   done
   [[ -n "$tag" ]] || { echo "Usage: bm tabs <label> [--claude | --continue] [--dry]"; return 1; }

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
      # -- name was given where a label belongs.
      if _bm_exists "$tag"; then
         echo "❌ '$tag' is a bookmark, not a label. For one bookmark: bm tab $tag"
      else
         echo "❌ No bookmark on this Mac has the label '$tag'. See them all: bm labels"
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

   # -- First work out what is to open, and say it. Nothing opens in this loop.
   local i skipped=0
   local -a todo planned
   for (( i = 1; i <= ${#names}; i++ )); do
      # -- (Ie) = position of an exact match, 0 when the folder is not open
      if (( ${open_folders[(Ie)${targets[$i]}]} )); then
         print -r -- "   ${names[$i]}: already open, skipped"
         (( skipped++ ))
      elif (( ${planned[(Ie)${targets[$i]}]} )); then
         # -- Two bookmarks on one folder used to get two tabs in it
         print -r -- "   ${names[$i]}: same folder as one above, skipped"
         (( skipped++ ))
      else
         # -- Two short lines, like bm ls: the name, then the folder
         print -r -- "   ${names[$i]}"
         print -r -- "      $(_bm_tilde "${targets[$i]}")"
         todo+=($i)
         planned+=("${targets[$i]}")
      fi
   done
   if (( dry )); then
      echo "📋 Would open ${#todo} tabs for the label '$tag', $skipped skipped"
      return 0
   fi

   # -- More than one tab: ask first. Until 2026-12-24 a slip of one letter
   # -- opened five tabs with no question.
   if (( ${#todo} > 1 )); then
      _bm_confirm "Open these ${#todo} tabs?" || { echo "❌ Opened nothing. To only look: bm labels $tag"; return 1; }
   fi
   for i in "${todo[@]}"; do
      _bm_open_tab "${names[$i]}" "${targets[$i]}" "$start" || { echo "❌ Stopped at '${names[$i]}'"; return 1; }
   done
   echo "✅ Opened ${#todo} tabs for the label '$tag', $skipped skipped"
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
# -- An answer with no tab in it counts as no answer. These commands are
# -- typed in an iTerm2 tab, so there is always at least that one. Taking
# -- "nothing" for "no tab is open" opened a second tab in a folder.
# -- Since 2026-12-26 the answer comes from it2 when it gives one (see
# -- _bm_it2_read), and from the AppleScript walk below when it does not.
_bm_iterm_tabs() {
   local found line
   local -a parts
   if found="$(_bm_it2_rows)"; then
      # -- the five fields every caller reads, out of the eight it2 gave
      for line in "${(@f)found}"; do
         parts=("${(@s:|:)line}")
         print -r -- "${(j:|:)parts[1,4]}|${(j:|:)parts[8,-1]}"
      done
      return 0
   fi
   found="$(_bm_iterm_tabs_ask)" || return 1
   [[ -n "$found" ]] || return 1
   print -r -- "$found"
}

# -- Can it2 be asked? It needs jq to read its answer.
_bm_it2_ok() {
   [[ -n "$BM_IT2" ]] || return 1
   (( $+commands[jq] )) || return 1
   [[ -x "$BM_IT2" ]] || (( $+commands[$BM_IT2] ))
}

# -- jq: it2's two answers (the tabs, the sessions) made into one line per
# -- session, in window and tab order:
# --    window|tab number|tty|job|state|session id|note|folder
# -- `formatted` is what it2 made of the --format text for that session:
# -- job, state, note and folder with a tab character between them.
# -- A control character or a bar in a field becomes a space, so nothing can
# -- move a field or reach the terminal. The folder is last, so a bar in it
# -- moves nothing and stays; a control character in it becomes a space too:
# -- a line break there would be read as a second row, a tab that is not
# -- there. (Such a folder cannot be a bookmark, so no match is lost.)
# -- The note is free text and can hold a tab character of its own. So the
# -- job and the state are the first two pieces, the folder is the LAST
# -- piece, and the note is all that lies between. Until 2026-12-26 the note
# -- was "the third piece", and a tab in it pushed the rest of the note into
# -- the folder: the tab was then not found and a second one was opened.
_BM_IT2_JQ='
   def plain: tostring | explode | map(if . < 32 or . == 124 or . == 127 then 32 else . end) | implode;
   def plainpath: tostring | explode | map(if . < 32 or . == 127 then 32 else . end) | implode;
   ($tabs | map({key: (.id | tostring), value: .}) | from_entries) as $tab_of
   | ($tabs | reduce .[] as $one ([]; if index($one.window_id) then . else . + [$one.window_id] end)) as $windows
   | map(. as $s
         | ($s.formatted // "" | split("\t")) as $f
         | ($f | length) as $n
         | ($tab_of[$s.tab_id | tostring]) as $tab
         | select($tab != null)
         | {window: ($windows | index($tab.window_id)), position: $tab.index,
            row: ([$tab.window_id, ($tab.index + 1), ($s.tty // ""), ($f[0] // ""), ($f[1] // ""), ($s.id // ""),
                   (if $n > 3 then $f[2:$n - 1] | join(" ") else "" end)]
                  | map(plain) | join("|")) + "|" + (if $n > 3 then $f[$n - 1] | plainpath else "" end)})
   | sort_by([.window, .position]) | .[].row'

# -- Ask iTerm2, through it2, for every tab: the lines described above.
# -- state is the tool's own word for what it is doing, which Claude Code
# -- and Copilot CLI report to iTerm2 themselves: working, waiting (blocked
# -- until he does something), done (finished, not looked at yet), idle,
# -- error, background. note is the one sentence Claude gives with it.
# -- Fails when it2 cannot be asked or gives no tab, and the caller then
# -- asks the AppleScript way.
# -- Two questions (tabs, sessions): a session knows its tab's id, and only
# -- the tab list knows where that tab sits in its window.
_bm_it2_read() {
   _bm_it2_ok || return 1
   local tabs sessions rows
   tabs="$(command "$BM_IT2" tab list --json 2> /dev/null < /dev/null)" || return 1
   [[ "$tabs" == \[* ]] || return 1
   # -- its own step, not the left side of a pipe: in a pipe only jq's exit
   # -- status counts, and an it2 that failed after it printed was believed
   sessions="$(command "$BM_IT2" session list --json --format '\(session.jobName)\t\(session.status)\t\(session.statusDetail)\t\(session.path)' 2> /dev/null < /dev/null)" || return 1
   rows="$(print -r -- "$sessions" | command jq -r --argjson tabs "$tabs" "$_BM_IT2_JQ" 2> /dev/null)" || return 1
   [[ -n "$rows" ]] || return 1
   print -r -- "$rows"
}

# -- What _bm_it2_read gave, asked ONCE for a whole command. A command that
# -- lists tabs starts with
# --    local _bm_it2_seen; _bm_it2_seen="$(_bm_it2_read)"
# -- and zsh lets every function it calls see that variable, also inside
# -- $( ). Then the tab rows and the states come from one answer, about
# -- 100 ms, not from two. Without that line this asks each time.
_bm_it2_rows() {
   if (( ${+_bm_it2_seen} )); then
      [[ -n "$_bm_it2_seen" ]] || return 1
      print -r -- "$_bm_it2_seen"
      return 0
   fi
   _bm_it2_read
}

# -- From the it2 answer, the part about states, one line a session:
# --    tty|state|iTerm2 session id|note
# -- The same shape as a Claude session line (tty first), so _bm_session_f
# -- reads both. Prints nothing when it2 gave nothing.
_bm_it2_states() {
   local found line
   local -a parts
   found="$(_bm_it2_rows)" || return 0
   for line in "${(@f)found}"; do
      parts=("${(@s:|:)line}")
      print -r -- "${parts[3]}|${parts[5]}|${parts[6]}|${parts[7]}"
   done
}

# -- The state word for one tab. iTerm2's, when the tab runs an AI tool and
# -- the tool reported one. Else Claude's own word for the session on that
# -- tty (busy, idle), which is all there is without it2.
# -- A state iTerm2 still holds for a tab that is back at its shell prompt
# -- is not used: the tool that set it is gone.
# -- Usage: _bm_state_of <it2 states> <Claude sessions> <tty> <job>
_bm_state_of() {
   local word=""
   _bm_ai_of_job "$4" > /dev/null && word="$(_bm_session_f "$1" "$3" 2)"
   [[ -n "$word" ]] || word="$(_bm_session_f "$2" "$3" 2)"
   print -r -- "$word"
}

# -- A note printed under its row: <spaces in front> <text>. At most 60
# -- characters of text a line, broken at a space. Claude's line for a
# -- session at work is what it is running at that moment, and one of those
# -- made `bm tabs ls` 86 characters wide (measured 2026-12-26).
_bm_print_under() {
   local pad="${(l:$1:: :)}" line="" word
   for word in ${=2}; do
      if [[ -n "$line" ]] && (( ${#line} + 1 + ${#word} > 60 )); then
         print -r -- "${pad}${line}"
         line="$word"
      else
         line+="${line:+ }${word}"
      fi
   done
   [[ -n "$line" ]] && print -r -- "${pad}${line}"
}

# -- How much a state needs him: 1 waiting (blocked until he acts), 2 error,
# -- 3 done (a result he has not looked at), 4 idle or any other word,
# -- 0 at work (iTerm2 says working or background, Claude says busy).
# -- `bm waiting` lists 1 to 4 in that order. `bm next` goes to 1 to 3.
_bm_state_rank() {
   case "$1" in
      working|background|busy) print 0 ;;
      waiting)                 print 1 ;;
      error)                   print 2 ;;
      done)                    print 3 ;;
      *)                       print 4 ;;
   esac
}

_bm_iterm_tabs_ask() {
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
# -- Two more rules, from the review of 2026-12-24:
# --   - When the typed title cannot be read, the tab is NOT renamed. The
# --     script starts from "not known" and only an answer of "no typed
# --     title" lets the rename through. (Read on 17 real tabs that day: 13
# --     typed, 4 empty, none failed.)
# --   - A second jump stops the first jump's script if it still runs. Each
# --     script takes about half a second, and the older one could finish
# --     last and leave the tab with the older name.
# --     Only a script started in the last 5 seconds is stopped: after
# --     that its number may belong to some other program.
# -- The script is started inside $( ( ... & ) ): the inner subshell starts
# -- it and prints its process number, so this shell has no job to print a
# -- line about, and does not wait (the script's output goes to /dev/null,
# -- so nothing holds the $( ) open).
_bm_tab_follow() {
   local name="$1" tty
   [[ "$TERM_PROGRAM" == "iTerm.app" && -n "$name" ]] || return 0
   tty="$(_bm_this_tty)"
   [[ "$tty" == /dev/* ]] || return 0
   if [[ "${_BM_FOLLOW_PID:-}" == <-> ]] && (( SECONDS - ${_BM_FOLLOW_AT:-0} < 5 )); then
      kill "$_BM_FOLLOW_PID" 2> /dev/null
   fi
   typeset -g _BM_FOLLOW_AT=$SECONDS _BM_FOLLOW_PID
   _BM_FOLLOW_PID="$(_bm_tab_follow_start "$tty" "$name" 2> /dev/null)"
   return 0
}

# -- Start the script that names the tab, and print its process number.
# -- Called only inside $( ) by _bm_tab_follow, see there.
# -- Usage: _bm_tab_follow_start <tty> <name>
_bm_tab_follow_start() {
   command osascript \
      -e 'on run argv' \
      -e '   tell application "iTerm2"' \
      -e '      repeat with w in windows' \
      -e '         repeat with t in tabs of w' \
      -e '            repeat with s in sessions of t' \
      -e '               tell s' \
      -e '                  if tty is (item 1 of argv) then' \
      -e '                     set typed to "not known"' \
      -e '                     try' \
      -e '                        set typed to (variable named "tab.titleOverride")' \
      -e '                        if typed is missing value then set typed to ""' \
      -e '                     end try' \
      -e '                     if typed is "" then set name to (item 2 of argv)' \
      -e '                     return' \
      -e '                  end if' \
      -e '               end tell' \
      -e '            end repeat' \
      -e '         end repeat' \
      -e '      end repeat' \
      -e '   end tell' \
      -e 'end run' \
      "$1" "$2" > /dev/null 2>&1 &
   print -r -- $!
}

# -- What to call a folder: its bookmark's name, or the folder itself
_bm_name_for_folder() {
   local name
   name="$(BM_T="$1" command awk -F'|' '$2 == ENVIRON["BM_T"] { print $1; exit }' "$BOOKMARKS_FILE" 2> /dev/null)"
   print -r -- "${name:-$(_bm_tilde "$1")}"
}

# -- Is this job name a shell sitting at its prompt? Only such a tab is
# -- typed into. One place for the test, so the menu, `bm tab --claude` and
# -- the question after a pick cannot disagree about it.
_bm_job_is_shell() {
   [[ "$1" == (zsh|-zsh|bash|-bash) ]]
}

# -- What is in each open tab, one line a tab, in tab order:
# --    window number|tab number|tty|tool|state|what runs|note|folder
# -- THE one place that works it out. `bm tabs ls`, `bm waiting`, `bm next`,
# -- `bm labels` and the pick list all read these lines, so they cannot say
# -- different things about the same tab. (Until 2026-12-27 three functions
# -- each walked the tabs with their own rule, and `bm waiting` said no AI
# -- session ran in a tab where `bm tabs ls` showed one.)
# --    window number  1, 2, ... in the order iTerm2 lists its windows
# --    tool           the AI tool in the tab, or nothing. A state with a job
# --                   that is no AI tool's name is Claude's own word for the
# --                   session on that tty, so the tool is then claude
# --    state          see _bm_state_of: working, waiting, done, idle, error
# --                   from iTerm2; busy, idle from Claude without it.
# --                   Nothing when none is known
# --    what runs      the words every listing shows, from _bm_runs_word:
# --       claude done | copilot idle  the tool and its state
# --       claude | copilot | ...      an AI tool runs, and no state is known
# --       no AI                       a shell prompt: something can be started
# --       runs <job>                  something else has the tab
# --    note           the one sentence the tool gave iTerm2 with its state.
# --                   It belongs to the state: no state, no note
# --    folder         last, so a bar in a folder's name cannot move a field
# -- Usage: _bm_tab_facts <tab rows from _bm_iterm_tabs>
_bm_tab_facts() {
   local sessions it2_states row tty job state tool detail last_window="" windows=0
   local -a parts
   sessions="$(_bm_claude_sessions)"
   it2_states="$(_bm_it2_states)"
   for row in "${(@f)1}"; do
      [[ -n "$row" ]] || continue
      parts=("${(@s:|:)row}")
      if [[ "${parts[1]}" != "$last_window" ]]; then
         last_window="${parts[1]}"
         (( windows++ ))
      fi
      tty="${parts[3]}"
      job="${parts[4]}"
      state="$(_bm_state_of "$it2_states" "$sessions" "$tty" "$job")"
      detail=""
      if tool="$(_bm_ai_of_job "$job")"; then
         [[ -n "$state" ]] && detail="$(_bm_session_f "$it2_states" "$tty" 4)"
      elif [[ -n "$state" ]]; then
         tool="claude"
      fi
      print -r -- "${windows}|${parts[2]}|${tty}|${tool}|${state}|$(_bm_runs_word "$job" "$state")|${detail}|${(j:|:)parts[5,-1]}"
   done
}

# -- The words for what runs in a tab, as listed above _bm_tab_facts.
# -- Usage: _bm_runs_word <job name> <the state from _bm_state_of, or nothing>
_bm_runs_word() {
   local job="$1" session_state="$2" ai_tool
   if [[ -n "$session_state" ]]; then
      ai_tool="$(_bm_ai_of_job "$job")" || ai_tool="claude"
      print -r -- "$ai_tool $session_state"
   elif ai_tool="$(_bm_ai_of_job "$job")"; then
      print -r -- "$ai_tool"
   elif _bm_job_is_shell "$job"; then
      print -r -- "no AI"
   else
      print -r -- "runs $job"
   fi
}

# -- A menu of the bookmarks that are folders on this Mac, each with the
# -- number of the tab that sits in it, or "-" when no tab does. Prints the
# -- name picked. <tab rows> is what _bm_iterm_tabs gave. Name order, the
# -- same order `bm tab <TAB>` lists them in. Two short columns and no
# -- preview pane: nothing to scan sideways for.
# -- Usage: _bm_tab_pick <tab rows> <start>
_bm_tab_pick() {
   local tab_rows="$1" start="$2"
   local state
   local -a open_folders open_numbers open_runs fact
   for state in "${(@f)$(_bm_tab_facts "$tab_rows")}"; do
      [[ -n "$state" ]] || continue
      fact=("${(@s:|:)state}")
      open_numbers+=("${fact[2]}")
      open_runs+=("${fact[6]}")
      open_folders+=("${(j:|:)fact[8,-1]}")
   done

   local line menu="" i width=0 any_note=0
   local -a parts
   while IFS= read -r line; do
      parts=("${(@s:|:)line}")
      [[ -d "${parts[2]}" ]] || continue
      (( ${#parts[1]} > width )) && width=${#parts[1]}
      # -- (ie) = position of the FIRST exact match, and one past the end
      # -- when no tab is in the folder. The first, because that is the tab
      # -- `bm tab` goes to and the one `bm labels` shows. With (Ie), the
      # -- last, two tabs in one folder made this list describe the other.
      i=${open_folders[(ie)${parts[2]}]}
      (( i > ${#open_folders} )) && i=0
      # -- the fourth piece is the bookmark's note, when it has one
      [[ -n "${parts[7]}" ]] && any_note=1
      if (( i )); then
         menu+="${parts[1]}"$'\t'"tab ${open_numbers[$i]}"$'\t'"${open_runs[$i]}"$'\t'"${parts[7]}"$'\n'
      else
         menu+="${parts[1]}"$'\t'"-"$'\t\t'"${parts[7]}"$'\n'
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
      print $1 "\t" text ($4 != "" ? "\t" $4 : "")
   }')"

   if ! command -v fzf &> /dev/null; then
      echo "Usage: bm tab <name> [--claude]     The names (install fzf to pick from a menu):" >&2
      print -r -- "$shown" | command awk -F'\t' '{ print "   " $2 }' >&2
      return 1
   fi
   local header="Enter = go to its tab, or open one"
   [[ -n "$start" ]] && header="Enter = go to its tab, or open one. Claude starts in it"
   # -- With a note on any bookmark: one line under the list shows the note
   # -- of the row in focus. With no notes the list looks as it always did.
   local -a note_line
   (( any_note )) && note_line=(--preview='printf "%s\n" {3}' --preview-window=down:1:wrap)
   local pick
   pick="$(print -r -- "$shown" | fzf --height=60% --reverse --delimiter='\t' --with-nth=2 \
      --prompt='tab> ' --header="$header" "${note_line[@]}")"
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
      --header="Nothing runs in $name ($where). Start what?"$'\n'"This list is yours: $(_bm_tilde "$BM_START_FILE")")"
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
         *)        [[ -z "$name" ]] || { echo "❌ One bookmark at a time: bm tab $name"; return 1; }
                   name="$a" ;;
      esac
   done
   [[ "$TERM_PROGRAM" == "iTerm.app" ]] || { echo "❌ bm tab only works from inside iTerm2"; return 1; }
   # -- iTerm2 is asked once, for the tabs and their states (see _bm_it2_rows)
   local _bm_it2_seen
   _bm_it2_seen="$(_bm_it2_read)"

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
      # -- belongs to `tabs`: one of its commands that act, or a label.
      if [[ "$name" == (save|restore) ]]; then
         echo "❌ '$name' is not a bookmark. Did you mean: bm tabs $name"
      elif [[ -n "$(_bm_rows "$name")" ]]; then
         echo "❌ '$name' is a label, not a bookmark. For all of them: bm tabs $name"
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
         echo "   Starting $run_label in it"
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
         echo "   Starting Claude in it"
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
      echo "✅ No tab was in $name, so a new one is open. Starting $run_label in it"
   elif [[ -n "$start" ]]; then
      echo "✅ No tab was in $name, so a new one is open. Starting Claude in it"
   else
      echo "✅ No tab was in $name, so a new one is open"
   fi
}

# -- Every open tab: its number, what runs in it with its state, and where
# -- it is. A folder that is a bookmark shows by its bookmark name. Under a
# -- Claude tab: the one sentence Claude reports on where that session
# -- stands, when iTerm2 has one.
# -- Usage: bm tabs ls
_bm_tabs_ls() {
   local _bm_it2_seen
   _bm_it2_seen="$(_bm_it2_read)"
   local tab_rows
   tab_rows="$(_bm_iterm_tabs)" || { echo "❌ iTerm2 did not say which tabs are open"; return 1; }

   printf "  %3s  %-15s  %s\n" "tab" "runs" "where"
   # -- other_ai counts the tabs of each AI tool that is not Claude. Claude
   # -- keeps its own count, of sessions with a state.
   local line ai_tool windows=0 total=0 with_claude=0
   local -a fact
   local -A other_ai
   for line in "${(@f)$(_bm_tab_facts "$tab_rows")}"; do
      [[ -n "$line" ]] || continue
      fact=("${(@s:|:)line}")
      # -- Tab numbers start again in each window, so say when one begins
      if (( fact[1] != windows )); then
         windows=${fact[1]}
         (( windows > 1 )) && echo "  window $windows"
      fi
      if [[ -n "${fact[4]}" && "${fact[4]}" != "claude" ]]; then
         (( other_ai[${fact[4]}]++ ))
      elif [[ -n "${fact[5]}" ]]; then
         (( with_claude++ ))
      fi
      printf "  %3s  %-15s  %s\n" "${fact[2]}" "${fact[6]}" "$(_bm_name_for_folder "${(j:|:)fact[8,-1]}")"
      [[ -n "${fact[7]}" ]] && _bm_print_under 7 "${fact[7]}"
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
   (( $# == 0 )) || { echo "❌ bm tabs save takes no other word: '$1'"; return 1; }
   local paired
   paired="$(_bm_tabs_paired)" || { echo "❌ iTerm2 did not say which tabs are open. Saved nothing"; return 1; }
   # -- Never replace a good save with an empty one
   [[ -n "$paired" ]] || { echo "❌ No tabs found. Saved nothing"; return 1; }

   # -- How many sessions the save before this one holds, to say so when
   # -- this one holds fewer.
   local before=0
   [[ -s "$BOOKMARK_TABS" ]] && before="$(command grep -c '^[^|]' "$BOOKMARK_TABS")"

   local tmp row session_id total=0 with_session=0
   tmp="$(command mktemp "${BOOKMARK_TABS}.XXXXXX")" || { echo "❌ bm: could not make a temporary file. Saved nothing"; return 1; }
   for row in "${(@f)paired}"; do
      session_id="$(_bm_tab_f "$row" 3)"
      [[ -n "$session_id" ]] || session_id="$(_bm_tab_f "$row" 4)"
      print -r -- "${session_id}|$(_bm_tab_f "$row" 5)"
      (( total++ ))
      [[ -n "$session_id" ]] && (( with_session++ ))
   done > "$tmp"
   # -- The save before this one is kept, one deep. iTerm2 can answer with
   # -- fewer tabs than are open, or with a tab's folder missing, and the
   # -- sessions of those tabs then fall out of the new save. That cannot be
   # -- told from a tab that was closed, so the old save is kept to go back to.
   if [[ -s "$BOOKMARK_TABS" ]]; then
      command cp "$BOOKMARK_TABS" "${BOOKMARK_TABS}.prev" || { command rm -f "$tmp"; echo "❌ Could not keep the save before this one. Saved nothing"; return 1; }
   fi
   command mv "$tmp" "$BOOKMARK_TABS" || { command rm -f "$tmp"; echo "❌ Could not write $BOOKMARK_TABS"; return 1; }
   echo "✅ Saved $total tabs, $with_session with a Claude session to bring back"
   if (( with_session < before )); then
      local gone=$(( before - with_session )) plural="s"
      (( gone == 1 )) && plural=""
      echo "⚠ $gone saved session$plural dropped: no tab is in that folder now"
      echo "   The save before this one: $(_bm_tilde "${BOOKMARK_TABS}.prev")"
   fi
}

# -- Start each remembered Claude session again, in its own tab. The command
# -- is typed into the tab, so only a tab that sits at a shell prompt is
# -- touched. A tab that runs anything else (claude, tmux, an editor) is left
# -- alone. It shows what it will do and asks before it types.
# -- Usage: bm tabs restore [--dry]
_bm_tabs_restore() {
   local dry=0 a
   for a in "$@"; do
      case "$a" in
         --dry) dry=1 ;;
         # -- A slip like --dr used to be skipped, and the real run went on
         *)     echo "❌ Unknown option: $a. The only one is --dry"; return 1 ;;
      esac
   done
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
   echo "✅ Starting Claude in ${#todo} tabs"
}

# -- Out of the tab facts: every tab where an AI tool runs and its state is
# -- known, one line each, in tab order:
# --    rank|tab number|window number|tty|tool|state|note|folder
# -- rank is _bm_state_rank's. The folder is last: it may hold a bar.
# -- `bm waiting` and `bm next` both read this, so they cannot disagree
# -- about which session needs him.
# -- Usage: _bm_ai_tabs <lines from _bm_tab_facts>
_bm_ai_tabs() {
   local line
   local -a fact
   for line in "${(@f)1}"; do
      fact=("${(@s:|:)line}")
      [[ -n "${fact[5]}" ]] || continue
      print -r -- "$(_bm_state_rank "${fact[5]}")|${fact[2]}|${fact[1]}|${fact[3]}|${fact[4]}|${fact[5]}|${fact[7]}|${(j:|:)fact[8,-1]}"
   done
}

# -- Only the AI sessions that are not at work, with the tab each is in.
# -- With 17 tabs open, "which Claude is waiting for me" meant reading every
# -- row of `bm tabs ls`.
# -- What needs him most comes first: waiting (blocked until he acts), then
# -- error, then done (a result he has not looked at), then idle. Under a
# -- row: the one sentence Claude reports on where that session stands.
# -- Since 2026-12-26 the states come from iTerm2, so Copilot is here too.
# -- Without it2 only Claude's own word is known: busy or idle.
# -- A session with no tab (one in the background) is not listed: there is
# -- no tab to go to.
# -- Usage: bm waiting
_bm_waiting() {
   [[ "$TERM_PROGRAM" == "iTerm.app" ]] || { echo "❌ bm waiting only works from inside iTerm2"; return 1; }
   local _bm_it2_seen
   _bm_it2_seen="$(_bm_it2_read)"
   local tab_rows
   tab_rows="$(_bm_iterm_tabs)" || { echo "❌ iTerm2 did not say which tabs are open"; return 1; }

   local line rank where facts total=0 windows=1
   local -a ai parts waiting
   facts="$(_bm_tab_facts "$tab_rows")"
   ai=("${(@f)$(_bm_ai_tabs "$facts")}")
   for line in "${ai[@]}"; do
      [[ -n "$line" ]] || continue
      parts=("${(@s:|:)line}")
      (( total++ ))
      (( parts[3] > windows )) && windows=${parts[3]}
   done
   for rank in 1 2 3 4; do
      for line in "${ai[@]}"; do
         parts=("${(@s:|:)line}")
         [[ "${parts[1]}" == "$rank" ]] || continue
         where="$(_bm_name_for_folder "${(j:|:)parts[8,-1]}")"
         [[ "${parts[5]}" == "claude" ]] || where+="  (${parts[5]})"
         # -- Tab numbers start again in each window, so say which window
         (( windows > 1 )) && where+="  (window ${parts[3]})"
         waiting+=("$(printf "   tab %-3s %-8s %s" "${parts[2]}" "${parts[6]}" "$where")")
         [[ -n "${parts[7]}" ]] && waiting+=("${(@f)$(_bm_print_under 11 "${parts[7]}")}")
      done
   done

   # -- A tab where an AI tool runs and no state is known (Copilot without
   # -- it2, a tool that reports none). It is not "no session": until
   # -- 2026-12-26 such a tab was left out, and with nothing else running
   # -- the answer was "No AI session runs in a tab".
   local unknown=0
   for line in "${(@f)facts}"; do
      parts=("${(@s:|:)line}")
      [[ -n "${parts[4]}" && -z "${parts[5]}" ]] && (( unknown++ ))
   done

   if (( ! total )); then
      if (( unknown )); then
         echo "📋 AI sessions in tabs: $unknown, state not known"
         echo "   See them: bm tabs ls"
      else
         echo "📋 No AI session runs in a tab"
      fi
      return 0
   fi
   if (( ! ${#waiting} )); then
      echo "✅ Nothing waits on you. AI sessions in tabs: $total, all at work"
      (( unknown )) && echo "   + $unknown more, state not known: bm tabs ls"
      return 0
   fi
   local count=0
   for line in "${ai[@]}"; do
      [[ -n "$line" && "${line%%|*}" != 0 ]] && (( count++ ))
   done
   echo "📋 Waiting on you: $count of $total AI sessions"
   print -rl -- "${waiting[@]}"
   (( unknown )) && echo "   + $unknown more, state not known: bm tabs ls"
   echo "💡 Go to the first: bm next"
   echo "   One by name:     bm tab <name>"
}

# -- Go to the tab of the AI session that needs him: one that waits (it is
# -- blocked until he acts), then one with an error, then the done ones (a
# -- result he has not looked at). Typed again, it goes to the one after,
# -- and round again: the tab gone to last is kept in BM_NEXT_FILE.
# -- An idle session is not gone to: iTerm2 says nothing needs him there.
# -- Without it2 Claude's own word is all there is, and idle then counts.
# -- Usage: bm next
_bm_next() {
   [[ "$TERM_PROGRAM" == "iTerm.app" ]] || { echo "❌ bm next only works from inside iTerm2"; return 1; }
   local _bm_it2_seen
   _bm_it2_seen="$(_bm_it2_read)"
   local tab_rows
   tab_rows="$(_bm_iterm_tabs)" || { echo "❌ iTerm2 did not say which tabs are open"; return 1; }

   local line rank at_work=0 idle=0
   local -a ai parts order ranks
   ai=("${(@f)$(_bm_ai_tabs "$(_bm_tab_facts "$tab_rows")")}")
   ranks=(1 2 3)
   [[ -n "$_bm_it2_seen" ]] || ranks+=(4)
   for rank in "${ranks[@]}"; do
      for line in "${ai[@]}"; do
         [[ -n "$line" && "${line%%|*}" == "$rank" ]] && order+=("$line")
      done
   done
   if (( ! ${#order} )); then
      for line in "${ai[@]}"; do
         case "${line%%|*}" in
            0) (( at_work++ )) ;;
            4) (( idle++ )) ;;
         esac
      done
      echo "✅ No AI session is done or waiting. At work: $at_work, idle: $idle"
      return 0
   fi

   # -- on from the one gone to last time, when it is still in the list
   local last="" pick=1 i
   # -- -f: a folder of that name is "not empty" too, and cannot be read
   [[ -f "$BM_NEXT_FILE" && -s "$BM_NEXT_FILE" ]] && last="$(< "$BM_NEXT_FILE")"
   for (( i = 1; i <= ${#order}; i++ )); do
      parts=("${(@s:|:)order[$i]}")
      if [[ "${parts[4]}" == "$last" ]]; then
         pick=$(( i % ${#order} + 1 ))
         break
      fi
   done
   parts=("${(@s:|:)order[$pick]}")
   _bm_select_tab "${parts[4]}" || { echo "❌ Could not switch to tab ${parts[2]}"; return 1; }
   # -- The tab is switched by now. When the place cannot be written down,
   # -- say so: the next `bm next` then starts from the first one again.
   { print -r -- "${parts[4]}" > "$BM_NEXT_FILE" } 2> /dev/null \
      || print -r -- "⚠ Could not write $(_bm_tilde "$BM_NEXT_FILE")"$'\n'"   The next bm next starts from the top"
   print -r -- "✅ $(_bm_name_for_folder "${(j:|:)parts[8,-1]}") is tab ${parts[2]}   (${parts[5]} ${parts[6]})"
   [[ -n "${parts[7]}" ]] && _bm_print_under 3 "${parts[7]}"
   (( ${#order} > 1 )) && echo "   $(( ${#order} - 1 )) more: bm next"
   return 0
}

# -- The last lines on the screen of a bookmark's tab, printed here. The
# -- tab is not gone to. iTerm2 gives the screen through it2, so this needs
# -- it2: AppleScript has no such answer that was measured here.
# -- What is on another tab's screen is not ours: control characters are
# -- taken out before a line is printed, so no escape sequence from there
# -- runs in this terminal.
# -- Usage: bm peek <name> [lines]        15 lines when no number is given
_bm_peek() {
   local name="$1" count="${2:-15}"
   [[ -n "$name" && $# -le 2 ]] || { echo "Usage: bm peek <name> [lines]"; return 1; }
   [[ "$count" == <1-> ]] || { echo "❌ The number of lines has to be a number: '$count'"; return 1; }
   [[ "$TERM_PROGRAM" == "iTerm.app" ]] || { echo "❌ bm peek only works from inside iTerm2"; return 1; }
   _bm_it2_ok || { echo "❌ bm peek needs iTerm2's it2 command and jq. it2 here: ${BM_IT2:-turned off (BM_IT2 is empty)}"; return 1; }
   name="$(_bm_trim_name "$name")"
   local line target
   line="$(_bm_get "$name")"
   [[ -n "$line" ]] || { echo "❌ Bookmark '$name' not found on this Mac"; return 1; }
   target="$(_bm_f "$line" 2)"

   local rows row session_id="" tab_number="" runs=""
   local -a parts
   rows="$(_bm_it2_read)" || { echo "❌ iTerm2 did not say which tabs are open"; return 1; }
   for row in "${(@f)rows}"; do
      parts=("${(@s:|:)row}")
      [[ "${(j:|:)parts[8,-1]}" == "$target" ]] || continue
      # -- the first tab in the folder: the one `bm tab` goes to
      session_id="${parts[6]}"
      tab_number="${parts[2]}"
      if _bm_ai_of_job "${parts[4]}" > /dev/null; then
         runs="$(_bm_runs_word "${parts[4]}" "${parts[5]}")"
      else
         runs="$(_bm_runs_word "${parts[4]}" "")"
      fi
      break
   done
   [[ -n "$session_id" ]] || { echo "❌ No tab is in $name. Open one: bm tab $(_bm_shquote_if_needed "$name")"; return 1; }

   local text
   text="$(command "$BM_IT2" session read --session "$session_id" 2> /dev/null < /dev/null)" || { echo "❌ iTerm2 did not give the screen of tab $tab_number"; return 1; }
   local -a lines
   local i
   lines=("${(@f)text}")
   for (( i = 1; i <= ${#lines}; i++ )); do
      lines[$i]="${lines[$i]//[[:cntrl:]]/}"
      # -- spaces at the end of a line are the screen's width, not text
      lines[$i]="${lines[$i]%"${lines[$i]##*[^ ]}"}"
   done
   while (( ${#lines} )) && [[ -z "${lines[-1]}" ]]; do
      lines[-1]=()
   done
   if (( ! ${#lines} )); then
      echo "📋 $name, tab $tab_number, $runs: nothing is on its screen"
      return 0
   fi
   (( count > ${#lines} )) && count=${#lines}
   print -r -- "📋 $name, tab $tab_number, $runs: its last $count lines"
   print -rl -- "${(@)lines[-count,-1]}"
}

# ============================================================================
# Jump
# ============================================================================

_bm_jump() {
   local name
   name="$(_bm_trim_name "$1")"
   local line sub=""
   line="$(_bm_get "$name" all)"

   # -- NAME/sub: a folder under a bookmark (2026-12-26). A bookmark whose
   # -- own name holds the slash was found on the line above, and wins.
   if [[ -z "$line" && "$name" == ?*/* ]]; then
      line="$(_bm_get "${name%%/*}" all)"
      if [[ -n "$line" ]]; then
         sub="${name#*/}"
         # -- a slash at the end is typing: tab completion leaves one
         while [[ "$sub" == */ ]]; do sub="${sub%/}"; done
      fi
   fi

   if [[ -z "$line" ]]; then
      # -- Fuzzy: case-insensitive substring on the NAME field only, every
      # -- entry (all of them are reachable: here by cd, elsewhere by ssh)
      local matches match_count
      matches="$(_bm_rows --all | BM_Q="$name" command awk -F'|' 'index(tolower($1), tolower(ENVIRON["BM_Q"])) > 0')"
      match_count="$(printf '%s' "$matches" | command grep -c '' 2>/dev/null)"
      if [[ "$match_count" -eq 1 ]]; then
         line="$matches"
         echo "🔍 No '$name'. The one name that holds it: '$(_bm_f "$line" 1)'"
      elif [[ "$match_count" -gt 1 ]]; then
         echo "🔍 More than one name holds '$name':"
         # -- rest takes the note, so it is not glued onto the Mac's name
         local n t c ts tg sc rest
         printf '%s\n' "$matches" | while IFS='|' read -r n t c ts tg sc rest; do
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

   # -- The use count is added by _bm_touch, further down, once it is known
   # -- that there is somewhere to go. Until 2026-12-24 it was added here, so
   # -- a jump to a folder that was gone still counted as a use.
   local matched_name target scope
   matched_name="$(_bm_f "$line" 1)"
   target="$(_bm_f "$line" 2)"
   scope="$(_bm_f "$line" 6)"
   if [[ -n "$sub" ]]; then
      # -- "host:" is that host's home folder, so the folder goes right after
      if [[ "$target" == *: ]]; then
         target+="$sub"
      else
         target="${target%/}/$sub"
      fi
   fi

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
      # -- The file can be edited by hand, so the host is checked here too
      _bm_valid_host "$host" || { echo "❌ Refusing to ssh to '$host' (not a plain host alias). Fix with: bm edit"; return 1; }
      _bm_touch "$matched_name"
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
      if [[ -n "$sub" ]]; then
         echo "❌ No folder '$sub' under $matched_name: $target"
         return 1
      fi
      echo "❌ That folder is gone: $target"
      echo "💡 Remove the bookmark: bmrm $(_bm_shquote_if_needed "$matched_name")"
      return 1
   fi
   _bm_touch "$matched_name"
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

   # -- One narrow column: the mark, the name, and where it is when that is
   # -- not here. Every entry is listed (here first, then the other Mac, then
   # -- remote hosts) because every entry can be jumped to.
   # -- Rows are name<TAB>what is shown<TAB>the folder. The folder of the row
   # -- under the cursor is shown in two lines BELOW the list.
   # -- Until 2026-12-24 a preview pane took the right 55% of the window,
   # -- with the files and the git state of the folder. With a narrow field
   # -- of view a pane at the side is not seen, and it made the rows wide.
   # -- A bookmark with a note has it as a fourth piece, shown under the
   # -- folder. A row with no note is the three pieces it always was.
   local rows="" grp mark name target count ts tags scope note shown tab=$'\t'
   while IFS='|' read -r grp mark name target count ts tags scope note; do
      shown="$mark $name"
      # -- the labels stay in the row, so typing one narrows the list to it
      [[ -n "$tags" ]] && shown+="  [$tags]"
      case "$grp" in
         other)  shown+="  @$(_bm_label "$scope")" ;;
         remote) shown+="  @${target%%:*}" ;;
      esac
      rows+="${name}${tab}${shown}${tab}$(_bm_tilde "$target")${note:+$tab$note}"$'\n'
   done < <(_bm_rows_grouped)

   local selection
   selection="$(printf '%s' "$rows" | fzf --height=70% --reverse --delimiter='\t' --with-nth=2 \
      --prompt='bm> ' --header='✓ here   ⇄ by ssh   ✗ missing here' \
      --preview='printf "%s\n" {3} {4}' --preview-window=down:3:wrap)"
   [[ -z "$selection" ]] && return 1
   _bm_jump "${selection%%$'\t'*}"
}

# ============================================================================
# List
# ============================================================================

# -- The list is THIS Mac's (Mark, 2026-12-26): its folders, then the remote
# -- hosts. A row this file holds for another Mac is counted in one line at
# -- the end and listed with --all. `bm <name>` still takes you to one.
# -- Usage: bm ls [label] [--all]
# --        bm ls @<mac> [label]     that Mac's own list, read live
# -- One bookmark in a list. Two short lines, not one long one: the name and
# -- what is known about it, then where it points, with ~ for the home
# -- folder. On one line the list was 111 characters wide. A third line for
# -- its note. `bm ls` and `bm ls @mac` both print through here, so the two
# -- lists look the same.
# -- <word> is the one thing the caller knows: "(all Macs)", "@mbp", or "".
# -- Usage: _bm_print_row <mark> <name> <target> <count> <labels> <word> <note>
_bm_print_row() {
   local extra=""
   [[ -n "$5" ]] && extra+="  [$5]"
   [[ -n "$6" ]] && extra+="  $6"
   [[ "$4" == <-> && "$4" -gt 0 ]] && extra+="  (used $4)"
   if [[ -n "$extra" ]]; then
      printf "  %s %-18s%s\n" "$1" "$2" "$extra"
   else
      printf "  %s %s\n" "$1" "$2"
   fi
   print -r -- "      $(_bm_tilde "$3")"
   [[ -n "$7" ]] && print -r -- "      # $7"
}

bml() {
   local tag="" show_all=0 other_mac="" a
   for a in "$@"; do
      case "$a" in
         --all) show_all=1 ;;
         @?*)   other_mac="${a#@}" ;;
         *)     tag="$a" ;;
      esac
   done
   if [[ -n "$other_mac" ]]; then
      _bm_ls_other "$other_mac" "$tag"
      return $?
   fi
   local me
   me="$(_bm_label "$(_bm_host)")"
   local title="📚 Your Bookmarks  (you are on: $me)"
   [[ -n "$tag" ]] && title+="  (label: $tag)"
   echo "$title"
   echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

   if [[ ! -s "$BOOKMARKS_FILE" ]]; then
      echo ""
      echo "  (no bookmarks yet)"
      echo "💡 Create one: bm name /path   or   bm .   or   bm name host:/path"
   else
      # -- The rows arrive group by group, so a group's heading is printed
      # -- when the group changes. A group with no rows gets no heading.
      local grp mark name target count ts tags scope note extra last_grp="" mac
      # -- hidden: a Mac's short name -> how many rows for it are not listed
      local -A hidden
      while IFS='|' read -r grp mark name target count ts tags scope note; do
         if [[ "$grp" == "other" ]] && (( ! show_all )); then
            mac="$(_bm_label "$scope")"
            hidden[$mac]=$(( ${hidden[$mac]:-0} + 1 ))
            continue
         fi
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
         case "$grp" in
            here)   [[ "$scope" == "any" ]] && extra="(all Macs)" ;;
            other)  extra="@$(_bm_label "$scope")" ;;
         esac
         _bm_print_row "$mark" "$name" "$target" "$count" "$tags" "$extra" "$note"
      done < <(_bm_rows_grouped "$tag")
      if (( ${#hidden} )); then
         echo ""
         for mac in ${(ko)hidden}; do
            echo "  + ${hidden[$mac]} more for $mac, not listed: bm ls --all"
         done
      fi
      echo ""
      echo "💡 Jump:    bm <name>"
      echo "   Its tab: bm tab"
      echo "   Labels:  bm labels"
      echo "   Save:    bm <name> ."
      echo "   Remove:  bmrm <name>"
      # -- one line per other Mac bm knows: its own list, read from it live
      local this_host
      this_host="$(_bm_host)"
      for mac in ${(ko)BM_HOST_LABELS}; do
         [[ "$mac" == "$this_host" ]] || echo "   On ${BM_HOST_LABELS[$mac]}:  bm ls @${BM_HOST_LABELS[$mac]}"
      done
   fi

   if command -v zoxide &> /dev/null && [[ -z "$tag" ]]; then
      echo ""
      echo "🕐 Recent Directories (from zoxide)"
      echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
      local dir
      zoxide query -l 2>/dev/null | command head -10 | while read -r dir; do
         [[ -d "$dir" ]] && print -r -- "  $(_bm_tilde "$dir")"
      done
      echo ""
      echo "💡 Jump:     z <part of the path>"
      echo "   Keep it:  bm <name> <path>"
   fi
}

# -- Another Mac's own bookmarks, read from that Mac at this moment. Its
# -- bookmark file is printed over ssh and shown. Nothing is kept on this
# -- Mac and nothing is written on that one: bm points at places, it does
# -- not copy or sync them (Mark, 2026-12-26).
# -- Shown: the rows that Mac lists as its own, which is its folders, the
# -- ones for every Mac, and its remote hosts.
# -- <mac> is its short name (mbp), its ssh alias (macbook) or its full name.
# -- What ssh prints comes from another machine, so control characters are
# -- taken out before a line is shown.
# -- Usage: bm ls @<mac> [label]
_bm_ls_other() {
   local want="$1" tag="$2" key="" one
   for one in ${(ko)BM_HOST_LABELS}; do
      if [[ "$want" == "$one" || "$want" == "${BM_HOST_LABELS[$one]}" || "$want" == "${BM_HOST_SSH[$one]:-}" ]]; then
         key="$one"
         break
      fi
   done
   if [[ -z "$key" ]]; then
      local -a known
      known=(${(ov)BM_HOST_LABELS})
      echo "❌ bm knows no Mac called '$want'. It knows: ${(j:, :)known}"
      return 1
   fi
   if [[ "$key" == "$(_bm_host)" ]]; then
      bml ${tag:+"$tag"}
      return $?
   fi

   local mac via raw
   mac="$(_bm_label "$key")"
   via="$(_bm_ssh_alias "$key")"
   if [[ -z "$via" ]] || ! _bm_valid_host "$via"; then
      echo "❌ No ssh alias for $mac. Add one: BM_HOST_SSH[$key]=<ssh Host alias>  (in ~/.zshrc_local)"
      return 1
   fi
   # -- BatchMode: no password question that would sit there unseen.
   # -- 5 seconds: a Mac that sleeps does not answer, and that is said.
   # -- Plain `ssh`, as in a jump: his own ssh wrapper applies.
   raw="$(ssh -o BatchMode=yes -o ConnectTimeout=5 -- "$via" 'cat ~/.zsh/bookmarks.txt' 2> /dev/null)" || {
      echo "❌ $mac did not answer (ssh $via, 5 seconds). Nothing to show"
      return 1
   }

   local title="📚 Bookmarks on $mac"
   [[ -n "$tag" ]] && title+="  (label: $tag)"
   echo "$title"
   echo "   read just now over ssh, nothing kept"
   echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

   # -- Two passes, so its folders come first and its remote hosts after,
   # -- the most used first inside each
   local line extra pass shown=0 headed
   local -a parts rows labels
   rows=("${(@f)$(print -r -- "$raw" | command sort -t'|' -k3,3nr)}")
   for pass in folder remote; do
      headed=0
      for line in "${rows[@]}"; do
         line="${line//[[:cntrl:]]/}"
         parts=("${(@s:|:)line}")
         [[ -n "${parts[1]}" && -n "${parts[2]}" ]] || continue
         [[ -z "${parts[6]}" || "${parts[6]}" == "any" || "${parts[6]}" == "$key" ]] || continue
         if _bm_is_remote "${parts[2]}"; then
            [[ "$pass" == "remote" ]] || continue
         else
            [[ "$pass" == "folder" ]] || continue
         fi
         # -- An array, so the label is compared whole. On a plain string
         # -- (Ie) looks for the text anywhere in it: "la" would find "lab".
         labels=(${(s:,:)parts[5]})
         [[ -z "$tag" ]] || (( ${labels[(Ie)$tag]} )) || continue
         if (( ! headed )); then
            echo ""
            if [[ "$pass" == "folder" ]]; then
               echo "  ON $mac"
            else
               echo "  REMOTE HOSTS, as $mac lists them"
            fi
            headed=1
         fi
         extra=""
         [[ "$pass" == "folder" && "${parts[6]}" == "any" ]] && extra="(all Macs)"
         _bm_print_row "⇄" "${parts[1]}" "${parts[2]}" "${parts[3]}" "${parts[5]}" "$extra" "${parts[7]}"
         (( shown++ ))
      done
   done
   echo ""
   if (( ! shown )); then
      echo "  (none)"
      return 0
   fi
   echo "💡 Go there:      ssh $via"
   echo "   Keep one here: bm <name> $via:<folder>"
}

# ============================================================================
# Remove / Rename / Edit
# ============================================================================

bmrm() {
   [[ -z "$1" ]] && { echo "Usage: bmrm <name>"; return 1; }
   local line
   line="$(_bm_get "$1" all)"
   [[ -z "$line" ]] && { echo "❌ Bookmark '$1' not found"; return 1; }
   echo "🗑️  The bookmark '$1' points at:"
   echo "   $(_bm_tilde "$(_bm_f "$line" 2)")"
   _bm_confirm "Remove the bookmark '$1'? The folder stays" || { echo "❌ Cancelled"; return 1; }
   _bm_delete_line "$1" || return 1
   echo "✅ Removed: $1"
}

bmrename() {
   [[ -z "$1" || -z "$2" ]] && { echo "Usage: bmrename <old-name> <new-name>"; return 1; }
   _bm_validate name "$2" || return 1
   _bm_locked _bm_rename_write "$1" "$2"
}

# -- The write of bmrename, with the lock held. "Is the new name free" and
# -- the rename are one step, so two shells cannot both take one name.
_bm_rename_write() {
   local line
   line="$(_bm_get "$1" all)"
   [[ -z "$line" ]] && { echo "❌ Bookmark '$1' not found"; return 1; }
   _bm_exists "$2" && { echo "❌ Bookmark '$2' already exists"; return 1; }
   # -- Rename in place, nothing is lost if it fails
   local -x BM_N="$1" BM_REPL
   BM_REPL="$(_bm_row_with "$line" 1 "$2")"
   _bm_rewrite '$1 == ENVIRON["BM_N"] { print ENVIRON["BM_REPL"]; next } { print }' || return 1
   echo "✅ Renamed: $1 → $2"
}

bmedit() {
   local editor="${EDITOR:-vim}" before="" rc=0
   echo "📝 Opening bookmarks in $editor"
   echo "   Format: name|target|count|timestamp|labels|scope|note"
   # -- The list as it is, kept for `bm undo` when the editor changes it.
   # -- The editor writes the file itself, so no other code sees the change.
   if before="$(command mktemp "${BOOKMARKS_FILE}.XXXXXX" 2> /dev/null)"; then
      command cp "$BOOKMARKS_FILE" "$before" 2> /dev/null || { command rm -f "$before"; before=""; }
   else
      before=""
   fi
   # -- ${=editor} word-splits, so EDITOR="code --wait" works
   ${=editor} "$BOOKMARKS_FILE" || rc=1
   if [[ -n "$before" ]]; then
      local REPLY was
      _bm_plain_rows "$before"
      was="$REPLY"
      _bm_plain_rows "$BOOKMARKS_FILE"
      if [[ "$was" != "$REPLY" ]] && command mv "$before" "$BM_UNDO_FILE" 2> /dev/null; then
         echo "💡 Take the edit back: bm undo"
      else
         command rm -f "$before"
      fi
   fi
   (( rc )) && { echo "❌ editor exited with an error"; return 1; }
   echo "✅ Done. Run 'bml' to see changes."
}

# -- bm undo: put the list back as it was before the last change to it.
# -- A change is a save, a removal, a rename, a label, a note, a scope, a
# -- prune, a tree, or an edit of the file. A jump is not a change: it only
# -- counts a use, and the counts of now are kept through an undo.
# -- It shows what would go back, asks, and writes with the lock held. The
# -- list as it is now then becomes the kept copy, so `bm undo` typed again
# -- brings the change back. One step, not a history.
# -- (Both reviewers of 2026-12-26 asked for it: prune and `bm edit` could
# -- take bookmarks with nothing to get them back from.)
_bm_undo() {
   if [[ ! -f "$BM_UNDO_FILE" ]]; then
      echo "📋 Nothing to undo: no change to the list has been kept yet"
      return 1
   fi
   local kept line name i
   kept="$(< "$BM_UNDO_FILE")"
   local -A was now
   local -a order parts old new lines
   local -a field_names=(folder labels Mac note)
   for line in "${(@f)kept}"; do
      parts=("${(@s:|:)line}")
      [[ -n "${parts[1]}" ]] || continue
      order+=("${parts[1]}")
      was[${parts[1]}]="${parts[2]}|${parts[5]}|${parts[6]}|${parts[7]}"
   done
   if [[ -s "$BOOKMARKS_FILE" ]]; then
      for line in "${(@f)$(< "$BOOKMARKS_FILE")}"; do
         parts=("${(@s:|:)line}")
         [[ -n "${parts[1]}" ]] || continue
         now[${parts[1]}]="${parts[2]}|${parts[5]}|${parts[6]}|${parts[7]}"
      done
   fi
   for name in "${order[@]}"; do
      if (( ! ${+now[$name]} )); then
         lines+=("   + $name   comes back")
      elif [[ "${was[$name]}" != "${now[$name]}" ]]; then
         old=("${(@s:|:)was[$name]}")
         new=("${(@s:|:)now[$name]}")
         for (( i = 1; i <= 4; i++ )); do
            [[ "${old[$i]}" == "${new[$i]}" ]] && continue
            lines+=("   ~ $name   ${field_names[$i]} back to:")
            if (( i == 1 )); then
               lines+=("       $(_bm_tilde "${old[$i]}")")
            else
               lines+=("       ${old[$i]:-(none)}")
            fi
         done
      fi
   done
   for name in "${(@ko)now}"; do
      (( ${+was[$name]} )) || lines+=("   - $name   goes away")
   done
   if (( ! ${#lines} )); then
      echo "📋 Nothing to undo: the list is as it was before the last change"
      return 1
   fi
   local -A kept_file
   local when=""
   (( $+builtins[zstat] )) && zstat -H kept_file -F '%Y-%m-%d %H:%M' -- "$BM_UNDO_FILE" 2> /dev/null && when="${kept_file[mtime]}"
   echo "📋 Undo the last change to the list${when:+ (made $when)}:"
   print -rl -- "${lines[@]}"
   echo ""
   _bm_confirm "Put the list back as it was before that change?" || { echo "❌ Cancelled. Nothing was changed"; return 1; }
   _bm_locked _bm_undo_write "$kept" || return 1
   echo "✅ The list is as it was before that change"
   echo "💡 Changed your mind: bm undo again"
}

# -- The write of `bm undo`, with the lock held. $1 = the kept copy as it
# -- was shown. When another shell has changed the list while the question
# -- waited, the kept copy is no longer the one shown: nothing is written.
# -- A row that is in both lists keeps the use count and time it has now.
_bm_undo_write() {
   if [[ ! -f "$BM_UNDO_FILE" || "$(< "$BM_UNDO_FILE")" != "$1" ]]; then
      echo "❌ The list changed while the question waited. Nothing was put back"
      echo "   Look again: bm undo"
      return 1
   fi
   local -x BM_UNDO_FROM="$BM_UNDO_FILE"
   _bm_rewrite_now '
      { uses[$1] = $3; used[$1] = $4 }
      END {
         while ((getline line < ENVIRON["BM_UNDO_FROM"]) > 0) {
            n = split(line, f, "|")
            if (f[1] == "") continue
            if (f[1] in uses) { f[3] = uses[f[1]]; f[4] = used[f[1]] }
            out = f[1]
            for (i = 2; i <= n; i++) out = out "|" f[i]
            print out
         }
      }'
}

# ============================================================================
# Check / Prune / Stats / Back
# ============================================================================

bmcheck() {
   [[ -s "$BOOKMARKS_FILE" ]] || { echo "📚 No bookmarks to check"; return 0; }
   echo "🔍 Checking each bookmark's folder (remote ones are not checked)"
   echo ""
   local broken=0 valid=0 remote=0 malformed=0
   # -- A seventh field is the note. An eighth is a bad line.
   local name target count ts tags scope note extra
   while IFS='|' read -r name target count ts tags scope note extra; do
      [[ -z "$name" ]] && continue
      if [[ -n "$extra" || -z "$target" ]]; then
         echo "⚠️  $name → a bad line in the file (fix it with: bm edit)"; (( malformed++ )); continue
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
   echo "📊 $valid here, $remote remote, $broken missing, $malformed bad lines"
   [[ $broken -gt 0 ]] && echo "💡 Remove the missing ones: bm prune"
   return 0
}

_bm_prune() {
   [[ -s "$BOOKMARKS_FILE" ]] || { echo "📚 No bookmarks to prune"; return 0; }
   local broken_names=() broken_targets=()
   local name target count ts tags scope rest
   while IFS='|' read -r name target count ts tags scope rest; do
      [[ -z "$name" ]] && continue
      _bm_is_remote "$target" && continue
      # -- Only prune entries visible here: a path missing on this Mac may be
      # -- perfectly valid on the machine it was scoped to.
      _bm_visible "$scope" || continue
      if [[ ! -d "$target" ]]; then
         broken_names+=("$name")
         broken_targets+=("$target")
         echo "❌ $name → $target"
      fi
   done < "$BOOKMARKS_FILE"
   if [[ ${#broken_names[@]} -eq 0 ]]; then
      echo "✅ Every bookmark for this Mac has its folder. Nothing to remove"
      return 0
   fi
   echo ""
   _bm_confirm "Remove these ${#broken_names[@]} bookmarks? Their folders are gone from this Mac" || { echo "❌ Cancelled"; return 1; }
   # -- The question can wait a long time. So look again now: a folder that
   # -- is back (a disk mounted meanwhile) keeps its bookmark. And the write
   # -- removes a row only when its name AND its folder are still the ones
   # -- listed above: a bookmark another tab has pointed somewhere else
   # -- meanwhile is not the one that was asked about. Until 2026-12-26 the
   # -- write went by name alone.
   local -a pairs
   local i
   for (( i = 1; i <= ${#broken_names}; i++ )); do
      [[ -d "${broken_targets[$i]}" ]] || pairs+=("${broken_names[$i]}|${broken_targets[$i]}")
   done
   # -- All of them in ONE write, and the write is checked. Until 2026-12-24
   # -- it was a write per bookmark, none checked, and then "Removed N".
   # -- Neither a name nor a folder can hold a newline or a bar, so the
   # -- pairs go to awk one a line.
   if (( ${#pairs} )); then
      local -x BM_PAIRS="${(F)pairs}"
      _bm_rewrite '
         BEGIN { n = split(ENVIRON["BM_PAIRS"], list, "\n"); for (i = 1; i <= n; i++) gone[list[i]] = 1 }
         !(($1 "|" $2) in gone)' || { echo "❌ Nothing was removed"; return 1; }
   fi
   # -- Counted in the file, not assumed
   local removed=0
   for (( i = 1; i <= ${#broken_names}; i++ )); do
      [[ -n "$(_bm_get "${broken_names[$i]}" all)" ]] || (( removed++ ))
   done
   echo "✅ Removed $removed bookmarks"
   (( removed == ${#broken_names} )) || echo "   Kept $(( ${#broken_names} - removed )): changed, or the folder is back, since the list above"
   (( removed )) && echo "💡 Take it back: bm undo"
   return 0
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
# A bookmark is a path: ~name
# ============================================================================

# -- Every bookmark that is a folder on this Mac is also a zsh named
# -- directory. ~gh_runners is its folder in any command (cp x ~gh_runners/),
# -- <TAB> completes under it, and the prompt shows that folder as ~name.
# -- Not made:
# --    a name zsh cannot take after a ~ (letters, digits, _ . - only, and
# --    not a digit first: ~1 is the folder stack)
# --    a remote host, or a folder for another Mac
# --    the home folder (~ stays ~), and / (every path would start ~name)
# --    a name that is a user of this Mac (~root stays root's home)
# --    a ~name something else set first
# -- _BM_NAMED lists the ones made here, so only those are taken away again
# -- when a bookmark is renamed or removed.
# -- _BM_NOT_USER remembers the names already checked against the users of
# -- this Mac. That check asks the system, 0.2 ms a name (measured
# -- 2026-12-26: 7.2 ms for 36), and this runs after every save and jump.
# -- _BM_NAMED_PATH is the folder each one was pointed at, to tell "still as
# -- bm made it" from "something else has pointed it elsewhere since".
(( ${+_BM_NAMED} )) || typeset -ga _BM_NAMED
(( ${+_BM_NOT_USER} )) || typeset -gA _BM_NOT_USER
zmodload -F zsh/stat b:zstat 2> /dev/null
zmodload zsh/parameter 2> /dev/null
zmodload zsh/datetime 2> /dev/null
if (( ! ${+_BM_NAMED_PATH} )); then
   typeset -gA _BM_NAMED_PATH
   # -- A tab that loaded this file before _BM_NAMED_PATH was added has the
   # -- names and no folders: take each one's folder as it is now.
   () {
      local name
      for name in "${_BM_NAMED[@]}"; do
         _BM_NAMED_PATH[$name]="${nameddirs[$name]}"
      done
   }
fi

_bm_named_dirs() {
   local name line host
   local -a parts
   local -A seen_file
   # -- Take away only what is still as bm made it. A name that something
   # -- else has pointed at another folder since is theirs now.
   for name in "${_BM_NAMED[@]}"; do
      [[ "${nameddirs[$name]}" == "${_BM_NAMED_PATH[$name]}" ]] && unhash -d -- "$name" 2> /dev/null
   done
   _BM_NAMED=()
   _BM_NAMED_PATH=()
   # -- the file as it is now, so the hook below knows when it has changed
   _BM_NAMED_STAMP=""
   (( $+builtins[zstat] )) && zstat -H seen_file -- "$BOOKMARKS_FILE" 2> /dev/null && _BM_NAMED_STAMP="${seen_file[mtime]}.${seen_file[size]}"
   # -- The file's time is in whole seconds. A file written in the second
   # -- it is read in can be written again in that second, to the same
   # -- size, and its time and size would then say "not changed". So such a
   # -- reading is not kept as "seen", and the next prompt reads once more.
   [[ -n "$_BM_NAMED_STAMP" ]] && (( ${seen_file[mtime]} >= EPOCHSECONDS )) && _BM_NAMED_STAMP=""
   [[ -s "$BOOKMARKS_FILE" ]] || return 0
   host="$(_bm_host)"
   for line in "${(@f)$(< "$BOOKMARKS_FILE")}"; do
      parts=("${(@s:|:)line}")
      name="${parts[1]}"
      [[ "$name" == [A-Za-z_]* && "$name" != *[^A-Za-z0-9_.-]* ]] || continue
      [[ "${parts[2]}" == /?* && "${parts[2]}" != "$HOME" ]] || continue
      [[ -z "${parts[6]}" || "${parts[6]}" == "any" || "${parts[6]}" == "$host" ]] || continue
      (( ${+nameddirs[$name]} )) && continue
      if (( ! ${+_BM_NOT_USER[$name]} )); then
         (( ${+userdirs[$name]} )) && continue
         _BM_NOT_USER[$name]=1
      fi
      hash -d -- "$name=${parts[2]}"
      _BM_NAMED+=("$name")
      _BM_NAMED_PATH[$name]="${parts[2]}"
   done
}

# -- Before each prompt: when the bookmark file is not the one last read
# -- (another tab saved, or `bm edit`), read the ~names again. One look at
# -- the file's time and size, no program started.
_bm_named_refresh() {
   local -A seen_file
   (( $+builtins[zstat] )) || return 0
   zstat -H seen_file -- "$BOOKMARKS_FILE" 2> /dev/null || return 0
   [[ "${seen_file[mtime]}.${seen_file[size]}" == "$_BM_NAMED_STAMP" ]] && return 0
   _bm_named_dirs
}

_bm_named_dirs
if [[ -o interactive ]]; then
   autoload -Uz add-zsh-hook
   add-zsh-hook precmd _bm_named_refresh
fi

# ============================================================================
# Tab completion (only when the completion system is loaded)
# ============================================================================

_bm_names_desc() {
   local -a out
   local name target count ts tags scope rest
   # -- _describe reads each entry as word:description. A colon in the name
   # -- needs a backslash, or the name is cut at it.
   [[ -s "$BOOKMARKS_FILE" ]] && while IFS='|' read -r name target count ts tags scope rest; do
      [[ -z "$name" ]] && continue
      out+=("${name//:/\\:}:${target}${tags:+ [$tags]}")
   done < "$BOOKMARKS_FILE"
   _describe 'bookmarks' out
}

# -- It returns 0 when ANY of its lists had a match. Until 2026-12-26 it
# -- returned what its last list returned, so `bm wait<TAB>` offered
# -- "waiting", said "nothing found" (no bookmark starts with wait), and
# -- fzf-tab, which goes by the return value, put nothing on the line.
_bm_completion() {
   local found=1
   if (( CURRENT == 2 )); then
      # -- bm NAME/<TAB>: the folders under that bookmark. `compset -P 1`
      # -- moves "NAME/" (up to the FIRST slash) out of what is completed,
      # -- and _files then looks under the bookmark's folder.
      if [[ "$PREFIX" == ?*/* ]]; then
         local under
         under="$(_bm_f "$(_bm_get "${PREFIX%%/*}")" 2)"
         if [[ -n "$under" && -d "$under" ]]; then
            compset -P 1 '*/'
            _files -W "$under" -/
            return
         fi
      fi
      local -a subs
      subs=('ls:List bookmarks' 'label:Show or change one bookmark labels' 'labels:Each label and its bookmarks' 'note:Show or set one bookmark note' 'here:Which bookmark is this folder' 'tree:A bookmark for each folder under one' 'waiting:AI sessions that are not at work' 'next:Go to the AI session that waits on you' 'peek:Print the last lines of a bookmark tab' 'scope:Which Mac a bookmark is for' 'check:Which folders are still there' 'prune:Remove bookmarks whose folder is gone' 'undo:Put the list back as it was before the last change' 'edit:Edit the file' 'back:Go back' 'help:Help' 'tab:Go to one bookmark tab in iTerm2' 'tabs:All iTerm2 tabs, or one per bookmark with a label')
      _describe 'subcommands' subs && found=0
      _bm_names_desc && found=0
   elif (( CURRENT == 3 )); then
      case "${words[2]}" in
         ls|list)
            local -a macs
            local mac
            for mac in ${(ov)BM_HOST_LABELS}; do
               macs+=("@${mac}:That Mac's own list, read live")
            done
            _describe 'other Macs' macs && found=0
            _bm_labels_desc && found=0
            ;;
         note|peek) _bm_names_desc && found=0 ;;
         here|next|waiting) ;;
         labels)
            local -a subs
            subs=('clear:Take one label off every bookmark' '--all:Every label with tabs and notes')
            _describe 'subcommands' subs && found=0
            _bm_labels_desc && found=0
            ;;
         tabs)
            local -a subs
            subs=('ls:Every open tab' 'save:Remember which Claude runs in which tab' 'restore:Start each saved Claude again')
            _describe 'subcommands' subs && found=0
            _bm_labels_desc && found=0
            ;;
         label|scope|tab) _bm_names_desc && found=0 ;;
         *) _files -/ && found=0 ;;
      esac
   elif (( CURRENT == 4 )) && [[ "${words[2]}" == "labels" && "${words[3]}" == "clear" ]]; then
      _bm_labels_desc && found=0
   fi
   return $found
}

# -- The labels in use, for <TAB>
_bm_labels_desc() {
   local -a labels
   labels=(${(f)"$(command awk -F'|' '$5 != "" { n = split($5, t, ","); for (i = 1; i <= n; i++) print t[i] }' "$BOOKMARKS_FILE" 2>/dev/null | command sort -u)"})
   _describe 'labels' labels
}
if (( $+functions[compdef] )); then
   compdef _bm_completion bm
   compdef _bm_names_desc bmrm bmcode bmrename
fi

# ============================================================================
# Aliases
# ============================================================================

# -- bookmarks, bookmark, bmlist and bmhelp were second spellings of bml, bm
# -- and bm help. Taken out on 2026-12-26: Mark never typed one. A tab that
# -- loaded the older file still has them, and so does one that reloads
# -- this file, so they are dropped here, each only while it still says
# -- what this file gave it. bmstats went the same day.
() {
   local word
   for word in 'bookmarks=bml' 'bookmark=bm' 'bmlist=bml' 'bmhelp=_bm_help'; do
      [[ "${aliases[${word%%=*}]:-}" == "${word#*=}" ]] && unalias -- "${word%%=*}"
   done
   (( ${+functions[bmstats]} )) && unfunction bmstats
   return 0
}

if [[ -z "$_BOOKMARKS_LOADED" ]]; then
   export _BOOKMARKS_LOADED=1
fi
