#!/bin/zsh
# ============================================================================
# Navigation Functions
# ============================================================================
# Managed by: hubers-devtools-system
# Do not edit - changes will be overwritten on update
# For custom functions, create your own file without _devtools_ prefix
# ============================================================================

# -- cd wrapper: make "cd ..." mean the same as the bare "..." alias.
# -- Zsh only expands aliases in command position, so "cd ..." never hit the
# -- alias and instead looked for a directory literally named "...".
# -- Any argument made only of dots (3 or more) becomes "up N-1 levels":
# --    cd ...    -> cd ../..
# --    cd ....   -> cd ../../..
# --    cd .....  -> cd ../../../..
# -- Everything else passes straight through to the builtin, so "cd -",
# -- "cd -P dir", and the chpwd hook (project-status) keep working.
cd() {
   local target="$1"
   if [[ $# -eq 1 && "$target" == ...* && "$target" != *[^.]* ]]; then
      local levels=$(( ${#target} - 1 ))
      local rel=".."
      local i
      for (( i = 2; i <= levels; i++ )); do
         rel="$rel/.."
      done
      builtin cd "$rel"
   else
      builtin cd "$@"
   fi
}
