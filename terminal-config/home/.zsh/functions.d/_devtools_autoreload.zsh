## ============================================================================
## autoreload - a running tab picks up a changed ~/.zsh file by itself
## ============================================================================
# -- WHY (2026-12-22): `bm go` was deployed at 17:43. Every tab on the Mac had
# -- started at 15:59, and a shell reads its files once. So `bm go gh_runners`
# -- ran the OLD bm in all 17 tabs and said "Directory not found". The answer
# -- was "type source ~/.zsh/bookmarks.zsh". Mark: "why should i have to do
# -- that step". He should not.
# --
# -- WHAT: just before a command runs (preexec) and before each prompt
# -- (precmd), look at the files this shell loaded. A file whose bytes changed
# -- is checked with `zsh -n` and sourced again, that file only. One line says
# -- so: "-INFO- reloaded bookmarks.zsh (changed on disk)".
# --
# -- preexec is the hook that matters. A tab that sat idle drew its prompt
# -- long before the deploy, so precmd alone would still run the old function.
# -- A function redefined in preexec IS the one the command then runs. An
# -- alias is expanded before preexec, so a changed alias arrives one command
# -- late.
# --
# -- WHAT IS WATCHED: only what this shell loaded.
# --   top level    a ~/.zsh/*.zsh file that owns a function here
# --                ($functions_source), so ush-news.zsh, which .zshrc never
# --                sources, is never loaded by this either
# --   .d folders   aliases.d, functions.d, previews, extensions.d, and any
# --                other folder a loaded function came from (github-toolkit.d)
# --   path.d       a notice only. A PATH file read twice adds its entries twice
# --   never        data files (bookmarks.txt ...), local/, ~/.zshrc itself
# --
# -- WHAT A RELOAD IS NOT. It is not a new shell.
# --   - a function or alias REMOVED from a file stays defined in old tabs
# --   - `VAR="${VAR:-default}"` keeps the tab's old value
# --   - `zsh -n` stops a file that does not parse. It does not stop a file
# --     that parses and calls something not written yet. Deploy finished work.
# --
# -- CONTRACT for every file in ~/.zsh: sourcing it a second time, alone, must
# -- print nothing and must not take over a name another file owns. A file that
# -- has a startup-only action tests $_DEVTOOLS_RELOADING, which is set while
# -- this hook sources it. No file needs that today (the last one was the tmux
# -- auto-attach, removed 2026-12-23).
# -- tests.d/18-autoreload.sh runs that over every installed file.
# --
# -- OFF SWITCH: DEVTOOLS_NO_AUTORELOAD=1, in the environment or set in the
# -- tab at any time. Non-interactive shells never get the hooks.

[[ -o interactive ]] || return 0

# -- ~/.zsh, worked out from where this file is (it lives in functions.d)
typeset -g  _DEVTOOLS_AUTORELOAD_DIR="${${(%):-%x}:a:h:h}"
typeset -g  _DEVTOOLS_AUTORELOAD_READY
typeset -gA _DEVTOOLS_AUTORELOAD_MTIME _DEVTOOLS_AUTORELOAD_SUM
typeset -ga _DEVTOOLS_AUTORELOAD_TOP _DEVTOOLS_AUTORELOAD_DIRS
typeset -ga _DEVTOOLS_AUTORELOAD_FILES _DEVTOOLS_AUTORELOAD_PATHFILES
typeset -ga _DEVTOOLS_AUTORELOAD_CHANGED _DEVTOOLS_AUTORELOAD_NOTES
typeset -ga _DEVTOOLS_AUTORELOAD_OLDPATH

## ------------------------------------------------------------ what to watch
# -- Fills _DEVTOOLS_AUTORELOAD_FILES (reload these) and _PATHFILES (notice
# -- only). A glob every time, so a NEW file dropped into a .d folder is seen.
_devtools_autoreload_list() {
   emulate -L zsh
   local folder
   _DEVTOOLS_AUTORELOAD_FILES=( $_DEVTOOLS_AUTORELOAD_TOP )
   for folder in $_DEVTOOLS_AUTORELOAD_DIRS; do
      _DEVTOOLS_AUTORELOAD_FILES+=( "$folder"/*.zsh(N) )
   done
   _DEVTOOLS_AUTORELOAD_PATHFILES=( "$_DEVTOOLS_AUTORELOAD_DIR/path.d"/*.zsh(N) )
}

## ------------------------------------------------------------------- start
# -- Runs once, at the first prompt, when .zshrc has finished. Records what
# -- this shell loaded and what each file looked like at that moment.
_devtools_autoreload_init() {
   emulate -L zsh
   _DEVTOOLS_AUTORELOAD_READY=off
   zmodload zsh/parameter zsh/datetime 2>/dev/null || return 1
   zmodload -F zsh/stat b:zstat 2>/dev/null || return 1

   local dir="$_DEVTOOLS_AUTORELOAD_DIR" name src folder file
   local sum size rest
   local -A owner
   local -a st

   for name in ${(k)functions_source}; do
      owner[${functions_source[$name]:a}]=1
   done

   _DEVTOOLS_AUTORELOAD_TOP=()
   for file in "$dir"/*.zsh(N); do
      (( ${+owner[$file]} )) && _DEVTOOLS_AUTORELOAD_TOP+=( "$file" )
   done

   # -- .zshrc loops source everything in these four
   _DEVTOOLS_AUTORELOAD_DIRS=()
   for name in aliases.d functions.d previews extensions.d; do
      [[ -d "$dir/$name" ]] && _DEVTOOLS_AUTORELOAD_DIRS+=( "$dir/$name" )
   done
   # -- a toolkit's module folder counts when a loaded function came from it
   for src in ${(k)owner}; do
      [[ "$src" == "$dir"/*/*.zsh ]] || continue
      folder="${src:h}"
      [[ "${folder:t}" == (path.d|local) ]] && continue
      (( ${_DEVTOOLS_AUTORELOAD_DIRS[(Ie)$folder]} )) || _DEVTOOLS_AUTORELOAD_DIRS+=( "$folder" )
   done

   _devtools_autoreload_list
   _DEVTOOLS_AUTORELOAD_MTIME=()
   _DEVTOOLS_AUTORELOAD_SUM=()
   for file in $_DEVTOOLS_AUTORELOAD_FILES $_DEVTOOLS_AUTORELOAD_PATHFILES; do
      zstat -A st +mtime -- "$file" 2>/dev/null || continue
      _DEVTOOLS_AUTORELOAD_MTIME[$file]=$st[1]
   done
   # -- one cksum for all of them: the installer rewrites files that did not
   # -- change, and a new mtime with the same bytes must not reload 17 tabs
   if (( ${#_DEVTOOLS_AUTORELOAD_MTIME} )); then
      while read -r sum size rest; do
         [[ -n "$rest" ]] && _DEVTOOLS_AUTORELOAD_SUM[$rest]="$sum $size"
      done < <(cksum -- ${(k)_DEVTOOLS_AUTORELOAD_MTIME} 2>/dev/null)
   fi

   _DEVTOOLS_AUTORELOAD_READY=1
}

## -------------------------------------------------------------------- scan
# -- Decides. Fills _DEVTOOLS_AUTORELOAD_CHANGED (source these) and _NOTES
# -- (lines to print). Sources nothing itself: it runs under `emulate -L`,
# -- and a file sourced in here would lose every option it sets.
_devtools_autoreload_scan() {
   emulate -L zsh
   local file rel sum pathfile now=$EPOCHSECONDS
   local -a st

   _DEVTOOLS_AUTORELOAD_CHANGED=()
   _DEVTOOLS_AUTORELOAD_NOTES=()
   _devtools_autoreload_list

   for file in $_DEVTOOLS_AUTORELOAD_FILES $_DEVTOOLS_AUTORELOAD_PATHFILES; do
      zstat -A st +mtime -- "$file" 2>/dev/null || continue
      # -- the fast path, taken by every file on nearly every command
      [[ "$st[1]" == "${_DEVTOOLS_AUTORELOAD_MTIME[$file]-}" ]] && continue

      # -- written in this very second: it may still be being written, so
      # -- look again at the next command. A time in the future (clock moved
      # -- back) is not "just now", or it would be skipped forever.
      (( st[1] <= now && now - st[1] < 1 )) && continue

      sum="$(cksum < "$file" 2>/dev/null)"
      _DEVTOOLS_AUTORELOAD_MTIME[$file]=$st[1]
      # -- rewritten with the same bytes (the installer does this): not a change
      [[ -n "$sum" && "$sum" == "${_DEVTOOLS_AUTORELOAD_SUM[$file]-}" ]] && continue
      _DEVTOOLS_AUTORELOAD_SUM[$file]="$sum"

      rel="${file#$_DEVTOOLS_AUTORELOAD_DIR/}"
      pathfile=0
      (( ${_DEVTOOLS_AUTORELOAD_PATHFILES[(Ie)$file]} )) && pathfile=1
      if (( pathfile )); then
         _DEVTOOLS_AUTORELOAD_NOTES+=( "-INFO- $rel changed on disk. PATH changes need a new tab." )
      elif ! zsh -f -n "$file" 2>/dev/null; then
         _DEVTOOLS_AUTORELOAD_NOTES+=( "-WARNING- $rel changed on disk but does not parse. This tab keeps the old version." )
      else
         _DEVTOOLS_AUTORELOAD_CHANGED+=( "$file" )
      fi
   done
}

## -------------------------------------------------------------------- PATH
# -- A file that puts its folder on PATH does it again when read a second
# -- time. Undo exactly that and nothing else. The old PATH is looked for as
# -- one block inside the new one; what the file put in front of it or behind
# -- it is kept only when it is really new, once. Everything that was there
# -- before stays as it was, duplicates included: an inherited PATH often has
# -- them (38 entries, 29 different, measured 2026-12-22) and they are not
# -- ours to remove. No block found means the file rebuilt PATH its own way,
# -- and then it is left alone.
# -- In: _DEVTOOLS_AUTORELOAD_OLDPATH = PATH before the file was sourced.
_devtools_autoreload_fix_path() {
   emulate -L zsh
   local -a old before after keep
   local entry
   local -i count offset found=-1
   old=( "${_DEVTOOLS_AUTORELOAD_OLDPATH[@]}" )
   count=${#old}
   (( count )) || return 0
   [[ "${(pj:\0:)path}" == "${(pj:\0:)old}" ]] && return 0

   for (( offset = 0; offset <= ${#path} - count; offset++ )); do
      if [[ "${(pj:\0:)path[offset+1,offset+count]}" == "${(pj:\0:)old}" ]]; then
         found=$offset
         break
      fi
   done
   (( found >= 0 )) || return 0

   (( found > 0 )) && before=( "${(@)path[1,found]}" )
   (( found + count < ${#path} )) && after=( "${(@)path[found+count+1,-1]}" )
   for entry in "${before[@]}"; do
      (( ${old[(Ie)$entry]} || ${keep[(Ie)$entry]} )) || keep+=( "$entry" )
   done
   before=( "${keep[@]}" )
   keep=()
   for entry in "${after[@]}"; do
      (( ${old[(Ie)$entry]} || ${before[(Ie)$entry]} || ${keep[(Ie)$entry]} )) || keep+=( "$entry" )
   done
   path=( "${before[@]}" "${old[@]}" "${keep[@]}" )
}

## -------------------------------------------------------------------- hook
# -- No `emulate -L` and no plain local names here, on purpose. The files are
# -- sourced from inside this function, so (1) an option a file sets must
# -- survive, and (2) zsh's dynamic scope would let a file's own `name=value`
# -- land in a local of ours called `name` and be lost. Hence _dar_*.
_devtools_autoreload_check() {
   [[ -n "${DEVTOOLS_NO_AUTORELOAD:-}" ]] && return 0
   if [[ -z "$_DEVTOOLS_AUTORELOAD_READY" ]]; then
      _devtools_autoreload_init
      return 0
   fi
   [[ "$_DEVTOOLS_AUTORELOAD_READY" == 1 ]] || return 0

   _devtools_autoreload_scan || return 0
   (( ${#_DEVTOOLS_AUTORELOAD_CHANGED} + ${#_DEVTOOLS_AUTORELOAD_NOTES} )) || return 0

   local _dar_file _dar_note
   local -a _dar_done
   for _dar_file in "${_DEVTOOLS_AUTORELOAD_CHANGED[@]}"; do
      _DEVTOOLS_AUTORELOAD_OLDPATH=( "${path[@]}" )
      {
         # -- the signal a file tests to skip its startup-only actions
         typeset -g _DEVTOOLS_RELOADING=1
         source "$_dar_file"
      } always {
         unset _DEVTOOLS_RELOADING
      }
      _devtools_autoreload_fix_path
      _dar_done+=( "${_dar_file#$_DEVTOOLS_AUTORELOAD_DIR/}" )
   done

   (( ${#_dar_done} )) && print -r -- "-INFO- reloaded ${(j:, :)_dar_done} (changed on disk)"
   for _dar_note in "${_DEVTOOLS_AUTORELOAD_NOTES[@]}"; do
      print -r -- "$_dar_note"
   done
   return 0
}

# -- add-zsh-hook does not add the same function twice, so a reload of this
# -- file (it watches itself too) leaves one hook of each kind
if autoload -Uz add-zsh-hook 2>/dev/null; then
   add-zsh-hook precmd  _devtools_autoreload_check
   add-zsh-hook preexec _devtools_autoreload_check
fi
