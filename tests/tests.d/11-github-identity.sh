#!/bin/zsh
# ============================================================================
# GitHub Identity Isolation Tests (ghid)
# ============================================================================
# Verifies per-session identity isolation via GH_CONFIG_DIR:
#   - name validation / path-traversal guard
#   - binding sets GH_CONFIG_DIR + GH_ACTIVE_IDENTITY, creates dir 700
#   - current-identity derivation (under GH_ID_HOME vs external)
#   - .gh-id marker discovery + chpwd autodetect
#   - account parsing (mocked gh)
#   - import flow (mocked gh auth token / login)
#   - SIMULTANEOUS isolation: two separate shells hold different identities
# ============================================================================

test_github_identity() {
    step "GitHub Identity Isolation (ghid)"

    local source_toolkit_file="$DEVTOOLS_DIR/terminal-config/home/.zsh/github-cli-toolkit.zsh"

    if [[ ! -f "$source_toolkit_file" ]]; then
        fail_test "Toolkit source file missing (cannot test ghid)"
        return
    fi

    ## --- Module loads and ghid functions exist ---
    if zsh -c "source \"$source_toolkit_file\"; typeset -f ghid _gh_id_use_quiet _gh_id_valid_name _gh_id_current_name _gh_id_account_in_dir _gh_id_find_marker _gh_id_chpwd_hook _gh_id_prompt_info > /dev/null"; then
        pass_test "ghid functions exist after load"
    else
        fail_test "ghid functions missing after load"
    fi

    ## --- Name validation / path-traversal guard ---
    if zsh -c "
        source \"$source_toolkit_file\"
        _gh_id_valid_name 'personal'    || exit 1
        _gh_id_valid_name 'work-admin'  || exit 1
        _gh_id_valid_name 'a.b_c-1'     || exit 1
        _gh_id_valid_name ''            && exit 1
        _gh_id_valid_name '../etc'      && exit 1
        _gh_id_valid_name 'a/b'         && exit 1
        _gh_id_valid_name '/abs'        && exit 1
        _gh_id_valid_name 'has space'   && exit 1
        _gh_id_valid_name 'semi;colon'  && exit 1
        ## Adversarial inputs (cursor finding 9/10): single dot, newline, glob, unicode
        _gh_id_valid_name '.'           && exit 1
        _gh_id_valid_name \$'work\n'     && exit 1
        _gh_id_valid_name \$'a\nb'       && exit 1
        _gh_id_valid_name 'a*b'         && exit 1
        _gh_id_valid_name 'a?b'         && exit 1
        _gh_id_valid_name 'café'        && exit 1
        _gh_id_valid_name '.hidden'     || exit 1   ## leading dot (not bare '.') is allowed
        _gh_id_valid_name '--help'      && exit 1   ## a flag, not a name (2026-12-02)
        _gh_id_valid_name '-x'          && exit 1
        _gh_id_valid_name 'a-b'         || exit 1   ## an inner dash is still fine
        exit 0
    "; then
        pass_test "ghid name validation rejects dot/newline/glob/unicode, accepts safe names"
    else
        fail_test "ghid name validation failed"
    fi

    ## --- Binding sets env + creates dir with 700 perms ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        _gh_id_use_quiet 'personal' || exit 1
        [[ \"\$GH_CONFIG_DIR\" == \"\$GH_ID_HOME/personal\" ]] || exit 1
        [[ \"\$GH_ACTIVE_IDENTITY\" == 'personal' ]] || exit 1
        [[ -d \"\$GH_CONFIG_DIR\" ]] || exit 1
        perms=\$(stat -f '%Lp' \"\$GH_CONFIG_DIR\" 2>/dev/null || stat -c '%a' \"\$GH_CONFIG_DIR\" 2>/dev/null)
        [[ \"\$perms\" == '700' ]] || exit 1
        rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    "; then
        pass_test "ghid use creates isolated config dir (700) and exports binding"
    else
        fail_test "ghid use binding/dir-creation failed"
    fi

    ## --- current-name derivation: under GH_ID_HOME vs external ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME='/tmp/ghid-test-home'
        export GH_CONFIG_DIR='/tmp/ghid-test-home/work'
        [[ \"\$(_gh_id_current_name)\" == 'work' ]] || exit 1
        export GH_CONFIG_DIR='/somewhere/else'
        [[ -z \"\$(_gh_id_current_name)\" ]] || exit 1
        unset GH_CONFIG_DIR
        [[ -z \"\$(_gh_id_current_name)\" ]] || exit 1
        exit 0
    "; then
        pass_test "ghid current-name derives from GH_ID_HOME, empty for external/unbound"
    else
        fail_test "ghid current-name derivation failed"
    fi

    ## --- ghid which + ghid clear ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        gh() { return 0; }   ## stub: avoid real auth status calls
        _gh_id_use_quiet 'work' || exit 1
        [[ \"\$(ghid which)\" == 'work' ]] || exit 1
        ghid clear > /dev/null
        [[ -z \"\$GH_CONFIG_DIR\" ]] || exit 1
        [[ -z \"\$GH_ACTIVE_IDENTITY\" ]] || exit 1
        [[ -z \"\$(ghid which)\" ]] || exit 1
        rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    "; then
        pass_test "ghid which prints binding; ghid clear unbinds"
    else
        fail_test "ghid which/clear failed"
    fi

    ## --- .gh-id marker discovery (walks up) + chpwd autodetect (existing id) ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        mkdir -p \"\$GH_ID_HOME/myid\"   ## identity must already exist to auto-bind
        root=\"\$(mktemp -d)\"
        mkdir -p \"\$root/repo/sub/deep\"
        echo 'myid' > \"\$root/repo/.gh-id\"
        cd \"\$root/repo/sub/deep\"
        [[ \"\$(_gh_id_find_marker)\" == 'myid' ]] || exit 1
        gh() { return 0; }
        _gh_id_chpwd_hook > /dev/null
        [[ \"\$GH_ACTIVE_IDENTITY\" == 'myid' ]] || exit 1
        [[ \"\$GH_CONFIG_DIR\" == \"\$GH_ID_HOME/myid\" ]] || exit 1
        rm -rf \"\$root\" \"\${GH_ID_HOME:h}\"
        exit 0
    "; then
        pass_test ".gh-id marker discovery + chpwd autodetect bind identity"
    else
        fail_test ".gh-id marker/autodetect failed"
    fi

    ## --- autodetect refuses to MATERIALIZE an unknown identity from a repo file ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        mkdir -p \"\$GH_ID_HOME\"
        root=\"\$(mktemp -d)\"
        echo 'attacker-supplied' > \"\$root/.gh-id\"
        cd \"\$root\"
        unset GH_CONFIG_DIR GH_ACTIVE_IDENTITY 2>/dev/null
        _gh_id_chpwd_hook > /dev/null 2>&1
        ## Must NOT bind, and must NOT create the identity dir
        [[ -z \"\${GH_ACTIVE_IDENTITY:-}\" ]] || exit 1
        [[ ! -d \"\$GH_ID_HOME/attacker-supplied\" ]] || exit 1
        rm -rf \"\$root\" \"\${GH_ID_HOME:h}\"
        exit 0
    "; then
        pass_test "autodetect refuses to create an unknown identity from a repo .gh-id"
    else
        fail_test "autodetect materialized an unknown identity (security regression)"
    fi

    ## --- .gh-id ignores comments/blank lines ---
    if zsh -c "
        source \"$source_toolkit_file\"
        root=\"\$(mktemp -d)\"
        printf '# a comment\n\n   realid\n' > \"\$root/.gh-id\"
        cd \"\$root\"
        [[ \"\$(_gh_id_find_marker)\" == 'realid' ]] || exit 1
        rm -rf \"\$root\"
        exit 0
    "; then
        pass_test ".gh-id marker skips comments and blank lines"
    else
        fail_test ".gh-id comment/blank handling failed"
    fi

    ## --- account parsing from a config dir (mocked gh auth status) ---
    if zsh -c "
        source \"$source_toolkit_file\"
        gh() {
            ## Emulate: account name encoded by the config dir we were given
            local acct=\"acct-for-\${GH_CONFIG_DIR:t}\"
            echo \"github.com\"
            echo \"  ✓ Logged in to github.com account \$acct (keyring)\"
            echo \"  - Active account: true\"
        }
        d=\"\$(mktemp -d)/personal\"; mkdir -p \"\$d\"
        out=\$(_gh_id_account_in_dir \"\$d\")
        [[ \"\$out\" == 'acct-for-personal' ]] || exit 1
        rm -rf \"\${d:h}\"
        exit 0
    " 2>/dev/null; then
        pass_test "_gh_id_account_in_dir parses active account from config dir"
    else
        fail_test "_gh_id_account_in_dir parsing failed"
    fi

    ## --- import seeds identity from a global token (mocked gh) ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        ## The login runs in a subshell against a staging dir (2026-12-22), so
        ## the mock acts like real gh: it writes hosts.yml into GH_CONFIG_DIR.
        gh() {
            case \"\$1 \$2\" in
                'auth token') echo 'FAKE-TEST-TOKEN-not-real'; return 0 ;;
                'auth login') cat > /dev/null; echo login-ok > \"\$GH_CONFIG_DIR/hosts.yml\"; return 0 ;;
                'auth status')
                    echo '  ✓ Logged in to github.com account imported-acct (keyring)'
                    echo '  - Active account: true' ;;
            esac
        }
        ghid import seeded > /dev/null 2>&1 || exit 1
        [[ \"\$(cat \"\$GH_ID_HOME/seeded/hosts.yml\")\" == login-ok ]] || exit 2   ## committed into place
        [[ \"\$GH_ACTIVE_IDENTITY\" == 'seeded' ]] || exit 3
        [[ -z \"\$(ls -A \"\$GH_ID_HOME\" | grep '^\\.')\" ]] || exit 4                ## no staging dir left
        rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    "; then
        pass_test "ghid import seeds identity from global token (no browser)"
    else
        fail_test "ghid import flow failed"
    fi

    ## --- import rejects when no token available ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        gh() { return 1; }   ## no token
        ghid import nope > /dev/null 2>&1 && exit 1
        rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    "; then
        pass_test "ghid import fails cleanly when no global token exists"
    else
        fail_test "ghid import no-token error path failed"
    fi

    ## --- nounset safety: ghid must not blow up under set -u (scripts/CI) ---
    if zsh -c "
        set -u
        source \"$source_toolkit_file\"
        unset GH_CONFIG_DIR 2>/dev/null
        gh() { return 0; }
        ghid show  > /dev/null || exit 1
        ghid which > /dev/null || exit 1
        _gh_id_current_name > /dev/null || exit 1
        _gh_id_prompt_info  > /dev/null || exit 1
        ## Arg-taking subcommands must reach their usage check, not crash (finding 4)
        ghid use    > /dev/null 2>&1; [[ \$? -eq 1 ]] || exit 1
        ghid login  > /dev/null 2>&1; [[ \$? -eq 1 ]] || exit 1
        ghid import > /dev/null 2>&1; [[ \$? -eq 1 ]] || exit 1
        exit 0
    " 2>/dev/null; then
        pass_test "ghid is nounset-safe incl. no-arg use/login/import (set -u)"
    else
        fail_test "ghid breaks under set -u (unset var or missing positional)"
    fi

    ## --- import reads the GLOBAL token, not the currently-bound one (finding 3) ---
    ## If the shell is already bound to identity A, 'ghid import B' must seed B
    ## from the GLOBAL gh token — never copy A's token. We assert the token read
    ## happened with GH_CONFIG_DIR unset (global), not A's dir.
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        seen_cfg_file=\"\$(mktemp)\"
        gh() {
            case \"\$1 \$2\" in
                'auth token')
                    ## Record what GH_CONFIG_DIR was visible when the token was read
                    echo \"cfg=[\${GH_CONFIG_DIR:-UNSET}]\" >> \"\$seen_cfg_file\"
                    echo 'FAKE-GLOBAL-TOKEN-not-real'; return 0 ;;
                'auth login') cat > /dev/null; return 0 ;;
                'auth status')
                    echo '  ✓ Logged in to github.com account global-acct (keyring)'
                    echo '  - Active account: true' ;;
            esac
        }
        _gh_id_use_quiet alpha || exit 1          ## shell is now BOUND to alpha
        bound_dir=\"\$GH_CONFIG_DIR\"
        ghid import beta > /dev/null 2>&1 || exit 1
        ## The token read must NOT have seen alpha's config dir
        grep -q \"\$bound_dir\" \"\$seen_cfg_file\" && exit 1
        grep -q 'cfg=\[UNSET\]' \"\$seen_cfg_file\" || exit 1
        rm -f \"\$seen_cfg_file\"; rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    " 2>/dev/null; then
        pass_test "ghid import reads GLOBAL token even when shell is already bound (no bleed)"
    else
        fail_test "ghid import bled the bound identity's token into the new identity"
    fi

    ## --- regression: `ghid use` must return 0 (rc=1 quirk broke && chains) ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        mkdir -p \"\$GH_ID_HOME/work\"   ## use binds, never creates (2026-12-22)
        gh() { return 0; }
        ghid use work > /dev/null 2>&1 || exit 1          ## routing OFF → rc 0
        ghid push on  > /dev/null 2>&1
        ghid use work > /dev/null 2>&1 || exit 1          ## routing ON  → rc 0
        ## also verify it works as the FIRST link of an && chain (the real bug)
        ghid use work > /dev/null 2>&1 && echo chained > /dev/null || exit 1
        rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    "; then
        pass_test "ghid use returns 0 (does not abort && chains)"
    else
        fail_test "ghid use returned non-zero (the rc=1 regression is back)"
    fi

    ## --- ghid login --scopes passes the scope through to gh auth login ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        capture=\"\$(mktemp)\"
        gh() { echo \"\$*\" >> \"\$capture\"; return 0; }
        ghid login personal --scopes workflow > /dev/null 2>&1
        grep -q -- '--scopes workflow' \"\$capture\" || exit 1
        grep -q -- '--web' \"\$capture\" || exit 1
        ## without --scopes, no --scopes flag is passed
        : > \"\$capture\"
        ghid login personal > /dev/null 2>&1
        grep -q -- '--scopes' \"\$capture\" && exit 1
        rm -f \"\$capture\"; rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    "; then
        pass_test "ghid login --scopes passes scope to gh (and omits it otherwise)"
    else
        fail_test "ghid login --scopes pass-through failed"
    fi

    ## --- Option C: per-shell git push routing toggle ---
    ## Hermetic: a GIT_CONFIG_COUNT inherited from the caller's environment
    ## makes `ghid push on` refuse (by design), which is not what this case
    ## tests. Clear it first; the foreign-owner refusal has its own case below.
    if zsh -c "
        unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 GIT_CONFIG_KEY_1 GIT_CONFIG_VALUE_1 GH_ID_GIT_CONFIG_OWNED GH_ID_PUSH_ROUTE
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        gh() { return 0; }
        ## routing requires a binding
        ghid push on > /dev/null 2>&1 && exit 1
        _gh_id_use_quiet work || exit 1
        ## ON sets the git env to route github.com through the gh helper
        ghid push on > /dev/null || exit 1
        [[ \"\$GH_ID_PUSH_ROUTE\" == '1' ]] || exit 1
        [[ \"\$GIT_CONFIG_COUNT\" == '2' ]] || exit 1
        [[ \"\$GIT_CONFIG_KEY_1\" == 'credential.https://github.com.helper' ]] || exit 1
        [[ \"\$GIT_CONFIG_VALUE_1\" == '!gh auth git-credential' ]] || exit 1
        [[ \"\$GIT_CONFIG_VALUE_0\" == '' ]] || exit 1
        ## routing is identity-independent: switching keeps the env, follows new id
        _gh_id_use_quiet personal || exit 1
        [[ \"\$GIT_CONFIG_VALUE_1\" == '!gh auth git-credential' ]] || exit 1
        ## OFF clears it
        ghid push off > /dev/null
        [[ -z \"\${GH_ID_PUSH_ROUTE:-}\" ]] || exit 1
        [[ -z \"\${GIT_CONFIG_COUNT:-}\" ]] || exit 1
        ## clear also tears routing down
        ghid push on > /dev/null; ghid clear > /dev/null
        [[ -z \"\${GIT_CONFIG_COUNT:-}\" ]] || exit 1
        rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    "; then
        pass_test "ghid push on/off routes git env per-shell; switch keeps it; clear tears down"
    else
        fail_test "ghid push routing toggle failed"
    fi

    ## --- push routing must NOT clobber a foreign GIT_CONFIG_* block ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        gh() { return 0; }
        _gh_id_use_quiet work || exit 1
        export GIT_CONFIG_COUNT=5            ## pretend another tool owns this
        ghid push on > /dev/null 2>&1 && exit 1   ## must refuse
        [[ \"\$GIT_CONFIG_COUNT\" == '5' ]] || exit 1   ## untouched
        rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    "; then
        pass_test "ghid push refuses to override a foreign GIT_CONFIG_COUNT"
    else
        fail_test "ghid push clobbered a foreign GIT_CONFIG_COUNT (regression)"
    fi

    ## --- ghid push is nounset-safe (status with no args under set -u) ---
    if zsh -c "
        set -u
        source \"$source_toolkit_file\"
        unset GH_CONFIG_DIR GH_ID_PUSH_ROUTE GIT_CONFIG_COUNT 2>/dev/null
        gh() { return 0; }
        ghid push        > /dev/null 2>&1 || exit 1   ## status default
        ghid push status > /dev/null 2>&1 || exit 1
        exit 0
    " 2>/dev/null; then
        pass_test "ghid push status is nounset-safe"
    else
        fail_test "ghid push status crashes under set -u"
    fi

    ## --- THE CORE GUARANTEE: identity resolves purely from the config dir ---
    ## No shared global state. The account is a function of GH_CONFIG_DIR alone,
    ## so querying dir A after dir B still yields A's account (no bleed/clobber).
    ## This is exactly what makes two concurrent shells independent.
    if zsh -c "
        source \"$source_toolkit_file\"
        ## Mock gh so the resolved account is derived from the queried dir.
        gh() {
            echo \"  ✓ Logged in to github.com account user-\${GH_CONFIG_DIR:t} (keyring)\"
            echo \"  - Active account: true\"
        }
        base=\"\$(mktemp -d)\"
        mkdir -p \"\$base/personal\" \"\$base/work\"
        a=\$(_gh_id_account_in_dir \"\$base/personal\")
        b=\$(_gh_id_account_in_dir \"\$base/work\")
        a_again=\$(_gh_id_account_in_dir \"\$base/personal\")
        [[ \"\$a\" == 'user-personal' ]] || exit 1
        [[ \"\$b\" == 'user-work' ]] || exit 1
        [[ \"\$a\" != \"\$b\" ]] || exit 1
        [[ \"\$a_again\" == 'user-personal' ]] || exit 1   ## querying B did not change A
        rm -rf \"\$base\"
        exit 0
    " 2>/dev/null; then
        pass_test "ISOLATION: account resolves purely from config dir — no shared-state clobber"
    else
        fail_test "ISOLATION guarantee failed — state bled between config dirs"
    fi

    ## --- PAT seeding: --expect is MANDATORY with --token-file / --stdin ---
    ## A token for the wrong account still authenticates, so a silent bind would
    ## make every later command run as someone else and look like it worked.
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        gh() { return 0; }
        tf=\"\$(mktemp)\"; echo 'ghp_fake' > \"\$tf\"
        ghid import svc1 --token-file \"\$tf\" > /dev/null 2>&1 && exit 1   ## must REFUSE
        [[ -d \"\$GH_ID_HOME/svc1\" ]] && exit 1                            ## no stub dir
        rm -f \"\$tf\"; rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    " 2>/dev/null; then
        pass_test "ghid import refuses a PAT without --expect (and leaves no stub dir)"
    else
        fail_test "ghid import accepted a PAT with no --expect, or left a stub dir"
    fi

    ## --- PAT seeding: wrong account is REJECTED, dir removed, binding restored ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        gh() {
            case \"\$1 \$2\" in
                'auth login') cat > /dev/null; return 0 ;;
                'auth status')
                    echo '  ✓ Logged in to github.com account somebody-else (keyring)'
                    echo '  - Active account: true' ;;
            esac
        }
        _gh_id_use_quiet alpha || exit 1            ## bound to alpha first
        prev=\"\$GH_CONFIG_DIR\"
        tf=\"\$(mktemp)\"; echo 'ghp_fake' > \"\$tf\"
        ghid import svc2 --token-file \"\$tf\" --expect SVC-EXPECTED > /dev/null 2>&1 && exit 1
        [[ -d \"\$GH_ID_HOME/svc2\" ]] && exit 1                        ## dir removed
        [[ \"\$GH_CONFIG_DIR\" == \"\$prev\" ]] || exit 1                 ## binding restored
        rm -f \"\$tf\"; rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    " 2>/dev/null; then
        pass_test "ghid import rejects a token for the WRONG account (dir removed, binding restored)"
    else
        fail_test "ghid import kept a wrong-account identity, or clobbered the prior binding"
    fi

    ## --- PAT seeding: matching --expect succeeds and binds ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        gh() {
            case \"\$1 \$2\" in
                'auth login') cat > /dev/null; return 0 ;;
                'auth status')
                    echo '  ✓ Logged in to github.com account SVC-EXPECTED (keyring)'
                    echo '  - Active account: true' ;;
            esac
        }
        tf=\"\$(mktemp)\"; echo 'ghp_fake' > \"\$tf\"
        ghid import svc3 --token-file \"\$tf\" --expect SVC-EXPECTED > /dev/null 2>&1 || exit 1
        [[ -d \"\$GH_ID_HOME/svc3\" ]] || exit 1
        [[ \"\$GH_CONFIG_DIR\" == \"\$GH_ID_HOME/svc3\" ]] || exit 1
        rm -f \"\$tf\"; rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    " 2>/dev/null; then
        pass_test "ghid import seeds from a PAT when --expect matches"
    else
        fail_test "ghid import failed to seed from a PAT with a matching --expect"
    fi

    ## --- PAT seeding: an unreadable token file must not create an identity ---
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        gh() { return 0; }
        ghid import svc4 --token-file /no/such/token/file --expect X > /dev/null 2>&1 && exit 1
        [[ -d \"\$GH_ID_HOME/svc4\" ]] && exit 1
        rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    " 2>/dev/null; then
        pass_test "ghid import fails cleanly on an unreadable token file"
    else
        fail_test "ghid import mishandled an unreadable token file"
    fi

    ## --- PORTABILITY: the exact zsh option that broke ghid on 2026-09-16 ---
    ## `ghid list` used a bare glob qualifier *(N/), which needs BARE_GLOB_QUAL.
    ## That option is ON by default but OFF in some non-interactive zsh shells
    ## (Claude Code's tool shell, for one) — there ghid died with "bad pattern".
    if zsh -c "
        unsetopt bareglobqual
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        mkdir -p \"\$GH_ID_HOME/alpha\" \"\$GH_ID_HOME/beta\"
        gh() { return 1; }
        out=\"\$(ghid list 2>&1)\" || exit 1
        echo \"\$out\" | grep -q 'bad pattern' && exit 1
        echo \"\$out\" | grep -q 'alpha' || exit 1
        echo \"\$out\" | grep -q 'beta'  || exit 1
        rm -rf \"\${GH_ID_HOME:h}\"
        exit 0
    " 2>/dev/null; then
        pass_test "PORTABILITY: ghid list works with BARE_GLOB_QUAL off (the 2026-09-16 break)"
    else
        fail_test "ghid list still depends on BARE_GLOB_QUAL"
    fi

    ## --- PORTABILITY: the toolkit sources in BASH and defines ghid ---
    if bash -c "
        source \"$source_toolkit_file\" || exit 1
        [ \"\$(type -t ghid)\" = function ] || exit 1
        exit 0
    " 2>/dev/null; then
        pass_test "PORTABILITY: toolkit sources under bash and defines ghid"
    else
        fail_test "toolkit does not source under bash"
    fi

    ## --- PORTABILITY: core ghid subcommands under BASH ---
    if bash -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        mkdir -p \"\$GH_ID_HOME/alpha\"
        gh() { return 1; }
        ghid list > /dev/null 2>&1 || exit 1
        ghid use alpha  > /dev/null 2>&1 || exit 1
        [ \"\$GH_CONFIG_DIR\" = \"\$GH_ID_HOME/alpha\" ] || exit 1
        [ \"\$(ghid which)\" = alpha ] || exit 1
        ghid clear > /dev/null 2>&1
        [ -z \"\${GH_CONFIG_DIR:-}\" ] || exit 1
        rm -rf \"\$(dirname \"\$GH_ID_HOME\")\"
        exit 0
    " 2>/dev/null; then
        pass_test "PORTABILITY: bash — list/use/which/clear round-trip"
    else
        fail_test "ghid list/use/which/clear broken under bash"
    fi

    ## --- PORTABILITY: empty identity home yields NO literal-glob row (both shells) ---
    if zsh -c "
        for sh in zsh bash; do
            \$sh -c '
                source \"$source_toolkit_file\"
                export GH_ID_HOME=\"\$(mktemp -d)/ids\"; mkdir -p \"\$GH_ID_HOME\"
                gh() { return 1; }
                out=\"\$(ghid list 2>&1)\" || exit 1
                echo \"\$out\" | grep -q \"[*]\" && exit 1
                exit 0
            ' || exit 1
        done
        exit 0
    " 2>/dev/null; then
        pass_test "PORTABILITY: empty GH_ID_HOME lists nothing (no unmatched-glob row) in zsh AND bash"
    else
        fail_test "empty GH_ID_HOME produced a literal-glob row"
    fi

    ## --- PORTABILITY: .gh-id walk-up still terminates (the ${dir:h} -> ${dir%/*} fix) ---
    ## ${x%/*} leaves "" at the root where zsh's :h leaves "/" — an unguarded
    ## rewrite would loop forever or read the wrong file.
    if bash -c "
        source \"$source_toolkit_file\"
        base=\"\$(mktemp -d)\"
        mkdir -p \"\$base/a/b/c\"
        echo 'alpha' > \"\$base/a/.gh-id\"
        ## _gh_id_find_marker walks up from \$PWD and takes no argument
        cd \"\$base/a/b/c\" || exit 1
        found=\"\$(_gh_id_find_marker)\"
        [ \"\$found\" = alpha ] || exit 1
        ## deeper still, and with a comment + blank line ahead of the name
        printf '# comment\\n\\n  beta  \\n' > \"\$base/a/b/.gh-id\"
        found2=\"\$(_gh_id_find_marker)\"
        [ \"\$found2\" = beta ] || exit 1
        ## no marker above: must terminate at / and return empty, not hang
        cd / || exit 1
        nomark=\"\$(_gh_id_find_marker)\"
        [ -z \"\$nomark\" ] || exit 1
        rm -rf \"\$base\"
        exit 0
    " 2>/dev/null; then
        pass_test "PORTABILITY: bash — .gh-id walk-up finds marker and terminates at root"
    else
        fail_test ".gh-id walk-up broken or non-terminating under bash"
    fi

    ## --- PORTABILITY: 'ghid auto' refuses cleanly under bash (no chpwd there) ---
    if bash -c "
        source \"$source_toolkit_file\"
        out=\"\$(ghid auto on 2>&1)\"; rc=\$?
        [ \$rc -ne 0 ] || exit 1
        echo \"\$out\" | grep -qi 'needs zsh' || exit 1
        exit 0
    " 2>/dev/null; then
        pass_test "PORTABILITY: bash — 'ghid auto' refuses with a clear message, not a crash"
    else
        fail_test "'ghid auto' does not degrade cleanly under bash"
    fi

    # ========================================================================
    # 1Password-backed identities (ghid add --op). Added 2026-12-14.
    # The trap they close: a second token for the same login, imported the
    # normal way, overwrote the shared keychain entry and so the `work` login.
    # Mocks: op read returns a fake token per ref; gh api user maps the token
    # to a login; gh auth status reads a fake hosts.yml or GH_TOKEN. Every op
    # call is logged to $OPLOG so tests can prove op was NOT called.
    # ========================================================================
    local op_mock='
source "$TK"
export GH_ID_HOME="$(mktemp -d)/ids"; mkdir -p "$GH_ID_HOME"
export OPLOG="$GH_ID_HOME/../oplog"; : > "$OPLOG"
unset GH_TOKEN GITHUB_TOKEN GH_CONFIG_DIR GH_ACTIVE_IDENTITY GH_ID_TOKEN_OWNED
op() {
   echo "op $*" >> "$OPLOG"
   [ "$1" = read ] || return 1
   case "$2" in
      op://v/good/credential)  printf "%s\n" tok-good ;;
      op://v/other/credential) printf "%s\n" tok-other ;;
      *) return 1 ;;
   esac
}
gh() {
   ## Answers ONLY the host-pinned owner check (2026-12-22): an unpinned
   ## `gh api user` could ask a GH_HOST enterprise server with its token.
   if [ "$1" = api ] && [ "$2" = --hostname ] && [ "$3" = github.com ] && [ "$4" = user ]; then
      case "${GH_TOKEN:-}" in
         tok-good)  echo Mark-Hubers_alvaria ;;
         tok-other) echo someone-else ;;
         *) return 1 ;;
      esac
      return 0
   fi
   if [ "$1" = auth ] && [ "$2" = status ]; then
      if [ -n "${GH_TOKEN:-}" ]; then
         echo "  ✓ Logged in to github.com account FROM-GH-TOKEN (GH_TOKEN)"; echo "  - Active account: true"; return 0
      fi
      if [ -f "$GH_CONFIG_DIR/hosts.yml" ]; then
         echo "  ✓ Logged in to github.com account $(cat "$GH_CONFIG_DIR/hosts.yml") (keyring)"; echo "  - Active account: true"; return 0
      fi
      return 1
   fi
   return 1
}
## A normal keychain-style "work" identity for the switch tests
mkdir -p "$GH_ID_HOME/work"; echo Mark-Hubers_alvaria > "$GH_ID_HOME/work/hosts.yml"
'
    local sh ok

    ## --- add: binds GH_TOKEN, writes only the reference, no token anywhere on disk ---
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 1
            [ "$GH_TOKEN" = tok-good ] || exit 2
            [ -n "$GH_ID_TOKEN_OWNED" ] || exit 3     ## a checksum of the token, not the token
            [ "$GH_ID_TOKEN_OWNED" != tok-good ] || exit 3
            [ "$GH_ACTIVE_IDENTITY" = work-pat ] || exit 4
            d="$GH_ID_HOME/work-pat"
            [ "$(cat "$d/op-ref")" = op://v/good/credential ] || exit 5
            [ "$(cat "$d/expect")" = Mark-Hubers_alvaria ] || exit 6
            [ ! -e "$d/hosts.yml" ] || exit 7
            grep -rq tok-good "$GH_ID_HOME" && exit 8
            p=$(stat -f "%Lp" "$d/op-ref" 2>/dev/null || stat -c "%a" "$d/op-ref")
            [ "$p" = 600 ] || exit 9
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "ghid add --op binds GH_TOKEN; only op-ref + expect on disk (600), no token, no hosts.yml (zsh+bash)" \
             || fail_test "ghid add --op did not bind cleanly or left a token on disk"

    ## --- add: token for the WRONG account is refused, nothing kept, binding unchanged ---
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            ghid use work >/dev/null 2>&1
            ghid add x --op op://v/other/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 && exit 1
            [ ! -e "$GH_ID_HOME/x" ] || exit 2
            [ "$GH_ACTIVE_IDENTITY" = work ] || exit 3
            [ -z "${GH_TOKEN:-}" ] || exit 4
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "ghid add refuses a token for the wrong account (dir removed, binding unchanged) (zsh+bash)" \
             || fail_test "ghid add kept a wrong-account token or changed the binding"

    ## --- switching: ghid use work / clear drop OUR GH_TOKEN, never a foreign one ---
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 1
            ghid use work >/dev/null 2>&1 || exit 2
            [ -z "${GH_TOKEN:-}" ] || exit 3          ## the PAT must not outrank work
            [ -z "${GH_ID_TOKEN_OWNED:-}" ] || exit 4
            ghid use work-pat >/dev/null 2>&1 || exit 5
            [ "$GH_TOKEN" = tok-good ] || exit 6
            ghid clear >/dev/null 2>&1
            [ -z "${GH_TOKEN:-}" ] || exit 7
            ## A GH_TOKEN that ghid did not set. Fixture value, not a secret:
            ## reuse the op log path, a string that exists only in this test.
            export GH_TOKEN="$OPLOG"
            ghid use work >/dev/null 2>&1; ghid clear >/dev/null 2>&1
            [ "$GH_TOKEN" = "$OPLOG" ] || exit 8
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "ghid use/clear drop the 1Password GH_TOKEN, and leave a foreign GH_TOKEN alone (zsh+bash)" \
             || fail_test "a 1Password GH_TOKEN survived a switch, or a foreign one was removed"

    ## --- use: a failed 1Password read leaves the old binding exactly as it was ---
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 1
            ghid use work >/dev/null 2>&1
            echo op://v/missing/credential > "$GH_ID_HOME/work-pat/op-ref"
            ghid use work-pat >/dev/null 2>&1 && exit 2
            [ "$GH_ACTIVE_IDENTITY" = work ] || exit 3
            [ -z "${GH_TOKEN:-}" ] || exit 4
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "ghid use: a failed 1Password read leaves the old binding unchanged (zsh+bash)" \
             || fail_test "a failed 1Password read changed the binding"

    ## --- list: no op call, 1Password row marked, keychain rows ignore this shell's GH_TOKEN ---
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 1
            : > "$OPLOG"
            out="$(ghid list 2>&1)" || exit 2
            [ -s "$OPLOG" ] && exit 3                 ## listing must never call op
            echo "$out" | grep "work-pat" | grep -q "Mark-Hubers_alvaria \[1Password\]" || exit 4
            echo "$out" | grep -E "^ +work +" | grep -q "Mark-Hubers_alvaria" || exit 5
            echo "$out" | grep -q FROM-GH-TOKEN && exit 6   ## the bleed this fixes
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "ghid list marks 1Password rows, never calls op, and GH_TOKEN does not bleed into other rows (zsh+bash)" \
             || fail_test "ghid list called op, or showed this shell's GH_TOKEN on other identities"

    ## --- guards: add will not take over a gh login of ANOTHER account; import/login will not touch a 1Password identity ---
    ## (Since 2026-12-14 a token for the SAME account may join a gh login: see the --token tests.)
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            ghid add work --op op://v/other/credential --expect someone-else >/dev/null 2>&1 && exit 1
            [ ! -e "$GH_ID_HOME/work/op-ref" ] || exit 2
            [ -f "$GH_ID_HOME/work/hosts.yml" ] || exit 2
            ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 3
            echo tok > "$GH_ID_HOME/../t.txt"
            ghid import work-pat --token-file "$GH_ID_HOME/../t.txt" --expect Mark-Hubers_alvaria >/dev/null 2>&1 && exit 4
            ghid login work-pat >/dev/null 2>&1 && exit 5
            [ ! -e "$GH_ID_HOME/work-pat/hosts.yml" ] || exit 6
            ghid add y --op not-a-ref --expect Mark-Hubers_alvaria >/dev/null 2>&1 && exit 7
            [ ! -e "$GH_ID_HOME/y" ] || exit 8
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "ghid add refuses a gh login of another account and a non-op:// ref; import/login refuse a 1Password identity (zsh+bash)" \
             || fail_test "a guard between 1Password and keychain identities is missing"

    ## --- one name, two ways: a token added to an SSO login; use = login, use --token = token ---
    ## Mark, 2026-12-14: "give me option to use a token or to use SSO".
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            ghid add work --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 1
            d="$GH_ID_HOME/work"
            [ -f "$d/hosts.yml" ] && [ -f "$d/op-ref" ] || exit 2      ## login kept, token added
            : > "$OPLOG"; ghid use work >/dev/null 2>&1 || exit 3
            [ -z "${GH_TOKEN:-}" ] || exit 4                         ## plain use = the login, no token
            [ ! -s "$OPLOG" ] || exit 5                              ## and no 1Password call (no Touch ID)
            ghid use work --token >/dev/null 2>&1 || exit 6
            [ "$GH_TOKEN" = tok-good ] || exit 7
            [ "$GH_ACTIVE_IDENTITY" = work ] || exit 8
            ghid use work --sso >/dev/null 2>&1 || exit 9
            [ -z "${GH_TOKEN:-}" ] || exit 10                        ## back to the login drops the token
            ghid list 2>/dev/null | grep -q "work .*\[SSO+token\]" || exit 11
            ## --token where there is none, --sso where there is no login: refused, shell unchanged
            ghid use work >/dev/null 2>&1
            mkdir -p "$GH_ID_HOME/plain"; echo Mark-Hubers_alvaria > "$GH_ID_HOME/plain/hosts.yml"
            ghid use plain --token >/dev/null 2>&1 && exit 12
            [ "$GH_ACTIVE_IDENTITY" = work ] || exit 13
            ghid add tokonly --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 14
            ghid use work >/dev/null 2>&1
            ghid use tokonly --sso >/dev/null 2>&1 && exit 15
            [ "$GH_ACTIVE_IDENTITY" = work ] || exit 16
            ghid use work --bogus >/dev/null 2>&1 && exit 17
            ## a token-only identity still binds its token with plain use (unchanged)
            ghid use tokonly >/dev/null 2>&1 || exit 18
            [ "$GH_TOKEN" = tok-good ] || exit 19
            ## a failed --token add on a login keeps the login and leaves no token files
            mkdir -p "$GH_ID_HOME/keep"; echo Mark-Hubers_alvaria > "$GH_ID_HOME/keep/hosts.yml"
            ghid add keep --op op://v/missing/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 && exit 20
            [ -f "$GH_ID_HOME/keep/hosts.yml" ] && [ ! -e "$GH_ID_HOME/keep/op-ref" ] || exit 21
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "one name, two ways: use = SSO login (no op call), --token = 1Password, --sso drops the token; bad options refused (zsh+bash)" \
             || fail_test "ghid use --token/--sso does not pick the right way in, or a refusal changed the shell"

    ## --- auto-bind on cd never calls op (no surprise Touch ID prompt) ---
    if TK="$source_toolkit_file" zsh -c "$op_mock"'
            ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 1
            ghid use work >/dev/null 2>&1
            : > "$OPLOG"
            repo="$(mktemp -d)"; echo work-pat > "$repo/.gh-id"; cd "$repo" || exit 2
            out="$(_gh_id_chpwd_hook 2>&1)"
            [ -s "$OPLOG" ] && exit 3
            [ "$GH_ACTIVE_IDENTITY" = work ] || exit 4
            echo "$out" | grep -q "ghid use work-pat" || exit 5
            exit 0
        ' 2>/dev/null; then
        pass_test ".gh-id auto-bind does not call op for a 1Password identity; it says how to bind"
    else
        fail_test ".gh-id auto-bind called op or bound a 1Password identity"
    fi

    ## --- a failed import while bound to a 1Password identity puts its token back ---
    ## (the mock's gh auth login always fails, so the import takes the rollback path)
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 1
            echo tok > "$GH_ID_HOME/../t.txt"
            ghid import other --token-file "$GH_ID_HOME/../t.txt" --expect someone >/dev/null 2>&1 && exit 2
            [ "$GH_ACTIVE_IDENTITY" = work-pat ] || exit 3
            [ "$GH_TOKEN" = tok-good ] || exit 4
            [ -n "$GH_ID_TOKEN_OWNED" ] || exit 5
            ghid use work >/dev/null 2>&1               ## the restored marker still works
            [ -z "${GH_TOKEN:-}" ] || exit 6
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "a failed import while on a 1Password identity restores its token too (zsh+bash)" \
             || fail_test "a failed import left a 1Password identity bound with no token"

    ## --- the token never shows in set -x output, and tracing comes back after ---
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            trace="$GH_ID_HOME/../trace"
            printf "%s\n" tok-good > "$GH_ID_HOME/../stdin-tok"
            {
               ## bash: also -T (functrace), which made a RETURN-trap guard
               ## turn tracing back on halfway (Copilot, 2026-12-14)
               [ -n "${BASH_VERSION:-}" ] && set -T
               set -x
               ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null
               ghid use work-pat >/dev/null
               ## the import path too (its old RETURN-trap guard leaked under -T).
               ## Fed from a file: a traced `printf tok | ...` would leak the
               ## token from THIS line, not from ghid.
               ghid import svc --stdin --expect someone < "$GH_ID_HOME/../stdin-tok" >/dev/null
               : MARKER-STILL-TRACED
               set +x
            } 2> "$trace"
            grep -q tok-good "$trace" && exit 1
            grep -q MARKER-STILL-TRACED "$trace" || exit 2   ## proves xtrace was on and restored
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "the 1Password token never appears in set -x output; xtrace is restored after (zsh+bash)" \
             || fail_test "the 1Password token leaked into xtrace, or xtrace was not restored"

    ## --- import from GLOBAL gh while on a 1Password identity copies the global
    ## login, never the 1Password token (that would overwrite the keychain) ---
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 1
            seeded="$GH_ID_HOME/../seeded"
            ## Like the real gh: auth token returns GH_TOKEN first when it is set
            gh() {
               if [ "$1" = auth ] && [ "$2" = token ]; then
                  if [ -n "${GH_TOKEN:-}" ]; then echo "$GH_TOKEN"; else echo global-login-tok; fi
                  return 0
               fi
               if [ "$1" = auth ] && [ "$2" = login ]; then cat > "$seeded"; return 1; fi
               return 1
            }
            ghid import other >/dev/null 2>&1
            [ "$(cat "$seeded")" = global-login-tok ] || exit 2
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "ghid import (global) never seeds the bound 1Password token into the keychain (zsh+bash)" \
             || fail_test "ghid import copied the 1Password GH_TOKEN instead of the global login"

    ## --- a GH_TOKEN exported OVER ours after the bind is someone else's: keep it ---
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 1
            export GH_TOKEN="$OPLOG"                   ## fixture, not a secret
            ghid clear >/dev/null 2>&1
            [ "$GH_TOKEN" = "$OPLOG" ] || exit 2
            [ -z "${GH_ID_TOKEN_OWNED:-}" ] || exit 3  ## our marker is gone with our binding
            ghid use work >/dev/null 2>&1
            [ "$GH_TOKEN" = "$OPLOG" ] || exit 4
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "a GH_TOKEN exported over the 1Password one after the bind is left alone by clear/use (zsh+bash)" \
             || fail_test "ghid removed a GH_TOKEN it did not set"

    ## --- a bind that fails AFTER the token check keeps the old token with the old binding ---
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 1
            mkdir -p "$GH_ID_HOME/pat2"
            echo op://v/good/credential > "$GH_ID_HOME/pat2/op-ref"; echo Mark-Hubers_alvaria > "$GH_ID_HOME/pat2/expect"
            mkdir() { return 1; }                      ## the dir step fails
            ghid use pat2 >/dev/null 2>&1 && exit 2
            unset -f mkdir
            [ "$GH_ACTIVE_IDENTITY" = work-pat ] || exit 3
            [ "$GH_TOKEN" = tok-good ] || exit 4
            [ -n "${GH_ID_TOKEN_OWNED:-}" ] || exit 5
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "a bind that fails after the token check keeps the old token and binding (zsh+bash)" \
             || fail_test "a failed bind lost the old token while saying the shell was unchanged"

    ## --- re-add with a new ref: a failed write rolls back, old ref kept (Grok, 2026-12-14) ---
    ## A locked expect file (chflags uchg on macOS) makes the second write fail
    ## after op-ref is already rewritten.
    if command -v chflags >/dev/null 2>&1; then
        ok=1
        for sh in zsh bash; do
            TK="$source_toolkit_file" $sh -c "$op_mock"'
                ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 1
                f="$GH_ID_HOME/work-pat/expect"
                chflags uchg "$f" || exit 2
                ghid add work-pat --op op://v/other/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1; rc=$?
                chflags nouchg "$f"
                [ "$rc" -ne 0 ] || exit 3
                [ "$(cat "$GH_ID_HOME/work-pat/op-ref")" = op://v/good/credential ] || exit 4
                [ "$GH_TOKEN" = tok-good ] || exit 5
                exit 0
            ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
        done
        (( ok )) && pass_test "ghid add: a failed write on update rolls back to the old ref (zsh+bash)" \
                 || fail_test "ghid add left a half-written identity after a failed write"
    else
        skip_test "ghid add write-failure rollback (needs chflags, macOS)"
    fi

    ## --- --op-account: saved with the identity, passed to op read, dropped on an update without it ---
    ## Why: with two 1Password accounts an op:// reference does not say which one, and op
    ## looked in the wrong one (2026-12-14: token in the personal account, op read empty).
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$op_mock"'
            ghid add work-pat --op op://v/good/credential --op-account acct-a.1password.com --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 1
            [ "$GH_TOKEN" = tok-good ] || exit 2
            [ "$(cat "$GH_ID_HOME/work-pat/op-account")" = acct-a.1password.com ] || exit 3
            grep -qx "op read op://v/good/credential --account acct-a.1password.com" "$OPLOG" || exit 4
            : > "$OPLOG"; ghid use work >/dev/null 2>&1; ghid use work-pat >/dev/null 2>&1 || exit 5
            grep -qx "op read op://v/good/credential --account acct-a.1password.com" "$OPLOG" || exit 6
            ## update without --op-account: the old account must not stick
            : > "$OPLOG"; ghid add work-pat --op op://v/good/credential --expect Mark-Hubers_alvaria >/dev/null 2>&1 || exit 7
            [ ! -e "$GH_ID_HOME/work-pat/op-account" ] || exit 8
            grep -qx "op read op://v/good/credential" "$OPLOG" || exit 9
            ## a value that looks like a flag is refused before anything is written
            ghid add z --op op://v/good/credential --op-account --expect --expect Mark-Hubers_alvaria >/dev/null 2>&1 && exit 10
            [ ! -e "$GH_ID_HOME/z" ] || exit 11
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "ghid add --op-account: saved, passed to op read on add and use, dropped on update without it (zsh+bash)" \
             || fail_test "ghid add --op-account not saved, not passed to op, or kept after an update without it"

    ## --- a failed read shows 1Password's own reason, and the hint to name the account ---
    ok=1
    for sh in zsh bash; do
        out="$(TK="$source_toolkit_file" $sh -c "$op_mock"'
            op() { echo "op $*" >> "$OPLOG"; echo "[ERROR] \"Private\" is not a vault in this account" >&2; return 1; }
            ghid add work-pat --op op://Private/item/field --expect Mark-Hubers_alvaria 2>&1
        ' 2>&1)"
        case "$out" in *'1Password said: [ERROR] "Private" is not a vault'*) ;; *) ok=0; echo "    ($sh: reason not shown)";; esac
        case "$out" in *'--op-account <account>'*) ;; *) ok=0; echo "    ($sh: no account hint)";; esac
    done
    (( ok )) && pass_test "a failed 1Password read shows op's reason and the --op-account hint (zsh+bash)" \
             || fail_test "a failed 1Password read hides op's reason or the --op-account hint"

    ## --- a token GitHub refuses: say so plainly, never print GitHub's error JSON as the login ---
    ## Why: 2026-12-14 a 1Password field held the account password; the message read
    ## "logs in as '{ "message": "Bad credentials" ...'".
    ok=1
    for sh in zsh bash; do
        out="$(TK="$source_toolkit_file" $sh -c "$op_mock"'
            gh() { if [ "$1" = api ] && [ "$2" = user ]; then printf "%s\n" "{\"message\": \"Bad credentials\", \"status\": \"401\"}"; return 1; fi; return 1; }
            ghid add bad --op op://v/good/credential --expect Mark-Hubers_alvaria 2>&1
            [ ! -e "$GH_ID_HOME/bad" ] || echo LEFT-DIR
        ' 2>&1)"
        case "$out" in *'GitHub refused the token'*) ;; *) ok=0; echo "    ($sh: no plain refusal message)";; esac
        case "$out" in *'Bad credentials'*|*LEFT-DIR*) ok=0; echo "    ($sh: error JSON shown as login, or dir left)";; esac
    done
    (( ok )) && pass_test "a token GitHub refuses says so plainly, no error JSON as the login, nothing kept (zsh+bash)" \
             || fail_test "a refused token prints GitHub's error JSON as the login, or keeps the identity"

    ## --- a flag with no value returns, it does not spin forever (was a real hang) ---
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" perl -e 'alarm 5; exec @ARGV' $sh -c "$op_mock"'
            ghid import x --expect      >/dev/null 2>&1 && exit 1
            ghid import x --token-file  >/dev/null 2>&1 && exit 2
            ghid login x --scopes       >/dev/null 2>&1 && exit 3
            ghid add x --op             >/dev/null 2>&1 && exit 4
            ghid add x --op op://v/good/credential --expect >/dev/null 2>&1 && exit 5
            ghid add x --op op://v/good/credential --expect Mark-Hubers_alvaria --op-account >/dev/null 2>&1 && exit 6
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?, 142 = killed by the 5s alarm)"; }
    done
    (( ok )) && pass_test "a flag with no value fails fast in import/login/add, no hang (zsh+bash)" \
             || fail_test "a flag with no value hangs or is accepted"

    ## --- prompt_ghid: the right words per state, nothing when unbound (2026-12-21) ---
    ## p10k is mocked to print its arguments. Words are checked, not only colors.
    if zsh -c "
        source \"$source_toolkit_file\"
        export GH_ID_HOME=\"\$(mktemp -d)/ids\"
        p10k() { shift; echo \"\$*\"; }
        unset GH_TOKEN GH_CONFIG_DIR GH_ID_TOKEN_OWNED
        [[ -z \"\$(prompt_ghid)\" ]] || exit 1                       ## unbound: nothing
        export GH_CONFIG_DIR=\"\$GH_ID_HOME/work\"
        [[ \"\$(prompt_ghid)\" == '-f green -t gh:work' ]] || exit 2   ## SSO login
        export GH_TOKEN=\"\$GH_ID_HOME\"                              ## fixture: any non-empty string
        export GH_ID_TOKEN_OWNED=\"\$(_gh_id_token_fp)\"               ## owned the way ghid marks it
        [[ \"\$(prompt_ghid)\" == '-f yellow -t gh:work TOKEN' ]] || exit 3
        export GH_TOKEN=\"\$GH_ID_HOME/x\"                            ## swapped, stale marker kept
        [[ \"\$(prompt_ghid)\" == '-f red -t gh:GH_TOKEN!' ]] || exit 4
        unset GH_ID_TOKEN_OWNED                                       ## a GH_TOKEN ghid did not set
        [[ \"\$(prompt_ghid)\" == '-f red -t gh:GH_TOKEN!' ]] || exit 5
        unset GH_TOKEN; export GITHUB_TOKEN=\"\$GH_ID_HOME\"           ## also outranks the identity
        [[ \"\$(prompt_ghid)\" == '-f red -t gh:GITHUB_TOKEN!' ]] || exit 6
        unset GITHUB_TOKEN
        export GH_TOKEN=\"\$GH_ID_HOME/sentinel-zq\"                  ## must never reach xtrace
        [[ -z \"\$( { set -x; prompt_ghid; set +x; } 2>&1 >/dev/null | grep sentinel-zq)\" ]] || exit 7
        export GH_CONFIG_DIR=/elsewhere; unset GH_TOKEN               ## not a ghid dir
        [[ -z \"\$(prompt_ghid)\" ]] || exit 8
        exit 0
    "; then
        pass_test "prompt_ghid: NAME / NAME TOKEN (real owner check) / GH_TOKEN! / GITHUB_TOKEN!, untraced, nothing when unbound"
    else
        fail_test "prompt_ghid shows the wrong state"
    fi

    ## --- use binds, never creates: an unknown name is refused, no dir left (2026-12-22) ---
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c '
            source "$TK" >/dev/null 2>&1
            export GH_ID_HOME="$(mktemp -d)/ids"
            mkdir -p "$GH_ID_HOME/work" "$GH_ID_HOME/personal"
            gh() { return 1; }
            ghid use work >/dev/null 2>&1 || exit 1
            out="$(ghid use wrok 2>&1)" && exit 2              ## typo must fail
            [ -e "$GH_ID_HOME/wrok" ] && exit 3                ## and leave nothing behind
            [ "$GH_ACTIVE_IDENTITY" = work ] || exit 4         ## binding unchanged
            case "$out" in *"Have: personal work"*) ;; *) exit 5 ;; esac
            [ "$(ghid list 2>/dev/null | grep -c "personal\|work ")" -ge 2 ] || exit 6
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh rc=$?)"; }
    done
    (( ok )) && pass_test "ghid use refuses an unknown name, creates nothing, keeps the binding, lists real names (zsh+bash)" \
             || fail_test "ghid use created or bound an unknown identity"

    ## === Copilot review 2026-12-22: staged seeding and the smaller fixes ===
    ## Mock gh like the real one: `auth login` writes hosts.yml into whatever
    ## GH_CONFIG_DIR it is given (the account comes from the token), unless
    ## LOGIN_FAILS is set. `auth status` reads it back. Fixture tokens only.
    local seed_mock='
source "$TK" >/dev/null 2>&1
export GH_ID_HOME="$(mktemp -d)/ids"; mkdir -p "$GH_ID_HOME"
unset GH_TOKEN GITHUB_TOKEN GH_CONFIG_DIR GH_ACTIVE_IDENTITY GH_ID_TOKEN_OWNED
gh() {
   if [ "$1" = auth ] && [ "$2" = login ]; then
      [ -n "${RACE_DIR:-}" ] && { mkdir -p "$RACE_DIR"; echo winner > "$RACE_DIR/hosts.yml"; }
      [ -n "${LOGIN_FAILS:-}" ] && return 1
      t=""; [ -t 0 ] || read -r t
      case "$t" in good*) echo good-bot ;; *) echo somebody-else ;; esac > "$GH_CONFIG_DIR/hosts.yml"
      return 0
   fi
   if [ "$1" = auth ] && [ "$2" = status ] && [ -f "$GH_CONFIG_DIR/hosts.yml" ]; then
      echo "  ✓ Logged in to github.com account $(cat "$GH_CONFIG_DIR/hosts.yml") (keyring)"
      echo "  - Active account: true"; return 0
   fi
   return 1
}
mkdir -p "$GH_ID_HOME/work"; echo Mark-Hubers_alvaria > "$GH_ID_HOME/work/hosts.yml"
## Fixture token files (never literals on a TOKEN= line)
echo good-tok > "$GH_ID_HOME/../good.txt"; echo bad-tok > "$GH_ID_HOME/../bad.txt"
no_stage() { [ -z "$(ls -A "$GH_ID_HOME" | grep "^\.")" ]; }
'

    ## A failed browser login changes nothing: binding, the 1Password-style
    ## token, no new dir, no staging dir.
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$seed_mock"'
            ghid use work >/dev/null 2>&1 || exit 1
            export GH_TOKEN="$GH_ID_HOME/fixture"; export GH_ID_TOKEN_OWNED="$(_gh_id_token_fp)"
            LOGIN_FAILS=1 ghid login fresh </dev/null >/dev/null 2>&1 && exit 2
            [ "$GH_ACTIVE_IDENTITY" = work ] || exit 3
            [ "$GH_TOKEN" = "$GH_ID_HOME/fixture" ] || exit 4
            [ -e "$GH_ID_HOME/fresh" ] && exit 5
            no_stage || exit 6
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh failed)"; }
    done
    (( ok )) && pass_test "a failed ghid login leaves binding, token and disk unchanged (zsh+bash)" \
             || fail_test "a failed ghid login changed the shell or left a dir behind"

    ## Re-import with the wrong --expect keeps the EXISTING login.
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$seed_mock"'
            mkdir -p "$GH_ID_HOME/svc"; echo good-bot > "$GH_ID_HOME/svc/hosts.yml"
            out="$(ghid import svc --token-file "$GH_ID_HOME/../bad.txt" --expect good-bot 2>&1)" && exit 1
            [ "$(cat "$GH_ID_HOME/svc/hosts.yml")" = good-bot ] || exit 2
            case "$out" in *"Nothing was saved"*) ;; *) exit 3 ;; esac
            no_stage || exit 4
            ## and the right token does replace it and bind
            ghid import svc --token-file "$GH_ID_HOME/../good.txt" --expect good-bot >/dev/null 2>&1 || exit 5
            [ "$GH_ACTIVE_IDENTITY" = svc ] || exit 6
            no_stage || exit 7
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh failed)"; }
    done
    (( ok )) && pass_test "a wrong-account re-import keeps the existing login; a right one replaces it (zsh+bash)" \
             || fail_test "a wrong-account re-import replaced or lost the existing login"

    ## Two shells, one new name: a failing import never deletes the dir the
    ## other shell made while it ran (simulated inside the login).
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$seed_mock"'
            RACE_DIR="$GH_ID_HOME/same" LOGIN_FAILS=1 \
               ghid import same --token-file "$GH_ID_HOME/../good.txt" --expect good-bot >/dev/null 2>&1 && exit 1
            [ "$(cat "$GH_ID_HOME/same/hosts.yml" 2>/dev/null)" = winner ] || exit 2
            no_stage || exit 3
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh failed)"; }
    done
    (( ok )) && pass_test "a failed import never deletes an identity another shell created meanwhile (zsh+bash)" \
             || fail_test "a failed import deleted another shell's identity"

    ## Smaller fixes: set -e + bare ghid; zsh nomatch; internal label; show
    ## warns about a foreign token; .gh-id escape bytes are not echoed raw.
    ok=1
    for sh in zsh bash; do
        TK="$source_toolkit_file" $sh -c "$seed_mock"'
            ## Not `( set -e; ... ) || exit`: set -e is ignored left of `||`, so
            ## that form passed even with the bug planted back (checked 12-22).
            r="$(set -e; ghid >/dev/null 2>&1; echo alive)"
            [ "$r" = alive ] || exit 1
            rm -rf "$GH_ID_HOME"; mkdir -p "$GH_ID_HOME"
            out="$(ghid use nope 2>&1)"; case "$out" in *"no matches"*) exit 2 ;; esac
            ghid __import_untraced x >/dev/null 2>&1 && exit 3
            mkdir -p "$GH_ID_HOME/work"; echo Mark-Hubers_alvaria > "$GH_ID_HOME/work/hosts.yml"
            ghid use work >/dev/null 2>&1 || exit 4
            export GITHUB_TOKEN="$GH_ID_HOME"
            ghid show 2>&1 | grep -q "GITHUB_TOKEN is set" || exit 5
            unset GITHUB_TOKEN; export GH_TOKEN="$GH_ID_HOME"
            ghid show 2>&1 | grep -q "GH_TOKEN is set (not by ghid)" || exit 6
            unset GH_TOKEN
            d="$GH_ID_HOME/../repo"; mkdir -p "$d"; printf "\033[31mEVIL\n" > "$d/.gh-id"
            out="$(cd "$d" && _gh_id_chpwd_hook 2>&1)"
            case "$out" in *"$(printf "\033")"*) exit 7 ;; esac
            exit 0
        ' 2>/dev/null || { ok=0; echo "    ($sh failed)"; }
    done
    (( ok )) && pass_test "set -e safe bare ghid, no zsh nomatch, internal label guarded, show warns on GH_TOKEN/GITHUB_TOKEN, .gh-id escapes neutralized (zsh+bash)" \
             || fail_test "one of the smaller review fixes regressed"

    ## --- the toolkit still sources under bash with the zsh-only segment in it ---
    if bash -c "source \"$source_toolkit_file\" >/dev/null 2>&1 && type ghid >/dev/null"; then
        pass_test "toolkit still sources under bash with prompt_ghid present"
    else
        fail_test "prompt_ghid broke sourcing under bash"
    fi
}
