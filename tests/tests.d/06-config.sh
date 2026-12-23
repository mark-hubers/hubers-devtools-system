#!/bin/zsh
# ============================================================================
# Configuration Preservation Tests
# ============================================================================

test_config() {
    step "Configuration & Preservation"

    # ~/.zshrc_local should exist (personal customizations)
    if [[ -f "$HOME/.zshrc_local" ]]; then
        pass_test "~/.zshrc_local exists (personal customizations preserved)"

        if [[ -s "$HOME/.zshrc_local" ]]; then
            local line_count=$(wc -l < "$HOME/.zshrc_local" | tr -d ' ')
            info "~/.zshrc_local has $line_count lines of customizations"
        else
            info "~/.zshrc_local is empty (no customizations yet)"
        fi
    else
        skip_test "~/.zshrc_local not created yet"
    fi

    # Main .zshrc should source personal file
    assert_line_in_file "$HOME/.zshrc" "zshrc_local" ".zshrc sources personal customizations"

    # Check .zshrc has devtools header
    assert_line_in_file "$HOME/.zshrc" "Ultimate Developer" ".zshrc has devtools header"

    # Oh-My-Zsh installed
    assert_dir_exists "$HOME/.oh-my-zsh" "Oh-My-Zsh installed"

    # Powerlevel10k config
    if [[ -f "$HOME/.p10k.zsh" ]]; then
        pass_test "Powerlevel10k configured (~/.p10k.zsh)"
    else
        skip_test "Powerlevel10k not configured (run: p10k configure)"
    fi

    # .zsh directory structure
    assert_dir_exists "$HOME/.zsh" "~/.zsh directory exists"

    # Key toolkit files
    local toolkit_files=(
        "favorites.zsh"
        "bookmarks.zsh"
        "network-toolkit.zsh"
    )

    for file in "${toolkit_files[@]}"; do
        if [[ -f "$HOME/.zsh/$file" ]]; then
            pass_test "Toolkit loaded: $file"
        else
            fail_test "Missing toolkit: $file"
        fi
    done

    # GitHub CLI toolkit (if gh installed)
    if has_command gh; then
        assert_file_exists "$HOME/.zsh/github-cli-toolkit.zsh" "GitHub CLI toolkit loaded"
    fi

    # -- The Tab key must reach fzf-tab (the pick menu with a selected line).
    # -- 2026-12-23: fzf's installer had appended `source ~/.fzf.zsh` below the
    # -- PRESERVE marker. That loaded fzf's shell integration a second time,
    # -- after fzf-tab, and took Tab back: `bm go gh<Tab>` showed a plain list
    # -- and the arrow keys selected nothing. Nothing failed, so nothing told us.
    if [[ -d "$HOME/.oh-my-zsh/custom/plugins/fzf-tab" ]] && has_command fzf; then
        local tab_bound planted
        # -- match anywhere on the line: iTerm2's shell integration prints
        # -- escape sequences with no newline in front of the first output
        tab_bound=$(zsh -ic 'print -r -- "TABKEY=$(bindkey "^I")"' 2>/dev/null | grep -a -o 'TABKEY=.*' | tail -1)
        if [[ "$tab_bound" == *fzf-tab-complete* ]]; then
            pass_test "Tab is bound to fzf-tab-complete in an interactive shell"
        else
            fail_test "Tab is not bound to fzf-tab-complete (got: ${tab_bound:-nothing}). Something loads fzf's shell integration after fzf-tab; look below '# PRESERVE BELOW' in ~/.zshrc"
        fi

        # -- planted fault: load fzf's integration once more, as the stray
        # -- line did, and make sure this check would have seen it
        planted=$(zsh -ic 'source <(fzf --zsh) 2>/dev/null; print -r -- "TABKEY=$(bindkey "^I")"' 2>/dev/null | grep -a -o 'TABKEY=.*' | tail -1)
        if [[ -n "$planted" && "$planted" != *fzf-tab-complete* ]]; then
            pass_test "planted fault: a second load of fzf's integration is caught"
        else
            fail_test "planted fault NOT caught: Tab still reads '${planted:-nothing}' after a second fzf load, so the check above proves nothing"
        fi

        if grep -qE '^[[:space:]]*\[[[:space:]]+-f[[:space:]]+~/\.fzf\.zsh' "$HOME/.zshrc"; then
            fail_test "~/.zshrc sources ~/.fzf.zsh again. Run terminal-config/INSTALL.sh --yes to drop the line"
        else
            pass_test "~/.zshrc does not load ~/.fzf.zsh a second time"
        fi
    else
        skip_test "fzf-tab or fzf not installed: Tab binding not checked"
    fi
}
