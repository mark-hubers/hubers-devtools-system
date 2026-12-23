# ============================================================================
# Ultimate Developer .zshrc - Modular Configuration
# ============================================================================
# Managed by: hubers-devtools-system
# This file sources modular configs from ~/.zsh/{aliases.d,functions.d,path.d}
# For custom aliases/functions, create files in those dirs WITHOUT _devtools_ prefix
# For personal overrides, edit ~/.zshrc_local (never overwritten by installer)
# ============================================================================

# ============================================================================
# Completion System - MUST LOAD BEFORE OH-MY-ZSH
# ============================================================================

fpath=("$HOME/.zsh" $fpath)
autoload -Uz compinit
compinit

# Prevent dynamic function shadowing static completion
unset -f _kubectl 2>/dev/null
unset -f _microk8s_kubectl_completion 2>/dev/null
export KUBECTL_ENABLE_DYNAMIC_COMPLETION=false

# Source static kubectl completion if available
[[ -f "$HOME/.zsh/_kubectl_static" ]] && source "$HOME/.zsh/_kubectl_static"

# ============================================================================
# Oh-My-Zsh Core Setup
# ============================================================================

export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME=""  # No theme - Powerlevel10k handles the prompt
CASE_SENSITIVE="true"
DISABLE_AUTO_TITLE="true"
HIST_STAMPS="mm/dd/yyyy"

plugins=(
  git
  terraform
  asdf
  docker
  kubectl
  helm
  npm
  node
  python
  rust
  golang
  fzf
  fzf-tab
  zsh-autosuggestions
  fast-syntax-highlighting
)

source $ZSH/oh-my-zsh.sh

# Unalias commands that oh-my-zsh adds which can break scripts
unalias grep cat ls find 2>/dev/null

# ============================================================================
# Homebrew Environment
# ============================================================================

eval "$(/opt/homebrew/bin/brew shellenv)"

# ============================================================================
# PATH Configuration (Core)
# ============================================================================

# VSCode CLI
[[ -d "/Applications/Visual Studio Code.app" ]] && \
  export PATH="/Applications/Visual Studio Code.app/Contents/Resources/app/bin:$PATH"

# User bin directories
[[ -d "$HOME/bin" ]] && export PATH="$HOME/bin:$PATH"
[[ -d "$HOME/.local/bin" ]] && export PATH="$HOME/.local/bin:$PATH"

# Hubers Dev Tools framework detection
for possible_location in \
  "$HOME/my-tools/hubers-devtools-system" \
  "$HOME/hubers-devtools-system" \
  "$HOME/Projects/hubers-devtools-system" \
  "$HOME/repos/hubers-devtools-system" \
  "$HOME/mac-dev-setup" \
  "$HOME/Projects/mac-dev-setup"; do

  if [[ -f "$possible_location/bin/devsetup" ]]; then
    export DEVTOOLS_DIR="$possible_location"
    export PATH="$possible_location/bin:$PATH"
    break
  fi
done

# Additional PATH from path.d
for f in "$HOME/.zsh/path.d"/_devtools_*.zsh(N); do
  [[ -f "$f" ]] && source "$f"
done
for f in "$HOME/.zsh/path.d"/*.zsh(N); do
  [[ "$f" != */_devtools_* ]] && [[ -f "$f" ]] && source "$f"
done

# ============================================================================
# Load Modular Aliases (from ~/.zsh/aliases.d/)
# ============================================================================
# Files with _devtools_ prefix are managed by hubers-devtools-system
# Your custom files (without prefix) are loaded after and never touched

for f in "$HOME/.zsh/aliases.d"/_devtools_*.zsh(N); do
  [[ -f "$f" ]] && source "$f"
done
for f in "$HOME/.zsh/aliases.d"/*.zsh(N); do
  [[ "$f" != */_devtools_* ]] && [[ -f "$f" ]] && source "$f"
done

# ============================================================================
# Load Modular Functions (from ~/.zsh/functions.d/)
# ============================================================================
# Files with _devtools_ prefix are managed by hubers-devtools-system
# Your custom files (without prefix) are loaded after and never touched

for f in "$HOME/.zsh/functions.d"/_devtools_*.zsh(N); do
  [[ -f "$f" ]] && source "$f"
done
for f in "$HOME/.zsh/functions.d"/*.zsh(N); do
  [[ "$f" != */_devtools_* ]] && [[ -f "$f" ]] && source "$f"
done

# ============================================================================
# Environment Variables
# ============================================================================

export EDITOR='code --wait'
export VISUAL='code --wait'
export PAGER=""
export AWS_PAGER=""

# History
export HISTSIZE=10000
export SAVEHIST=10000
export HISTFILE=~/.zsh_history
setopt EXTENDED_HISTORY SHARE_HISTORY APPEND_HISTORY INC_APPEND_HISTORY
setopt HIST_EXPIRE_DUPS_FIRST HIST_IGNORE_DUPS HIST_FIND_NO_DUPS HIST_REDUCE_BLANKS

# Locale (cross-platform)
if [[ "$OSTYPE" == "darwin"* ]]; then
  export LANG="${LANG:-en_US.UTF-8}"
elif [[ "$OSTYPE" == "linux-gnu"* ]] || [[ -n "$WSL_DISTRO_NAME" ]]; then
  export LANG=en_US.UTF-8
  export LC_ALL=en_US.UTF-8
else
  export LANG=en_US.UTF-8
fi

# Terraform
export TF_PLUGIN_CACHE_DIR="$HOME/.terraform.d/plugin-cache"
export TERRAGRUNT_DOWNLOAD="$HOME/.terraform.d/terragrunt"

# ============================================================================
# ASDF Version Manager
# ============================================================================

## asdf 0.16+ (Go rewrite) dropped libexec/asdf.sh - just add shims to PATH.
## Older asdf (<=0.15) still ships asdf.sh, so source it if present.
if [[ -f /opt/homebrew/opt/asdf/libexec/asdf.sh ]]; then
  . /opt/homebrew/opt/asdf/libexec/asdf.sh                     # asdf <= 0.15 (Intel/ARM brew)
elif [[ -f /usr/local/opt/asdf/libexec/asdf.sh ]]; then
  . /usr/local/opt/asdf/libexec/asdf.sh                        # asdf <= 0.15 (Intel brew)
elif [[ -f "$HOME/.asdf/asdf.sh" ]]; then
  . "$HOME/.asdf/asdf.sh"                                      # asdf <= 0.15 (git install)
elif command -v asdf >/dev/null 2>&1; then
  ## asdf 0.16+ : no script to source, add the shims dir to PATH
  export ASDF_DATA_DIR="${ASDF_DATA_DIR:-$HOME/.asdf}"
  export PATH="$ASDF_DATA_DIR/shims:$PATH"
fi

# ============================================================================
# fzf Configuration
# ============================================================================

export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
export FZF_ALT_C_COMMAND='fd --type d --hidden --follow --exclude .git'

# Catppuccin Mocha theme
export FZF_DEFAULT_OPTS="--preview-window=right:60%:wrap --ansi --height 60% --layout=reverse --border --inline-info \
--color=bg+:#ffd700,bg:#1e1e2e,spinner:#f5e0dc,hl:#f38ba8 \
--color=fg:#cdd6f4,header:#f38ba8,info:#cba6f7,pointer:#af0000 \
--color=marker:#f5e0dc,fg+:#000000,prompt:#cba6f7,hl+:#af0000 \
--pointer=▶ --gutter=' '"
# -- ACCESSIBILITY (2026-12-23): the SELECTED line is black on gold, 15:1.
# -- It was bg+:#313244 on bg:#1e1e2e, which is 1.30:1, with the same text
# -- colour as every other line. Mark could not see which line the arrow keys
# -- were on. Blue is not an option for him. Do not theme this back to a
# -- low-contrast palette. The same colours are given to fzf-tab below.

export FZF_CTRL_T_OPTS="--preview 'bat --color=always --style=numbers --line-range=:500 {}'"
export FZF_ALT_C_OPTS="--preview 'eza --icons --git --color=always {}'"

# ============================================================================
# fzf-tab Configuration
# ============================================================================

zstyle ':completion:*' menu yes select
zstyle ':completion:*' matcher-list '' 'm:{[:lower:][:upper:]}={[:upper:][:lower:]}'
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
zstyle ':fzf-tab:*' switch-group ',' '.'
# -- fzf-tab does not read FZF_DEFAULT_OPTS (its use-fzf-default-opts is off),
# -- so the Tab menu had fzf's built-in dark theme: selected line 1.59:1 on
# -- black. Same black-on-gold selected line as FZF_DEFAULT_OPTS above.
zstyle ':fzf-tab:*' fzf-flags '--color=bg+:#ffd700,fg+:#000000,hl+:#af0000,pointer:#af0000' '--pointer=▶' '--gutter= '

zstyle ':fzf-tab:*' fzf-preview \
  'if [ -f $realpath ]; then
    if command -v bat &> /dev/null; then
      bat --color=always --style=numbers --line-range=:500 $realpath 2>/dev/null
    else
      head -n 100 $realpath 2>/dev/null
    fi
  elif [ -d $realpath ]; then
    if command -v eza &> /dev/null; then
      eza -la --icons --git --color=always $realpath 2>/dev/null
    else
      ls -lah --color=always $realpath 2>/dev/null
    fi
  else
    echo "Unknown file type"
  fi'

# Load preview modules
for file in ~/.zsh/previews/*.zsh(N); do
  [[ -r "$file" ]] && source "$file"
done

# ============================================================================
# Toolkits (loaded from ~/.zsh/)
# ============================================================================

[[ -f ~/.zsh/network-toolkit.zsh ]] && source ~/.zsh/network-toolkit.zsh
## Reach internal Alvaria hosts from a machine that cannot see them.
[[ -f ~/.zsh/work-proxy.zsh ]] && source ~/.zsh/work-proxy.zsh
## Point nxrm-xfer at that tunnel, and ONLY nxrm-xfer. Must come after
## work-proxy.zsh: it looks for a listening port, which workproxy provides.
[[ -f ~/.zsh/nexus-proxy.zsh ]] && source ~/.zsh/nexus-proxy.zsh
[[ -f ~/.zsh/aws-sso-toolkit.zsh ]] && source ~/.zsh/aws-sso-toolkit.zsh
# -- awsid: named AWS handles with read-only default (handles in ~/.zsh/local/)
# -- ~/.zshenv normally loads awsid + ghid already (zshenv.block); skip if so.
(( $+functions[awsid] )) || { [[ -f ~/.zsh/aws-identity.zsh ]] && source ~/.zsh/aws-identity.zsh; }
(( $+functions[ghid] ))  || { [[ -f ~/.zsh/github-cli-toolkit.zsh ]] && source ~/.zsh/github-cli-toolkit.zsh; }
[[ -f ~/.zsh/bookmarks.zsh ]] && source ~/.zsh/bookmarks.zsh
[[ -f ~/.zsh/markdown-toolkit.zsh ]] && source ~/.zsh/markdown-toolkit.zsh
[[ -f ~/.zsh/favorites.zsh ]] && source ~/.zsh/favorites.zsh
[[ -f ~/.zsh/project-status.zsh ]] && source ~/.zsh/project-status.zsh

# ============================================================================
# iTerm2 Integration
# ============================================================================

export COLORTERM=truecolor

if [[ "$TERM_PROGRAM" == "iTerm.app" ]] || [[ -n "$ITERM_SESSION_ID" ]]; then
    export ITERM2_DETECTED=1
    [[ -f ~/.iterm2_shell_integration.zsh ]] && source ~/.iterm2_shell_integration.zsh

    unalias imgcat 2>/dev/null
    # -- `function imgcat`, not `imgcat()`, here and in the else branch. iTerm2's
    # -- shell integration defines an ALIAS named imgcat. zsh parses this whole
    # -- if/else before it runs any of it, so the unalias above has not run yet
    # -- when the definitions are read, and `imgcat()` then fails with "defining
    # -- function based on alias" and .zshrc STOPS here (rc 126). That broke
    # -- every second load, so the `reload` alias never reached the extensions
    # -- (found 2026-12-22). The `function` form is not alias-expanded.
    function imgcat {
        [[ -x ~/.iterm2/imgcat ]] && ~/.iterm2/imgcat "$@" || echo "Run: brew install imgcat"
    }
    title() { echo -ne "\033]0;$*\007"; }
    badge() { printf "\e]1337;SetBadgeFormat=%s\a" $(echo -n "$*" | base64); }
    clearbadge() { printf "\e]1337;SetBadgeFormat=\a"; }
    notify() {
        local msg="${1:-Done}"
        osascript -e "display notification \"$msg\" with title \"Terminal\"" 2>/dev/null
        printf "\e]9;%s\a" "$msg"
    }
    tabcolor() { printf "\e]6;1;bg;red;brightness;%s\a\e]6;1;bg;green;brightness;%s\a\e]6;1;bg;blue;brightness;%s\a" "$1" "$2" "$3"; }
    tabreset() { printf "\e]6;1;bg;*;default\a"; }
    tabwork() { tabcolor 255 100 100; badge "WORK"; }
    tabprod() { tabcolor 255 50 50; badge "PROD"; }
    tabdev() { tabcolor 100 255 100; badge "DEV"; }

    # SSH with auto profile switch
    ssh() {
        local host=""
        for arg in "$@"; do [[ "$arg" != -* ]] && host="$arg" && break; done
        if [[ -n "$host" ]]; then
            local profile=$(grep -A5 "Host $host" ~/.ssh/config 2>/dev/null | grep "# iTerm2Profile:" | cut -d: -f2 | tr -d ' ')
            [[ -n "$profile" ]] && echo -ne "\033]50;SetProfile=$profile\a"
        fi
        command ssh "$@"
        echo -ne "\033]50;SetProfile=Default\a"
    }
else
    export ITERM2_DETECTED=0
    function imgcat { echo "Requires iTerm2"; }
    badge() { :; }
    clearbadge() { :; }
fi

# ============================================================================
# Powerlevel10k Prompt
# ============================================================================

typeset -g POWERLEVEL9K_INSTANT_PROMPT=quiet
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi

if [[ -f /opt/homebrew/share/powerlevel10k/powerlevel10k.zsh-theme ]]; then
  source /opt/homebrew/share/powerlevel10k/powerlevel10k.zsh-theme
elif [[ -f /usr/local/share/powerlevel10k/powerlevel10k.zsh-theme ]]; then
  source /usr/local/share/powerlevel10k/powerlevel10k.zsh-theme
elif [[ -f ~/powerlevel10k/powerlevel10k.zsh-theme ]]; then
  source ~/powerlevel10k/powerlevel10k.zsh-theme
fi

[[ -f ~/.p10k.zsh ]] && source ~/.p10k.zsh

# ============================================================================
# Extensions Hook (for external projects)
# ============================================================================
# Projects install *.zsh files to ~/.zsh/extensions.d/ and they load here
# Loaded BEFORE ~/.zshrc_local so user can override extension aliases

if [[ -d "$HOME/.zsh/extensions.d" ]]; then
  for _ext in "$HOME/.zsh/extensions.d"/*.zsh(N); do
    [[ -f "$_ext" ]] && source "$_ext"
  done
  unset _ext
fi

# ============================================================================
# Favorites Startup
# ============================================================================

if type _favorites_startup &>/dev/null; then
  _favorites_startup
fi

# Disable bracketed paste
unset zle_bracketed_paste

# ============================================================================
# User customizations loaded from ~/.zshrc_local (never overwritten by setup)
# ============================================================================
[[ -f ~/.zshrc_local ]] && source ~/.zshrc_local

# ============================================================================
# PRESERVE BELOW - Everything after this line is kept when setup updates .zshrc
# ============================================================================
# Tools like iTerm2, nvm, conda, etc. append lines here - they won't be lost!
