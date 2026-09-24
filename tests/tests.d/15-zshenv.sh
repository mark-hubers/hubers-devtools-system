#!/bin/zsh
# ============================================================================
# zshenv Tests — awsid + ghid reach NON-interactive zsh (ssh <mac> 'cmd')
# ============================================================================
## .zshenv runs for EVERY zsh: scripts, `ssh host cmd`, scp. So the block must
## (1) make awsid and ghid real functions without -i, (2) print 0 bytes, since
## scp/rsync die on any output from the remote shell, and (3) leave inherited
## env alone, or a script run as AWS_PROFILE=x would silently become someone
## else. Every case runs under a throwaway HOME built from the REPO files, so
## the real ~/.zshenv is never read or written here.

test_zshenv() {
    step "zshenv (awsid + ghid for non-interactive zsh)"

    local home_src="$DEVTOOLS_DIR/terminal-config/home"
    local blk="$home_src/zshenv.block"

    if [[ -f "$blk" ]] && zsh -n "$blk" > /dev/null 2>&1; then
        pass_test "zshenv.block exists and passes zsh -n"
    else
        fail_test "zshenv.block missing or fails zsh -n"
        return
    fi

    ## --- throwaway HOME: repo copies of the two toolkits + the block as .zshenv ---
    local T
    T=$(mktemp -d)
    mkdir -p "$T/.zsh"
    cp "$home_src/.zsh/aws-identity.zsh" "$home_src/.zsh/github-cli-toolkit.zsh" "$T/.zsh/"
    cp -R "$home_src/.zsh/github-toolkit.d" "$T/.zsh/"
    cp "$blk" "$T/.zshenv"

    local kinds
    kinds=$(HOME="$T" zsh -c 'whence -w awsid ghid' 2>&1)
    if [[ "$kinds" == $'awsid: function\nghid: function' ]]; then
        pass_test "non-interactive zsh -c sees awsid and ghid as functions"
    else
        fail_test "non-interactive zsh -c: expected both functions, got: ${kinds//$'\n'/ | }"
    fi

    local out
    out=$(HOME="$T" zsh -c true 2>&1)
    if [[ -z "$out" ]]; then
        pass_test "zsh -c true prints exactly 0 bytes (scp/rsync safe)"
    else
        fail_test "zsh -c true printed ${#out} bytes: scp/rsync to this Mac would break"
    fi

    ## --- 2026-09-24: an inherited profile unknown on this host printed
    ## --- "✗ Unknown profile" on stdout at load (03-profiles.zsh startup sync) ---
    out=$(GH_ACTIVE_PROFILE=no-such-profile GH_DEFAULT_PROFILE=also-missing HOME="$T" zsh -c true 2>&1)
    if [[ -z "$out" ]]; then
        pass_test "unknown inherited/default gh profile loads silently (0 bytes)"
    else
        fail_test "unknown gh profile printed at load: '${out}'"
    fi

    ## --- planted fault: prove the 0-byte check above can actually fail ---
    local F
    F=$(mktemp -d)
    cp -R "$T/.zsh" "$F/"
    { cat "$blk"; echo 'echo planted-leak'; } > "$F/.zshenv"
    out=$(HOME="$F" zsh -c true 2>&1)
    if [[ "$out" == "planted-leak" ]]; then
        pass_test "planted echo in .zshenv is caught by the 0-byte check"
    else
        fail_test "planted echo NOT seen (got '${out}'): the 0-byte check is blind"
    fi
    rm -rf "$F"

    ## --- inherited env must survive loading ---
    local envs
    envs=$(AWS_PROFILE=planted-p GH_CONFIG_DIR=/planted/gh HOME="$T" \
           zsh -c 'print -r -- "$AWS_PROFILE $GH_CONFIG_DIR"' 2>&1)
    if [[ "$envs" == "planted-p /planted/gh" ]]; then
        pass_test "inherited AWS_PROFILE and GH_CONFIG_DIR are untouched by .zshenv"
    else
        fail_test "inherited env changed by .zshenv: got '$envs'"
    fi

    ## --- `ghadmin zsh -c ...` exports a full gh profile context; a child zsh
    ## --- loading .zshenv must keep it, even for a profile this HOME never defined ---
    envs=$(GH_ACTIVE_PROFILE=only-in-parent GH_PROFILE_MODE=admin GH_PROFILE_ORG=o1 HOME="$T" \
           zsh -c 'print -r -- "$GH_ACTIVE_PROFILE $GH_PROFILE_MODE $GH_PROFILE_ORG"' 2>&1)
    if [[ "$envs" == "only-in-parent admin o1" ]]; then
        pass_test "inherited gh profile context (ghadmin) survives a child zsh"
    else
        fail_test "inherited gh profile context changed by .zshenv: got '$envs'"
    fi

    ## --- ~/.asdf/shims (where aws lives) appended at the END, once, even nested ---
    mkdir -p "$T/.asdf/shims"
    local pth
    pth=$(env -i HOME="$T" PATH=/usr/bin:/bin zsh -c 'zsh -c "print -r -- \$PATH"' 2>&1)
    if [[ "$pth" == "/usr/bin:/bin:$T/.asdf/shims" ]]; then
        pass_test "asdf shims appended to the end of PATH once (nested zsh adds no duplicate)"
    else
        fail_test "asdf shims PATH wrong: got '$pth'"
    fi

    ## --- no chpwd/precmd hook registered just by loading (ghid auto is opt-in) ---
    local hooks
    hooks=$(HOME="$T" zsh -c 'print -r -- "${#chpwd_functions}${#precmd_functions}"' 2>&1)
    if [[ "$hooks" == "00" ]]; then
        pass_test "loading from .zshenv registers no chpwd/precmd hook"
    else
        fail_test "loading from .zshenv registered hooks (chpwd,precmd counts: $hooks)"
    fi
    rm -rf "$T"

    ## --- installer: marker-bounded, backs up, never copies over ~/.zshenv ---
    local inst="$DEVTOOLS_DIR/terminal-config/INSTALL.sh"
    if grep -q 'home/zshenv.block' "$inst" \
       && grep -q 'grep -qF "$_zenv_begin" ~/.zshenv' "$inst" \
       && grep -q 'cp ~/.zshenv ~/.zshenv.backup' "$inst" \
       && ! grep -qE 'cp [^ ]*zshenv[^ ]* +~/\.zshenv([[:space:]]|$)' "$inst"; then
        pass_test "INSTALL.sh swaps/appends a marked block, backs up, never replaces ~/.zshenv"
    else
        fail_test "INSTALL.sh zshenv step missing, unguarded, or copies over ~/.zshenv"
    fi

    ## --- .zshrc must not load the two toolkits a second time ---
    local rc="$home_src/.zshrc"
    if grep -qF '(( $+functions[awsid] )) ||' "$rc" && grep -qF '(( $+functions[ghid] ))  ||' "$rc"; then
        pass_test ".zshrc skips awsid/ghid when .zshenv already loaded them"
    else
        fail_test ".zshrc loads awsid/ghid unguarded (double load in interactive shells)"
    fi
}
