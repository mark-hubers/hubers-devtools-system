#!/bin/zsh
# Ultimate Terminal Setup - Installer (Powerlevel10k Edition)
# 
# This installs the terminal configuration (zshrc, toolkits, docs)
# It does NOT install tools - use bootstrap.sh for full setup or devsetup for tools
#
# SAFE TO RUN MULTIPLE TIMES
#
# Usage:  ./INSTALL.sh [--yes]     --yes (or DEVTOOLS_YES=1): install p10k
#                                  without asking. Normally run via ../setup.sh

for _arg in "$@"; do
  case "$_arg" in
    --yes|-y) export DEVTOOLS_YES=1 ;;
    *) echo "Unknown option: $_arg"; exit 2 ;;
  esac
done
unset _arg

echo "🚀 Ultimate Terminal Setup - Powerlevel10k Edition"
echo "══════════════════════════════════════════════════════════════"
echo ""

# Detect framework location (where this script is running from)
SCRIPT_DIR="${0:a:h}"
FRAMEWORK_DIR="$(dirname "$SCRIPT_DIR")"
# -- Every copy below is relative to terminal-config/; run from anywhere.
cd "$SCRIPT_DIR" || { echo "❌ cannot cd to $SCRIPT_DIR"; exit 1; }

# Verify we're in the right place
if [[ ! -f "$FRAMEWORK_DIR/bin/devsetup" ]]; then
    echo "⚠️  Warning: Can't find devsetup at $FRAMEWORK_DIR/bin/"
    echo "   Make sure you're running from the terminal-config directory"
fi

echo "Framework location: $FRAMEWORK_DIR"
echo ""

# Backup existing files
if [ -f ~/.zshrc ]; then
  backup_file=~/.zshrc.backup.$(date +%Y%m%d-%H%M%S)
  echo "📦 Backing up ~/.zshrc to $backup_file"
  cp ~/.zshrc "$backup_file"
  # -- Keep the five newest backups; every run makes one and they were piling up
  ls -t ~/.zshrc.backup.* 2>/dev/null | tail -n +6 | while IFS= read -r old; do rm -f "$old"; done
fi

# Remove old starship config that might conflict
if [ -f ~/.config/starship.toml ]; then
  echo "📦 Backing up old ~/.config/starship.toml"
  mv ~/.config/starship.toml ~/.config/starship.toml.old
fi

# Create directories
mkdir -p ~/.zsh/previews
mkdir -p ~/.zsh/extensions.d   # External projects install here (functionality + favorites)
mkdir -p ~/.zsh/aliases.d      # Modular alias definitions
mkdir -p ~/.zsh/functions.d    # Modular function definitions
mkdir -p ~/.zsh/path.d         # Modular PATH additions
mkdir -p ~/.cache

echo "📥 Installing files..."

# Preserve content below the marker line from old .zshrc
PRESERVE_MARKER="# PRESERVE BELOW"
PRESERVED_CONTENT=""
if [[ -f ~/.zshrc ]] && grep -q "$PRESERVE_MARKER" ~/.zshrc; then
    echo "📋 Preserving appended content from old .zshrc..."
    # Get everything after the PRESERVE BELOW section. The marker is followed
    # by a divider line and one explanatory comment; skip those two only if
    # they really are that shape, so a changed template never eats user lines.
    PRESERVED_CONTENT=$(awk -v marker="$PRESERVE_MARKER" '
        index($0, marker) { found=1; skip=2; next }
        found && skip>0 { if ($0 ~ /^# (=+|Tools like )/) { skip--; next } else { skip=0 } }
        found { print }' ~/.zshrc)
    if [[ -n "$PRESERVED_CONTENT" ]]; then
        echo "   Found content to preserve (iTerm2, nvm, etc.)"
    fi
fi

# ----------------------------------------------------------------------------
# Scrub known-dead cruft from the preserved content.
# The PRESERVE section is copied forward verbatim on every reinstall, so lines
# left behind by tools that changed or were removed (e.g. asdf's libexec/asdf.sh,
# gone since asdf 0.16) get carried forever and error on every shell start.
# Each pattern below is an ERE for a line that is safe to drop. We log what we
# remove so nothing disappears silently.
# ----------------------------------------------------------------------------
OBSOLETE_PATTERNS=(
    '^[[:space:]]*(\.|source)[[:space:]]+.*libexec/asdf\.sh'  # asdf.sh - removed in asdf 0.16+ (matches brew --prefix and full-path forms)
    '^[[:space:]]*#[[:space:]]*asdf version manager[[:space:]]*$'  # orphaned comment for the above
    # -- fzf's own installer appends this line. It loads fzf's shell integration
    # -- a SECOND time, after fzf-tab, and takes the Tab key back: Tab then shows
    # -- a plain list with no selected line instead of the fzf-tab pick menu
    # -- (found 2026-12-23; ~/.fzf.zsh was written 2026-12-22). The oh-my-zsh
    # -- `fzf` plugin already loads the integration, so Ctrl-R and Ctrl-T stay.
    '^[[:space:]]*\[[[:space:]]+-f[[:space:]]+~/\.fzf\.zsh[[:space:]]+\][[:space:]]*&&[[:space:]]*(\.|source)[[:space:]]+~/\.fzf\.zsh[[:space:]]*$'
)
if [[ -n "$PRESERVED_CONTENT" ]]; then
    for pat in "${OBSOLETE_PATTERNS[@]}"; do
        removed=$(printf '%s\n' "$PRESERVED_CONTENT" | grep -E "$pat")
        if [[ -n "$removed" ]]; then
            while IFS= read -r line; do
                echo "   🧹 Removing obsolete line: $line"
            done <<< "$removed"
            PRESERVED_CONTENT=$(printf '%s\n' "$PRESERVED_CONTENT" | grep -vE "$pat")
        fi
    done
    # Collapse any run of blank lines left behind down to a single blank line
    PRESERVED_CONTENT=$(printf '%s\n' "$PRESERVED_CONTENT" | cat -s)
fi

# ----------------------------------------------------------------------------
# Report anything in the CURRENT .zshrc that will NOT survive this install.
#
# Only content below "# PRESERVE BELOW" is carried forward. Anything hand-added
# ABOVE that marker is replaced by the shipped .zshrc. On 2026-09-11 that
# silently removed 29 lines from the Mac Studio, including an ssh() guard whose
# own comment read "Do not remove this guard" - it suppresses an iTerm2 escape
# sequence that had already caused three wrong answers in automated work.
#
# A backup is taken either way, so nothing was unrecoverable. But nothing SAID
# it was happening. Silent removal is the bug, not the removal.
# ----------------------------------------------------------------------------
if [[ -f ~/.zshrc ]]; then
    _dropped=$(comm -23 \
        <(sed 's/^[[:space:]]*//' ~/.zshrc | grep -vE '^[[:space:]]*$' | sort -u) \
        <({ cat home/.zshrc; printf '%s\n' "$PRESERVED_CONTENT"; } | sed 's/^[[:space:]]*//' | grep -vE '^[[:space:]]*$' | sort -u))
    if [[ -n "$_dropped" ]]; then
        _dropcount=$(printf '%s\n' "$_dropped" | grep -c .)
        _droplog=~/.zshrc.dropped.$(date +%Y%m%d-%H%M%S)
        printf '%s\n' "$_dropped" > "$_droplog"
        echo ""
        echo "⚠️  $_dropcount line(s) in your current ~/.zshrc will NOT survive this install:"
        printf '%s\n' "$_dropped" | head -12 | sed 's/^/      /'
        [[ $_dropcount -gt 12 ]] && echo "      ... and $((_dropcount - 12)) more"
        echo ""
        echo "   📄 Full list: $_droplog"
        echo "   💡 To keep any of these PERMANENTLY, move them to ~/.zshrc_local"
        echo "      (never overwritten by this installer), or put them below the"
        echo "      '# PRESERVE BELOW' marker in ~/.zshrc."
        echo ""
    fi
fi

cp home/.zshrc ~/

# -- ~/.zshenv: add ONE marked block (awsid + ghid for non-interactive zsh).
# -- The file often already holds Mark's own lines, so never replace it: swap
# -- the block between the markers if present, else append it. Backup first.
if [[ -f home/zshenv.block ]]; then
  _zenv_begin='## >>> hubers-devtools identity'
  _zenv_end='## <<< hubers-devtools identity <<<'
  [[ -f ~/.zshenv ]] || : > ~/.zshenv
  if grep -qF "$_zenv_begin" ~/.zshenv; then
    _zenv_new=$(awk -v b="$_zenv_begin" -v e="$_zenv_end" -v blk=home/zshenv.block '
      index($0, b) == 1 { while ((getline l < blk) > 0) print l; skip = 1; next }
      skip && index($0, e) == 1 { skip = 0; next }
      !skip { print }' ~/.zshenv)
  else
    _zenv_new="$(cat ~/.zshenv)"
    [[ -n "$_zenv_new" ]] && _zenv_new+=$'\n'
    _zenv_new+="$(cat home/zshenv.block)"
  fi
  if [[ "$_zenv_new" != "$(cat ~/.zshenv)" ]]; then
    if [[ -s ~/.zshenv ]]; then
      cp ~/.zshenv ~/.zshenv.backup.$(date +%Y%m%d-%H%M%S)
      echo "   📦 Backed up existing ~/.zshenv"
    fi
    print -r -- "$_zenv_new" > ~/.zshenv
    echo "   ✅ ~/.zshenv: devtools identity block installed (awsid, ghid)"
  else
    echo "   ✓ ~/.zshenv: devtools identity block already current"
  fi
  unset _zenv_begin _zenv_end _zenv_new
fi

# tmux config (for tat, tstudio and rclaude. tmux is opt-in: no tab starts it
# by itself - see _devtools_tmux-persist.zsh)
if [ -f home/.tmux.conf ]; then
  if [ -f ~/.tmux.conf ] && ! cmp -s home/.tmux.conf ~/.tmux.conf; then
    cp ~/.tmux.conf ~/.tmux.conf.backup.$(date +%Y%m%d-%H%M%S)
    echo "   📦 Backed up existing ~/.tmux.conf"
  fi
  cp home/.tmux.conf ~/
  echo "   ✅ Installed ~/.tmux.conf"
fi

# Append preserved content back
if [[ -n "$PRESERVED_CONTENT" ]]; then
    echo "$PRESERVED_CONTENT" >> ~/.zshrc
    echo "   ✅ Preserved content restored to .zshrc"
fi

# Sync modular config files (only _devtools_* managed files)
echo "🔧 Installing modular configs..."
for dir in aliases.d functions.d path.d extensions.d; do
  if [[ -d "home/.zsh/$dir" ]]; then
    for f in home/.zsh/$dir/_devtools_*.zsh; do
      [[ -f "$f" ]] && cp "$f" ~/.zsh/$dir/
    done
  fi
done
cp home/.zsh/*.zsh ~/.zsh/
cp home/.zsh/_kubectl_static ~/.zsh/

# Copy toolkit modules
if [[ -d "home/.zsh/github-toolkit.d" ]]; then
  mkdir -p ~/.zsh/github-toolkit.d
  cp home/.zsh/github-toolkit.d/*.zsh ~/.zsh/github-toolkit.d/
fi

cp home/.zsh/previews/*.zsh ~/.zsh/previews/

# Copy documentation (remove old first to avoid nesting)
echo "📚 Installing documentation..."
rm -rf ~/.zsh/docs
cp -r docs ~/.zsh/docs
echo "   Documentation installed to: ~/.zsh/docs/"

# Keep starship.toml in case user wants to switch later
if [ -f home/.zsh/starship.toml ]; then
  cp home/.zsh/starship.toml ~/.zsh/
fi

# -- Install manifest: which commit was installed and a hash of every managed
# -- file as it landed. `devsetup verify` compares it against ~/.zsh so an
# -- edit-in-place, or Unison pushing an older copy from the other Mac, shows
# -- up instead of staying invisible. Machine-local: Unison ignores it.
echo "📝 Writing install manifest..."
MANIFEST=~/.zsh/.devtools-manifest
{
  echo "# devtools install manifest. Check with: devsetup verify"
  echo "commit $(git -C "$FRAMEWORK_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo "installed $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  ( cd ~/.zsh && for f in *.zsh aliases.d/_devtools_*.zsh functions.d/_devtools_*.zsh path.d/_devtools_*.zsh extensions.d/_devtools_*.zsh github-toolkit.d/*.zsh previews/*.zsh; do
      [[ -f "$f" ]] && shasum -a 256 "$f"
    done )
} > "$MANIFEST"
echo "   $(grep -c '^[0-9a-f]\{64\}' "$MANIFEST") managed files recorded in $MANIFEST"

# ============================================================================
# Create personal customizations file if it doesn't exist
# ============================================================================
echo "🎨 Checking for personal customizations file..."
if [ ! -f ~/.zshrc_local ]; then
  echo "   Creating ~/.zshrc_local (your personal customizations)"
  cp home/.zshrc_local.template ~/.zshrc_local
  echo "   ✅ Created ~/.zshrc_local with helpful template"
  echo "   📝 This file will NEVER be overwritten by the installer"
  echo "   📝 Add your custom aliases, functions, and configs there!"
else
  echo "   ✅ ~/.zshrc_local exists (preserving your customizations)"
  echo "   📝 Your personal customizations are safe and untouched!"
fi

# ============================================================================
# awsid handles: ~/.zsh/local/ is PRIVATE (real account numbers, profile names)
# and never managed. Create the dir and a commented template once; never touch
# an existing handles file. Idempotent: a second run changes nothing.
# ============================================================================
echo "🔑 Checking awsid handles file..."
mkdir -p ~/.zsh/local
if [ ! -f ~/.zsh/local/aws-handles.zsh ]; then
  cp home/.zsh/local/aws-handles.zsh.template ~/.zsh/local/aws-handles.zsh
  echo "   ✅ Created ~/.zsh/local/aws-handles.zsh (template, no handles yet)"
  echo "   📝 Add one awsid_handle row per account, then: awsid check"
else
  echo "   ✅ ~/.zsh/local/aws-handles.zsh exists (never overwritten)"
fi

# ============================================================================
# Update favorites with new sections (merge, don't overwrite)
# ============================================================================
echo "📋 Checking favorites for new sections..."
FAVORITES_FILE="${HOME}/.zsh/my-favorites.txt"

if [ -f "$FAVORITES_FILE" ]; then
  # Extract the default template from favorites.zsh (between FAVEOF markers)
  TEMPLATE_SECTIONS=$(sed -n "/cat > \"\$FAVORITES_FILE\" << 'FAVEOF'/,/^FAVEOF$/p" home/.zsh/favorites.zsh | grep "^#= " | sed 's/^#= //')
  USER_SECTIONS=$(grep "^#= " "$FAVORITES_FILE" | sed 's/^#= //')

  # Find sections in template that aren't in user's file
  NEW_SECTIONS=""
  while IFS= read -r section; do
    if ! echo "$USER_SECTIONS" | grep -q "^${section}$"; then
      NEW_SECTIONS="${NEW_SECTIONS}${section}\n"
    fi
  done <<< "$TEMPLATE_SECTIONS"

  if [ -n "$NEW_SECTIONS" ]; then
    echo "   🆕 New sections available: $(echo -e "$NEW_SECTIONS" | tr '\n' ' ')"

    # Extract and append each new section from favorites.zsh template
    while IFS= read -r section; do
      [ -z "$section" ] && continue
      # Extract section content from template
      SECTION_CONTENT=$(sed -n "/cat > \"\$FAVORITES_FILE\" << 'FAVEOF'/,/^FAVEOF$/p" home/.zsh/favorites.zsh | \
        sed -n "/^#= ${section}$/,/^#$/p")
      if [ -n "$SECTION_CONTENT" ]; then
        echo "$SECTION_CONTENT" >> "$FAVORITES_FILE"
        echo "   ✅ Added: $section"
      fi
    done <<< "$(echo -e "$NEW_SECTIONS")"
  else
    echo "   ✅ Favorites up to date"
  fi
else
  echo "   📝 Favorites will be created on first shell load"
fi

echo ""
echo "✅ Core files installed!"
echo ""

# ============================================================================
# devsetup is now auto-detected by .zshrc!
# ============================================================================
echo "🔧 Checking devsetup command..."

if [ -f "$FRAMEWORK_DIR/bin/devsetup" ]; then
    echo "   ✅ devsetup found at $FRAMEWORK_DIR/bin/"
    echo "   💡 Your .zshrc will auto-detect this location"
else
    echo "   ⚠️  devsetup not found at $FRAMEWORK_DIR/bin/"
    echo "   Run bootstrap.sh first if you haven't"
fi

echo ""

# ============================================================================
# Check for Powerlevel10k
# ============================================================================
echo "🔍 Checking for Powerlevel10k..."
if [ -f /opt/homebrew/share/powerlevel10k/powerlevel10k.zsh-theme ] || \
   [ -f /usr/local/share/powerlevel10k/powerlevel10k.zsh-theme ] || \
   [ -f ~/powerlevel10k/powerlevel10k.zsh-theme ] || \
   [ -f ~/.oh-my-zsh/custom/themes/powerlevel10k/powerlevel10k.zsh-theme ]; then
  echo "✅ Powerlevel10k found!"
else
  echo "⚠️  Powerlevel10k NOT found!"
  echo ""
  echo "Install now? (recommended)"
  echo ""
  
  if command -v brew &>/dev/null; then
    echo "Option 1: Install via Homebrew (recommended)"
    echo "  brew install powerlevel10k"
    echo ""
    if [[ "${DEVTOOLS_YES:-0}" == "1" ]]; then
      echo "Install via Homebrew now? (y/n) y  (--yes)"; REPLY=y
    else
      echo -n "Install via Homebrew now? (y/n) "
      read -k 1 REPLY
      echo ""
    fi
    if [[ $REPLY =~ ^[Yy]$ ]]; then
      brew install powerlevel10k
      echo "✅ Powerlevel10k installed via Homebrew!"
    fi
  else
    echo "Option 2: Install manually"
    echo "  git clone --depth=1 https://github.com/romkatv/powerlevel10k.git ~/powerlevel10k"
    echo ""
    if [[ "${DEVTOOLS_YES:-0}" == "1" ]]; then
      echo "Install manually now? (y/n) y  (--yes)"; REPLY=y
    else
      echo -n "Install manually now? (y/n) "
      read -k 1 REPLY
      echo ""
    fi
    if [[ $REPLY =~ ^[Yy]$ ]]; then
      git clone --depth=1 https://github.com/romkatv/powerlevel10k.git ~/powerlevel10k
      echo "✅ Powerlevel10k installed manually!"
    fi
  fi
fi

echo ""
echo "══════════════════════════════════════════════════════════════"
echo "✅ Installation Complete!"
echo "══════════════════════════════════════════════════════════════"
echo ""
echo "Next steps:"
echo ""
echo "  1. Reload your shell:"
echo "     source ~/.zshrc"
echo ""
echo "  2. Configure Powerlevel10k (first time):"
echo "     p10k configure"
echo "     → Say YES to transient prompt!"
echo ""
echo "  3. Check your tools:"
echo "     devsetup check"
echo ""
echo "  4. Customize your startup display:"
echo "     favedit"
echo ""
echo "  5. Add your personal customizations:"
echo "     vim ~/.zshrc_local"
echo "     (This file is NEVER overwritten by reinstalls)"
echo ""
echo "  6. Name your AWS accounts for awsid (read-only by default):"
echo "     vim ~/.zsh/local/aws-handles.zsh   then   awsid check"
echo "     (private, never overwritten; profiles live in ~/.aws/config)"
echo ""
echo "📚 Documentation: ~/.zsh/docs/"
echo "🔧 Tool config:   $FRAMEWORK_DIR/config/tools.yaml"
echo "⚙️  Personal:     ~/.zshrc_local (your custom aliases/functions)"
echo ""
echo "🎉 Enjoy your legendary terminal!"
echo ""
