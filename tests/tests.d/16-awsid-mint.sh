#!/bin/zsh
# ============================================================================
# awsid mint Tests — 1-hour READ-ONLY keys, never the long-lived one
# ============================================================================
## Stubs `aws` and `ssh`, so nothing touches ~/.aws, STS or the network. Every
## refusal is proven with a planted bad case (rw, a non -ro role, an AKIA key,
## the wrong account), because a guard nobody has seen fire is not a guard.
## Runs under zsh AND bash 3.2, like 14-aws-identity.sh.

test_awsid_mint() {
    step "awsid mint (read-only temporary keys)"

    local src="$DEVTOOLS_DIR/terminal-config/home/.zsh/aws-identity.zsh"

    local prelude='
        T=$(mktemp -d)
        export AWSID_HANDLES_FILE="$T/handles.zsh"
        export AWSID_REAL_CONFIG="$T/real-config" AWSID_REAL_CREDENTIALS="$T/real-creds"
        export AWSID_AI_DIR="$T/ai"
        {
            echo "awsid_handle scrm ro p-scrm-ro 111111111111 scrm-it"
            echo "awsid_handle scrm rw p-scrm-rw 111111111111 scrm-it"
            echo "awsid_handle bad  ro p-bad-ro  111111111111 planted-admin-role"
            echo "awsid_handle akia ro p-akia-ro 111111111111 planted-long-lived-key"
            echo "awsid_handle road ro p-road-ro 111111111111 no-role-on-this-mac"
            echo "awsid_mint_host studio-test"
        } > "$AWSID_HANDLES_FILE"
        chmod 600 "$AWSID_HANDLES_FILE"
        GOOD="ASIAFAKE123	SeCrEt/abc+	ToKeN=	2026-09-24T20:00:00+00:00"
        aws() {
            local p="" f="" arn=""
            case "$1 $2" in
                "configure get")
                    f="$3"; shift 3
                    while [ $# -gt 0 ]; do [ "$1" = "--profile" ] && p="$2"; shift; done
                    echo "${AWS_CONFIG_FILE:-unset}" >> "$T/cfg-seen"
                    case "$p:$f" in
                        p-scrm-ro:role_arn) echo "arn:aws:iam::111111111111:role/scrm-aws-access-ro" ;;
                        p-bad-ro:role_arn)  echo "arn:aws:iam::111111111111:role/scrm_admin" ;;
                        p-akia-ro:role_arn) echo "arn:aws:iam::111111111111:role/akia-ro" ;;
                        p-*-ro:source_profile) echo "hub" ;;
                        p-scrm-ro:region) echo "us-west-2" ;;
                        *) return 1 ;;
                    esac ;;
                "sts assume-role")
                    while [ $# -gt 0 ]; do [ "$1" = "--role-arn" ] && arn="$2"; shift; done
                    case "$arn" in
                        */akia-ro) printf "AKIALONGLIVED\tSeCrEt\tToKeN\t2026-09-24T20:00:00+00:00\n" ;;
                        *) printf "%s\n" "$GOOD" ;;
                    esac ;;
                "sts get-caller-identity")
                    [ "${AWS_ACCESS_KEY_ID:-}" = ASIAFAKE123 ] || return 255
                    printf "%s\tarn:aws:sts::%s:assumed-role/%s/s\n" "${STS_ACCT:-111111111111}" "${STS_ACCT:-111111111111}" "${STS_ROLE:-scrm-aws-access-ro}" ;;
                *) return 1 ;;
            esac
        }
        ssh() { printf "%s\n" "$*" > "$T/ssh-called"; printf "%s\n" "$GOOD"; }
        source "$SRC" > /dev/null || exit 1
        cleanup() { rm -rf "$T"; }
    '

    local sh
    for sh in zsh bash; do
        ## --- happy path: temp key exported, profile unset, secret never printed ---
        if SRC="$src" $sh -c "$prelude
            export AWS_PROFILE=something-else
            out=\$(awsid mint scrm 2>&1) || exit 1
            awsid mint scrm > /dev/null 2>&1 || exit 1
            [ \"\$AWS_ACCESS_KEY_ID\" = ASIAFAKE123 ] || exit 1
            [ \"\$AWS_SESSION_TOKEN\" = ToKeN= ] || exit 1
            [ -z \"\${AWS_PROFILE:-}\" ] || exit 1
            [ \"\$AWSID_MINT_HANDLE\" = scrm ] || exit 1
            echo \"\$out\" | grep -q -- '-PASS- .scrm. read-only, temporary' || exit 1
            echo \"\$out\" | grep -q 'SeCrEt' && exit 1
            awsid off > /dev/null; [ -z \"\${AWS_ACCESS_KEY_ID:-}\${AWSID_MINT_HANDLE:-}\" ] || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: mint exports a temp key, unsets AWS_PROFILE, never prints the secret; off clears it"
        else
            fail_test "$sh: mint happy path broken"
        fi

        ## --- mint reads the REAL config even when AWS_CONFIG_FILE points elsewhere ---
        if SRC="$src" $sh -c "$prelude
            export AWS_CONFIG_FILE=\"\$T/ai/config\"
            awsid mint scrm > /dev/null 2>&1 || exit 1
            grep -qv \"^\$T/real-config\\\$\" \"\$T/cfg-seen\" && exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: mint always reads the real ~/.aws/config (no recursion through the AI config)"
        else
            fail_test "$sh: mint read AWS_CONFIG_FILE instead of the real config"
        fi

        ## --- refusals: rw, a non -ro role, an AKIA key, wrong account, wrong role ---
        if SRC="$src" $sh -c "$prelude
            awsid mint scrm rw > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            awsid mint bad  > /dev/null 2>&1 && exit 1
            awsid mint akia > /dev/null 2>&1 && exit 1
            STS_ACCT=999999999999 awsid mint scrm > /dev/null 2>&1 && exit 1
            STS_ROLE=scrm-aws-access-rw awsid mint scrm > /dev/null 2>&1 && exit 1
            awsid mint nope > /dev/null 2>&1; [ \$? -eq 2 ] || exit 1
            [ -z \"\${AWS_ACCESS_KEY_ID:-}\" ] || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: mint refuses rw, a non -ro role, an AKIA key, wrong account and wrong live role"
        else
            fail_test "$sh: a planted bad mint was NOT refused"
        fi

        ## --- no key here: asks the mint host over ssh; no host -> refused ---
        if SRC="$src" $sh -c "$prelude
            awsid mint road > /dev/null 2>&1 || exit 1
            [ \"\$(cat \"\$T/ssh-called\")\" = '-o BatchMode=yes -o ConnectTimeout=10 studio-test awsid mint road --raw' ] || exit 1
            [ \"\$AWS_ACCESS_KEY_ID\" = ASIAFAKE123 ] || exit 1
            awsid off > /dev/null; _AWSID_MINT_HOST=''
            awsid mint road > /dev/null 2>&1 && exit 1
            [ -z \"\${AWS_ACCESS_KEY_ID:-}\" ] || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: with no local role, mint asks awsid_mint_host over ssh; with no host it refuses"
        else
            fail_test "$sh: remote mint path broken"
        fi

        ## --- --json is credential_process shape ---
        if SRC="$src" $sh -c "$prelude
            j=\$(awsid mint scrm --json 2>/dev/null) || exit 1
            printf '%s' \"\$j\" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d[\"Version\"]==1 and d[\"AccessKeyId\"]==\"ASIAFAKE123\" and d[\"Expiration\"]' || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: mint --json is valid credential_process JSON"
        else
            fail_test "$sh: mint --json malformed"
        fi

        ## --- --ai-setup: ro profiles only, mode 600, credential_process per profile ---
        if SRC="$src" $sh -c "$prelude
            awsid mint --ai-setup > /dev/null 2>&1 || exit 1
            c=\"\$T/ai/config\"
            grep -q '^\[profile p-scrm-ro\]' \"\$c\" || exit 1
            grep -q '^credential_process = /bin/zsh -c \"awsid mint scrm --json\"' \"\$c\" || exit 1
            grep -q '^region = us-west-2' \"\$c\" || exit 1
            grep -q 'p-scrm-rw' \"\$c\" && exit 1
            grep -q 'p-road-ro' \"\$c\" && exit 1
            [ \"\$(stat -f %Lp \"\$c\")\" = 600 ] || exit 1
            [ \"\$(stat -f %Lp \"\$T/ai\")\" = 700 ] || exit 1
            cleanup; exit 0
        " 2>/dev/null; then
            pass_test "$sh: --ai-setup writes ro-only credential_process profiles, dir 700 / file 600"
        else
            fail_test "$sh: --ai-setup output wrong"
        fi
    done

    ## --- a bad awsid_mint_host line fails the load ---
    if SRC="$src" zsh -c '
        T=$(mktemp -d); export AWSID_HANDLES_FILE="$T/h.zsh"
        echo "awsid_handle scrm ro p 111111111111 x" > "$AWSID_HANDLES_FILE"
        echo "awsid_mint_host \"bad host;rm\"" >> "$AWSID_HANDLES_FILE"; chmod 600 "$AWSID_HANDLES_FILE"
        source "$SRC" > /dev/null
        awsid list > /dev/null 2>&1 && exit 1
        rm -rf "$T"; exit 0
    ' 2>/dev/null; then
        pass_test "a malformed awsid_mint_host line fails the handles load"
    else
        fail_test "a malformed awsid_mint_host line was accepted"
    fi
}
