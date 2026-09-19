#!/bin/zsh
# ============================================================================
# Modern CLI Tool Aliases
# ============================================================================
# Managed by: hubers-devtools-system
# Do not edit - changes will be overwritten on update
# For custom aliases, create your own file without _devtools_ prefix
# ============================================================================

# eza (modern ls) with wrapper for muscle-memory compatibility
if command -v eza &> /dev/null; then
  # Wrapper function to translate common ls flags to eza
  ls() {
    local args=("$@")
    local translated=()
    local has_ltr=false
    local has_la=false
    local path_args=()

    for arg in "${args[@]}"; do
      case "$arg" in
        -ltr|-ltra|-latr|-ltrah|-ltrh)
          has_ltr=true
          has_la=true
          ;;
        -lt|-lth)
          # newest first (eza default for --sort modified)
          translated+=(--sort=modified --reverse -l)
          ;;
        -la|-al)
          has_la=true
          ;;
        -l)
          translated+=(-l)
          ;;
        -a)
          translated+=(-a)
          ;;
        -h)
          translated+=(-h)
          ;;
        -*)
          # Pass through other flags (may or may not work)
          translated+=("$arg")
          ;;
        *)
          # Path argument
          path_args+=("$arg")
          ;;
      esac
    done

    # Build final command
    if [[ "$has_ltr" == true ]]; then
      # -ltr = long, all, sort by time (oldest first / newest last)
      command eza --icons --git -la --sort=modified "${path_args[@]}"
    elif [[ "$has_la" == true ]]; then
      command eza --icons --git -la "${translated[@]}" "${path_args[@]}"
    elif [[ ${#translated[@]} -gt 0 || ${#path_args[@]} -gt 0 ]]; then
      command eza --icons --git "${translated[@]}" "${path_args[@]}"
    else
      command eza --icons --git
    fi
  }

  alias ll='eza --icons --git -lah --sort=modified --reverse'
  alias dir='eza --icons --git -lah --sort=modified --reverse'
  alias la='eza --icons --git -a'
  alias lt='eza --icons --git --tree --level=2'
  alias l='eza --icons --git -lh'
  alias ltr='eza --icons --git -la --sort=modified'
  alias lsr='/bin/ls -ltr'
  alias llr='/bin/ls -la'
  alias realls='/bin/ls'
else
  alias ll='ls -latro'
  alias dir='ls -latro'
  alias ltr='ls -ltr'
  alias lsr='ls -ltr'
  alias llr='ls -la'
fi

# bat (modern cat)
if command -v bat &> /dev/null; then
  alias cat='bat --style=auto'
  alias rawcat='/bin/cat'
  alias plaincat='bat --plain'
  alias catp='/bin/cat'
else
  alias catp='/bin/cat'
fi

# ripgrep (modern grep)
if command -v rg &> /dev/null; then
  alias rgrep="rg"
  alias greps='rg -i'
  alias grepi='rg -i'
  alias grip='rg -i'
else
  alias greps='grep -i'
  alias grepi='grep -i'
  alias grip='grep -i'
fi

# fd (modern find) — use `fd` by its real name. Do NOT alias find=fd: it shadows the
# `find` coreutil and silently breaks `find ... -exec` in scripts/tools (same bug class
# as the old paste=pbpaste shadow that dumped the clipboard). fd is already on PATH as `fd`.

# zoxide history search
if command -v zoxide &> /dev/null; then
  alias h='history -100 | fzf --tac --no-sort | sed "s/^ *[0-9]* *//"'
fi
