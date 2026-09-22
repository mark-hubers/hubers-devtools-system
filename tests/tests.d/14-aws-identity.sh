#!/bin/zsh
# ============================================================================
# AWS Identity Tests — awsid (handles, ro/rw, check, bash portability)
# ============================================================================
## Every case points AWSID_HANDLES_FILE at a temp file with FAKE profiles and
## stubs `aws`, so nothing touches ~/.aws or the network. Each case runs under
## BOTH zsh and bash 3.2: Claude Code's `!` prefix and tool shells run these
## functions from a snapshot, sometimes under bash, and the 2026-09-20 break
## was zsh-only syntax dying there and then reporting "no handle".

test_aws_identity() {
    step "AWS Identity (awsid)"

    local src="$DEVTOOLS_DIR/terminal-config/home/.zsh/aws-identity.zsh"

    if [[ -f "$src" ]] && zsh -n "$src" > /dev/null 2>&1 && bash -n "$src" > /dev/null 2>&1; then
        pass_test "aws-identity.zsh passes zsh -n AND bash -n"
    else
        fail_test "aws-identity.zsh missing or fails zsh -n / bash -n"
        return
    fi

    ## --- no zsh-only constructs (the exact things that broke under bash) ---
    if grep -vE '^\s*##' "$src" | grep -qE '\$\{\(P\)|\bprint -|typeset -[gA]*A|:u\}|\beval\b|\$\{![A-Za-z]'; then
        fail_test "aws-identity.zsh contains zsh-only or eval constructs"
    else
        pass_test "aws-identity.zsh has no zsh-only / eval constructs"
    fi

    ## Prelude: shell-neutral (runs under sh-compatible zsh AND bash).
    ## aws stub: `configure list-profiles` and `sts get-caller-identity`, with
    ## --profile or AWS_PROFILE picking a fake identity.
    local prelude='
        T=$(mktemp -d)
        export AWSID_HANDLES_FILE="$T/handles.zsh"
        {
            echo "awsid_handle scrm ro p-scrm-ro 111111111111 scrm-it"
            echo "awsid_handle scrm rw p-scrm-rw 111111111111 scrm-it"
            echo "awsid_handle vox  rw p-vox-rw  222222222222 \"vox (test)\""
            echo "awsid_account 333333333333 \"no-handle-yet (x)\""
            echo "awsid_note \"a note line\""
        } > "$AWSID_HANDLES_FILE"
        aws() {
            if [ "$1 $2" = "configure list-profiles" ]; then
                printf "p-scrm-ro\np-scrm-rw\np-vox-rw\np-other\np-expired\n"; return 0
            fi
            p="${AWS_PROFILE:-}"
            while [ $# -gt 0 ]; do
                if [ "$1" = "--profile" ]; then p="$2"; fi
                shift
            done
            case "$p" in
                p-scrm-ro) printf "111111111111\tarn:aws:sts::111111111111:assumed-role/scrm-readonly-ops/s\n" ;;
                p-scrm-rw) printf "111111111111\tarn:aws:sts::111111111111:assumed-role/scrm_admin/s\n" ;;
                p-vox-rw)  printf "222222222222\tarn:aws:iam::222222222222:user/hubers\n" ;;
                p-other)   printf "999999999999\tarn:aws:iam::999999999999:user/other\n" ;;
                *)         echo "Token has expired and refresh failed" >&2; return 255 ;;
            esac
        }
        source "$SRC" > /dev/null || exit 1
        cleanup() { rm -rf "$T"; }
    '

    local sh
    for sh in zsh bash; do
        ## --- resolve ro/rw, warn before write, refuse unknown/bad ---
        if SRC="$src" $sh -c "$prelude
            out=\$(awsid vox rw 2>&1) || exit 1
            echo \"\$out\" | grep -q 'WRITE-CAPABLE profile' || exit 1
            echo \"\$out\" | grep -q '222222222222  (vox (test))' || exit 1
            awsid vox rw > /dev/null 2>&1; [ \"\$AWS_PROFILE\" = p-vox-rw ] || exit 1
            out=\$(awsid scrm 2>&1) || exit 1
            echo \"\$out\" | grep -q 'WRITE-CAPABLE profile' && exit 1
            echo \"\$out\" | grep -q 'mode    : read-only' || exit 1
            awsid scrm > /dev/null 2>&1; [ \"\$AWS_PROFILE\" = p-scrm-ro ] || exit 1
            awsid nope > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid vox xx > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid vox ro > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid off > /dev/null; [ -z \"\${AWS_PROFILE:-}\" ] || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: ro/rw resolve, warn before write, unknown handle and bad mode refused"
        else
            fail_test "$sh: handle resolution broken"
        fi

        ## --- list comes from the table, not a hardcoded copy ---
        if SRC="$src" $sh -c "$prelude
            out=\$(awsid list 2>&1) || exit 1
            echo \"\$out\" | grep -q 'scrm rw .*WRITE .*111111111111 .*p-scrm-rw' || exit 1
            echo \"\$out\" | grep -q 'vox rw .*WRITE .*222222222222 .*p-vox-rw' || exit 1
            echo \"\$out\" | grep -q '= vox (test)' || exit 1
            echo \"\$out\" | grep -A1 '^  333333333333' | grep -q 'no-handle-yet' || exit 1
            [ \"\$(echo \"\$out\" | awk '{ if (length(\$0) > n) n = length(\$0) } END { print n }')\" -le 64 ] || exit 1
            echo \"\$out\" | grep -q 'a note line' || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: list shows handles, no-handle accounts and notes from the file"
        else
            fail_test "$sh: list output wrong"
        fi

        ## --- snapshot case: functions present, EVERY variable gone (Copilot 2026-09-21:
        ## --- clearing only the rows was not the real snapshot) -> reloads from disk ---
        if SRC="$src" $sh -c "$prelude
            cp \"\$AWSID_HANDLES_FILE\" \"\$HOME/.zsh/local/aws-handles.zsh.awsid-test\" 2>/dev/null
            unset AWSID_HANDLES_FILE _AWSID_ROWS _AWSID_ACCTS _AWSID_NOTES _AWSID_SSO_SESSION _AWSID_LOAD_ERRORS
            HOME=\"\$T\"; mkdir -p \"\$T/.zsh/local\"; cp \"\$T/handles.zsh\" \"\$T/.zsh/local/aws-handles.zsh\"; chmod 600 \"\$T/.zsh/local/aws-handles.zsh\"
            awsid scrm > /dev/null 2>&1 || exit 1
            [ \"\$AWS_PROFILE\" = p-scrm-ro ] || exit 1
            rm -f \"\$HOME/.zsh/local/aws-handles.zsh.awsid-test\"
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: functions-only snapshot (no variables at all) still finds and loads the handles file"
        else
            fail_test "$sh: functions-only snapshot cannot load handles"
        fi

        ## --- Copilot 2026-09-21: an `ro` handle on a write role is refused, not printed;
        ## --- a bad row anywhere fails the whole load; a loose file is refused ---
        if SRC="$src" $sh -c "$prelude
            echo 'awsid_handle liar ro p-scrm-rw 111111111111 x' >> \"\$AWSID_HANDLES_FILE\"; _AWSID_ROWS=''
            export AWS_PROFILE=before
            out=\$(awsid liar 2>&1); rc=\$?
            [ \$rc -eq 1 ] || exit 1
            echo \"\$out\" | grep -q -- \"-FAIL-  'liar' claims READ-ONLY but (p-scrm-rw) resolves to role 'scrm_admin'\" || exit 1
            [ \"\$AWS_PROFILE\" = before ] || exit 1
            echo 'awsid_handle stale rw p-scrm-ro 111111111111 x' >> \"\$AWSID_HANDLES_FILE\"; _AWSID_ROWS=''
            out=\$(awsid stale rw 2>&1) || exit 1
            echo \"\$out\" | grep -q -- \"-WARNING- 'stale rw' resolves to read-only role\" || exit 1
            awsid stale rw > /dev/null 2>&1 || exit 1
            [ \"\$AWS_PROFILE\" = p-scrm-ro ] || exit 1
            printf 'awsid_handle bad ro p 12 x\nawsid_handle good ro p-scrm-ro 111111111111 x\n' > \"\$AWSID_HANDLES_FILE\"; _AWSID_ROWS=''
            out=\$(awsid list 2>&1); rc=\$?
            [ \$rc -eq 1 ] || exit 1
            echo \"\$out\" | grep -q 'had 1 bad line(s); table discarded' || exit 1
            printf 'awsid_handle good ro p-scrm-ro 111111111111 x\nawsid_account 12 x\n' > \"\$AWSID_HANDLES_FILE\"; _AWSID_ROWS=''
            awsid list > /dev/null 2>&1; [ \$? -eq 1 ] || exit 1
            printf 'awsid_handle good ro p-scrm-ro 111111111111 x\n' > \"\$AWSID_HANDLES_FILE\"; chmod 664 \"\$AWSID_HANDLES_FILE\"; _AWSID_ROWS=''
            out=\$(awsid list 2>&1); rc=\$?
            [ \$rc -eq 1 ] || exit 1
            echo \"\$out\" | grep -q 'group- or world-writable; refusing' || exit 1
            chmod 600 \"\$AWSID_HANDLES_FILE\"; _AWSID_ROWS=''
            awsid list > /dev/null 2>&1 || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: ro-on-admin refused, rw-on-ro warned, bad row fails the load, loose file refused"
        else
            fail_test "$sh: mode enforcement / load strictness wrong"
        fi

        ## --- missing handles file: clear error, exit 1, nothing bound ---
        if SRC="$src" $sh -c "$prelude
            export AWSID_HANDLES_FILE=\"\$T/nope.zsh\"; _AWSID_ROWS=''
            out=\$(awsid scrm 2>&1); rc=\$?
            [ \$rc -eq 1 ] || exit 1
            echo \"\$out\" | grep -q 'no AWS handles defined' || exit 1
            [ -z \"\${AWS_PROFILE:-}\" ] || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: missing handles file -> -ERROR- and nothing bound"
        else
            fail_test "$sh: missing handles file not handled"
        fi

        ## --- check: all true -> PASS lines, exit 0 ---
        if SRC="$src" $sh -c "$prelude
            out=\$(awsid check 2>&1) || exit 1
            [ \"\$(echo \"\$out\" | grep -c -- '-PASS-')\" -eq 3 ] || exit 1
            echo \"\$out\" | grep -q -- '-FAIL-' && exit 1
            echo \"\$out\" | grep -q 'fails: 0' || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: check passes a true table"
        else
            fail_test "$sh: check failed a true table"
        fi

        ## --- check: catches a lying table (ro claim on a write role, wrong
        ## --- account, missing profile, expired login) ---
        if SRC="$src" $sh -c "$prelude
            {
                echo 'awsid_handle liar ro p-vox-rw 222222222222 x'
                echo 'awsid_handle acct rw p-other  123456789012 x'
                echo 'awsid_handle gone rw p-missing 111111111111 x'
                echo 'awsid_handle sso1 rw p-expired 111111111111 x'
                echo 'awsid_handle ok   rw p-scrm-rw 111111111111 x'
            } > \"\$AWSID_HANDLES_FILE\"
            aws() {
                if [ \"\$1 \$2\" = 'configure list-profiles' ]; then printf 'p-vox-rw\np-other\np-scrm-rw\np-expired\n'; return 0; fi
                p=''; while [ \$# -gt 0 ]; do [ \"\$1\" = --profile ] && p=\"\$2\"; shift; done
                case \"\$p\" in
                    p-vox-rw) printf '222222222222\tarn:aws:iam::222222222222:user/hubers\n' ;;
                    p-other)  printf '999999999999\tarn:aws:iam::999999999999:user/o\n' ;;
                    p-scrm-rw) printf '111111111111\tarn:aws:sts::111111111111:assumed-role/scrm_admin/s\n' ;;
                    *) echo 'Token has expired and refresh failed' >&2; return 255 ;;
                esac
            }
            _AWSID_ROWS=''
            out=\$(awsid check 2>&1); rc=\$?
            [ \$rc -eq 1 ] || exit 1
            echo \"\$out\" | grep -q -- '-FAIL-    liar: claims READ-ONLY but the live role is .user/hubers' || exit 1
            echo \"\$out\" | grep -q -- '-FAIL-    acct rw: table says account 123456789012, live says 999999999999' || exit 1
            echo \"\$out\" | grep -q -- \"-FAIL-    gone rw: profile 'p-missing' is not in\" || exit 1
            echo \"\$out\" | grep -q -- '-WARNING- sso1 rw: could not verify live (Token has expired' || exit 1
            echo \"\$out\" | grep -q -- '-PASS-    ok rw: p-scrm-rw -> 111111111111 scrm_admin' || exit 1
            echo \"\$out\" | grep -q 'fails: 3  warnings: 1' || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: check catches ro-claim lie, wrong account, missing profile, expired login"
        else
            fail_test "$sh: check missed a lying table"
        fi

        ## --- registration validates its input ---
        if SRC="$src" $sh -c "$prelude
            awsid_handle bad xx p 111111111111 label > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid_handle 'a b' ro p 111111111111 label > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid_handle short ro > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid_handle acct ro p 12345 label > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid_handle flag ro -x 111111111111 label > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid_handle sp ro 'p q' 111111111111 label > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            _awsid_load || exit 1
            awsid_handle scrm ro p-again 111111111111 dup > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid_handle nl ro p-nl 111111111111 \"\$(printf 'a\\nb')\" > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: awsid_handle rejects bad mode/name/profile/account, duplicates, newline labels"
        else
            fail_test "$sh: awsid_handle accepted bad input"
        fi

        ## --- bind verifies BEFORE export: wrong account or no auth -> nothing bound ---
        if SRC="$src" $sh -c "$prelude
            {
                echo 'awsid_handle liar rw p-other   123456789012 x'
                echo 'awsid_handle dead rw p-expired 111111111111 x'
                echo 'awsid_handle good ro p-scrm-ro 111111111111 x'
            } >> \"\$AWSID_HANDLES_FILE\"
            _AWSID_ROWS=''
            export AWS_PROFILE=before
            out=\$(awsid liar rw 2>&1); rc=\$?
            [ \$rc -eq 1 ] || exit 1
            echo \"\$out\" | grep -q -- '-FAIL-.*lands in account 999999999999, but the table says 123456789012' || exit 1
            [ \"\$AWS_PROFILE\" = before ] || exit 1
            out=\$(awsid dead rw 2>&1); rc=\$?
            [ \$rc -eq 1 ] || exit 1
            echo \"\$out\" | grep -q 'does not authenticate; nothing bound' || exit 1
            echo \"\$out\" | grep -q 'Token has expired' || exit 1
            [ \"\$AWS_PROFILE\" = before ] || exit 1
            awsid good > /dev/null 2>&1 || exit 1
            [ \"\$AWS_PROFILE\" = p-scrm-ro ] || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: wrong-account or unauthenticated handle is never bound; previous profile kept"
        else
            fail_test "$sh: bind exported before verifying"
        fi

        ## --- Cursor review 2026-09-21: off clears static keys too; check --strict;
        ## --- reserved words refused as handle names; ViewOnly counts as read-only ---
        if SRC="$src" $sh -c "$prelude
            export AWS_PROFILE=p-scrm-ro AWS_ACCESS_KEY_ID=AKIA AWS_SECRET_ACCESS_KEY=s AWS_SESSION_TOKEN=t AWS_DEFAULT_PROFILE=d
            out=\$(awsid off) || exit 1
            echo \"\$out\" | grep -q 'cleared: AWS_PROFILE AWS_DEFAULT_PROFILE AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN' || exit 1
            awsid off > /dev/null || exit 1
            [ -z \"\${AWS_PROFILE:-}\${AWS_ACCESS_KEY_ID:-}\${AWS_SECRET_ACCESS_KEY:-}\${AWS_SESSION_TOKEN:-}\${AWS_DEFAULT_PROFILE:-}\" ] || exit 1
            export AWS_ACCESS_KEY_ID=AKIA
            out=\$(awsid scrm 2>&1) || exit 1
            echo \"\$out\" | grep -q 'OUTRANK AWS_PROFILE' || exit 1
            unset AWS_ACCESS_KEY_ID
            echo 'awsid_handle sso2 rw p-expired 111111111111 x' >> \"\$AWSID_HANDLES_FILE\"; _AWSID_ROWS=''
            awsid check > /dev/null 2>&1 || exit 1
            out=\$(awsid check --strict 2>&1); [ \$? -eq 1 ] || exit 1
            echo \"\$out\" | grep -q -- '-FAIL-    --strict: 1 row(s) could not be verified' || exit 1
            awsid check --bogus > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid_handle list ro p-x 111111111111 x > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid_handle check ro p-x 111111111111 x > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            _awsid_role_is_ro AWSReservedSSO_ViewOnlyAccess_abc || exit 1
            _awsid_role_is_ro Readonly-Ops || exit 1
            _awsid_role_is_ro scrm-aws-access-ro || exit 1
            _awsid_role_is_ro team_ro || exit 1
            _awsid_role_is_ro scrm-aws-access-rw && exit 1
            _awsid_role_is_ro scrm-role && exit 1
            _awsid_role_is_ro build-pro && exit 1
            _awsid_role_is_ro scrm_admin && exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: off clears static keys, check --strict gates, reserved names refused, ViewOnly is ro"
        else
            fail_test "$sh: off/--strict/reserved/ViewOnly behaviour wrong"
        fi

        ## --- awsid with nothing bound checks the default chain live ---
        if SRC="$src" $sh -c "$prelude
            unset AWS_PROFILE
            out=\$(awsid 2>&1); rc=\$?
            [ \$rc -eq 1 ] || exit 1
            echo \"\$out\" | grep -q 'default credential chain' || exit 1
            aws() { printf '999999999999\tarn:aws:iam::999999999999:user/o\n'; }
            out=\$(awsid 2>&1) || exit 1
            echo \"\$out\" | grep -q 'account : 999999999999' || exit 1
            echo \"\$out\" | grep -q 'profile : <none, default chain>' || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: awsid with no profile bound still verifies the default chain live"
        else
            fail_test "$sh: unset AWS_PROFILE not verified"
        fi

        ## --- profile -> handle lookups (used by the prompt segment and preexec) ---
        if SRC="$src" $sh -c "$prelude
            _awsid_load || exit 1
            [ \"\$(_awsid_handle_for_profile p-vox-rw)\" = 'vox rw' ] || exit 1
            [ \"\$(_awsid_handle_for_profile p-scrm-ro)\" = 'scrm' ] || exit 1
            [ -z \"\$(_awsid_handle_for_profile p-raw)\" ] || exit 1
            _awsid_profile_known p-scrm-rw || exit 1
            _awsid_profile_known p-raw && exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: profile -> handle lookup, raw profile is unknown"
        else
            fail_test "$sh: profile -> handle lookup broken"
        fi

        ## --- awsid sso: no session -> 2; bad json -> 1; rendered from json:
        ## --- rows, missing profile commands, handle suggestions (ro for a
        ## --- ReadOnly permission set, poweruser preferred over admin) ---
        if SRC="$src" $sh -c "$prelude
            awsid sso > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid sso fake --from-json \"\$T/none.json\" > /dev/null 2>&1; [ \$? -eq 1 ] || exit 1
            export AWS_CONFIG_FILE=\"\$T/config\"
            printf '[sso-session fake]\nsso_start_url = https://x.awsapps.com/start\nsso_region = us-west-2\n[profile p-scrm-rw]\nsso_session = fake\nsso_account_id = 111111111111\nsso_role_name = AWSAdministratorAccess\n' > \"\$AWS_CONFIG_FILE\"
            printf '[{\"accountId\":\"111111111111\",\"accountName\":\"acct-one\",\"roles\":[\"AWSAdministratorAccess\"]},{\"accountId\":\"444444444444\",\"accountName\":\"aip-tenants-foo\",\"roles\":[\"AWSAdministratorAccess\",\"AWSPowerUserAccess\"]},{\"accountId\":\"555555555555\",\"accountName\":\"bar\",\"roles\":[\"AWSReadOnlyAccess\"]}]' > \"\$T/sso.json\"
            out=\$(awsid sso fake --from-json \"\$T/sso.json\" 2>&1) || exit 1
            echo \"\$out\" | grep -q '111111111111  acct-one' || exit 1
            echo \"\$out\" | grep -A3 '111111111111  acct-one' | grep -q 'profile: p-scrm-rw' || exit 1
            echo \"\$out\" | grep -A3 '111111111111  acct-one' | grep -q 'handle:  scrm, scrm rw' || exit 1
            echo \"\$out\" | grep -A3 '444444444444  aip-tenants-foo' | grep -q 'profile: -- none --' || exit 1
            echo \"\$out\" | grep -A3 '444444444444  aip-tenants-foo' | grep -q 'handle:  -- none --' || exit 1
            echo \"\$out\" | grep -q \"sso_account_id '444444444444' --profile '444444444444_poweruser'\" || exit 1
            echo \"\$out\" | grep -q \"sso_role_name 'AWSAdministratorAccess' --profile '444444444444_admin'\" || exit 1
            echo \"\$out\" | grep -q \"region 'us-west-2' --profile '555555555555_readonly'\" || exit 1
            echo \"\$out\" | grep -q 'awsid_handle foo .* rw 444444444444_poweruser .* 444444444444 \"aip-tenants-foo\"' || exit 1
            echo \"\$out\" | grep -q 'awsid_handle bar .* ro 555555555555_readonly .* 555555555555 \"bar\"' || exit 1
            echo \"\$out\" | grep -q \"sso_account_id '111111111111'\" && exit 1
            awsid sso fake --from-json > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid sso fake extra > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: awsid sso renders accounts, missing-profile commands, handle suggestions"
        else
            fail_test "$sh: awsid sso output wrong"
        fi
    done

    ## --- installed copy is loaded exactly once by a fresh interactive zsh ---
    if [[ -f "$HOME/.zsh/aws-identity.zsh" ]]; then
        local n
        n=$(NO_TMUX=1 zsh -ic 'whence -w awsid' 2>/dev/null | grep -c 'awsid: function')
        if [[ "$n" -eq 1 ]]; then
            pass_test "installed aws-identity.zsh defines awsid in a fresh interactive zsh"
        else
            fail_test "fresh interactive zsh does not define awsid (count=$n)"
        fi
    else
        skip_test "aws-identity.zsh not installed yet (run ./setup.sh --yes)"
    fi

    ## --- the installer's handles template: parses in both shells, defines NO
    ## --- handle (every row is a comment), and loads through awsid as "no handles"
    ## --- rather than as an error, so a fresh Mac gets a clean `awsid list` ---
    local tpl="$DEVTOOLS_DIR/terminal-config/home/.zsh/local/aws-handles.zsh.template"
    if [[ -f "$tpl" ]] && zsh -n "$tpl" > /dev/null 2>&1 && bash -n "$tpl" > /dev/null 2>&1 \
       && ! grep -qE '^[[:space:]]*awsid_(handle|account|sso_session)' "$tpl" \
       && grep -qE '^## awsid_handle team ro team-ro' "$tpl"; then
        pass_test "handles template parses in zsh and bash and defines no handle"
    else
        fail_test "handles template missing, does not parse, or defines a live handle"
    fi
    if grep -q 'mkdir -p ~/.zsh/local' "$DEVTOOLS_DIR/terminal-config/INSTALL.sh" \
       && grep -q 'if \[ ! -f ~/.zsh/local/aws-handles.zsh \]' "$DEVTOOLS_DIR/terminal-config/INSTALL.sh"; then
        pass_test "INSTALL.sh creates ~/.zsh/local and copies the template only when no handles file exists"
    else
        fail_test "INSTALL.sh does not create ~/.zsh/local guarded by an existing-file check"
    fi
}
