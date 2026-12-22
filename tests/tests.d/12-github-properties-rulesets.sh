#!/bin/zsh
# ============================================================================
# GitHub Toolkit Tests — ghprop, ghruleset, ghaudit (GHE fronting)
# ============================================================================
## Every test stubs gh/_gh_admin as shell functions. Nothing here touches the
## network or the audit log; mutations are exercised only through --dry-run.

test_github_properties_rulesets() {
    step "GitHub Toolkit: ghprop / ghruleset / ghaudit"

    local source_toolkit_file="$DEVTOOLS_DIR/terminal-config/home/.zsh/github-cli-toolkit.zsh"
    local mods="$DEVTOOLS_DIR/terminal-config/home/.zsh/github-toolkit.d"

    ## --- the REAL _gh_admin picks the right token (2026-12-22) ---
    ## Every other case here stubs _gh_admin, which is how a gh-auth profile
    ## falling through to a dead ~/.gh-admin-token went unseen for months.
    ## Fake HOME; gh is stubbed to print which token it was handed.
    ## Token values come from files, never literals (they are fixtures).
    local adm_out
    adm_out=$(zsh -c "
        export HOME=\"\$(mktemp -d)\"
        source \"$source_toolkit_file\" >/dev/null 2>&1
        gh() { print -r -- \"tok=\${GH_TOKEN:-none}\"; }
        print -r -- legacy-file > \"\$HOME/.gh-admin-token\"; chmod 600 \"\$HOME/.gh-admin-token\"
        print -r -- profile-file > \"\$HOME/prof-tok\"; chmod 600 \"\$HOME/prof-tok\"
        export GH_TOKEN=\"\$(print -r -- shell-bound)\"
        ## A: gh-auth profile uses the shell's binding even with the legacy file present
        src=gh-auth; GH_PROFILE_TOKEN=\"\$src\"; print -r -- \"A \$(_gh_admin api user)\"
        ## B: no profile, no legacy file: the shell's binding, not an error
        unset GH_PROFILE_TOKEN; rm \"\$HOME/.gh-admin-token\"; print -r -- \"B \$(_gh_admin api user)\"
        ## C: no profile, legacy file present: still honored (other users)
        print -r -- legacy-file > \"\$HOME/.gh-admin-token\"; chmod 600 \"\$HOME/.gh-admin-token\"
        print -r -- \"C \$(_gh_admin api user)\"
        ## D: a profile with its own file source wins
        GH_PROFILE_TOKEN=\"file:\$HOME/prof-tok\"; print -r -- \"D \$(_gh_admin api user)\"
    " 2>&1)
    if [[ "$adm_out" == *"A tok=shell-bound"* && "$adm_out" == *"B tok=shell-bound"* \
       && "$adm_out" == *"C tok=legacy-file"* && "$adm_out" == *"D tok=profile-file"* ]]; then
        pass_test "_gh_admin: gh-auth profile and no-file use the shell's ghid binding; file sources still win"
    else
        fail_test "_gh_admin picked the wrong token: $(print -r -- "$adm_out" | tr '\n' ' ')"
    fi

    for f in 10-properties.zsh 11-rulesets.zsh; do
        if [[ -f "$mods/$f" ]] && zsh -n "$mods/$f" > /dev/null 2>&1; then
            pass_test "$f exists and passes zsh -n"
        else
            fail_test "$f missing or fails zsh -n"
        fi
    done

    ## A prelude every case sources: toolkit + offline stubs.
    local prelude="
        source \"$source_toolkit_file\"
        gh() {
            case \"\$*\" in
                *'rulesets?per_page'*) echo '[{\"id\":42,\"name\":\"scrm-baseline\",\"enforcement\":\"evaluate\",\"target\":\"branch\"}]' ;;
                *'rulesets/42'*)       echo '{\"id\":42,\"node_id\":\"N\",\"name\":\"scrm-baseline\",\"enforcement\":\"evaluate\",\"target\":\"branch\",\"rules\":[{\"type\":\"deletion\"}],\"conditions\":{},\"created_at\":\"t\",\"updated_at\":\"t\",\"_links\":{},\"source\":\"x\",\"source_type\":\"Repository\"}' ;;
                *) echo '[]' ;;
            esac
        }
        _gh_admin() { gh \"\$@\"; }
        _gh_check() { return 0; }
        _gh_audit_log() { echo \"AUDIT-WRITE \$*\" >&2; return 0; }
    "

    ## --- ghprop: schema-set builds the exact API body ---
    if zsh -c "$prelude
        out=\$(ghprop schema-set alvaria-bu tier --type single_select --required true --default normal --allowed-values critical,high,normal --dry-run | sed 1d)
        [[ \"\$(echo \"\$out\" | jq -r '.properties[0].property_name')\" == 'tier' ]] || exit 1
        [[ \"\$(echo \"\$out\" | jq -r '.properties[0].value_type')\" == 'single_select' ]] || exit 1
        [[ \"\$(echo \"\$out\" | jq -r '.properties[0].required')\" == 'true' ]] || exit 1
        [[ \"\$(echo \"\$out\" | jq -r '.properties[0].default_value')\" == 'normal' ]] || exit 1
        [[ \"\$(echo \"\$out\" | jq -r '.properties[0].allowed_values | length')\" == '3' ]] || exit 1
    " > /dev/null 2>&1; then
        pass_test "ghprop schema-set --dry-run builds the PATCH body (type/required/default/allowed)"
    else
        fail_test "ghprop schema-set --dry-run body is wrong"
    fi

    ## --- ghprop: default is dropped when required=false (GitHub 422 rule) ---
    if zsh -c "$prelude
        out=\$(ghprop schema-set o n --default x --dry-run)
        echo \"\$out\" | grep -q 'skipped' || exit 1
        echo \"\$out\" | sed 1,2d | jq -e '.properties[0] | has(\"default_value\") | not' > /dev/null || exit 1
    " > /dev/null 2>&1; then
        pass_test "ghprop schema-set drops --default unless --required true"
    else
        fail_test "ghprop schema-set kept a default with required=false"
    fi

    ## --- ghprop: rejects bad --type / --required ---
    if zsh -c "$prelude
        ghprop schema-set o n --type bogus > /dev/null 2>&1 && exit 1
        ghprop schema-set o n --required maybe > /dev/null 2>&1 && exit 1
        exit 0
    " > /dev/null 2>&1; then
        pass_test "ghprop schema-set rejects invalid --type and --required"
    else
        fail_test "ghprop schema-set accepted an invalid flag value"
    fi

    ## --- ghprop: bulk-set from --repos, and from --payload file ---
    if zsh -c "$prelude
        out=\$(ghprop bulk-set alvaria-bu tier normal --repos a,b,c --dry-run | sed 1d)
        [[ \"\$(echo \"\$out\" | jq -r '.repository_names | length')\" == '3' ]] || exit 1
        [[ \"\$(echo \"\$out\" | jq -r '.properties[0].value')\" == 'normal' ]] || exit 1
        f=\$(mktemp); echo '{\"repository_names\":[\"z\"],\"properties\":[{\"property_name\":\"p\",\"value\":\"v\"}]}' > \"\$f\"
        out=\$(ghprop bulk-set alvaria-bu --payload \"\$f\" --dry-run | sed 1d)
        [[ \"\$(echo \"\$out\" | jq -r '.repository_names[0]')\" == 'z' ]] || exit 1
        rm -f \"\$f\"
        ghprop bulk-set alvaria-bu tier --dry-run > /dev/null 2>&1 && exit 1
        exit 0
    " > /dev/null 2>&1; then
        pass_test "ghprop bulk-set builds from --repos or --payload, and refuses incomplete args"
    else
        fail_test "ghprop bulk-set body/arg handling failed"
    fi

    ## --- ghprop: repo-set never guesses arrays; --multi splits; org target refused ---
    if zsh -c "$prelude
        out=\$(ghprop repo-set alvaria-bu/x tags a,b --dry-run | sed 1d)
        [[ \"\$(echo \"\$out\" | jq -r '.properties[0].value | type')\" == 'string' ]] || exit 1
        out=\$(ghprop repo-set alvaria-bu/x tags a,b --multi --dry-run | sed 1d)
        [[ \"\$(echo \"\$out\" | jq -r '.properties[0].value | type')\" == 'array' ]] || exit 1
        out=\$(ghprop repo-set --dry-run alvaria-bu/x team scrm | sed 1d)
        [[ \"\$(echo \"\$out\" | jq -r '.properties[0].value')\" == 'scrm' ]] || exit 1
        ghprop repo-set alvaria-bu team scrm --dry-run > /dev/null 2>&1 && exit 1
        exit 0
    " > /dev/null 2>&1; then
        pass_test "ghprop repo-set: comma stays a string, --multi splits, flags anywhere, org target refused"
    else
        fail_test "ghprop repo-set value shaping failed"
    fi

    ## --- ghprop: a --dry-run in the VALUE slot must not write (was a real PATCH of '--dry-run') ---
    if zsh -c "$prelude
        err=\$( { ghprop repo-set alvaria-bu/x tier --dry-run; } 2>&1 >/dev/null )
        echo \"\$err\" | grep -q 'AUDIT-WRITE' && exit 1
        ghprop repo-set alvaria-bu/x tier --dry-run > /dev/null 2>&1 && exit 1
        exit 0
    " > /dev/null 2>&1; then
        pass_test "ghprop repo-set with a missing value and --dry-run refuses instead of writing"
    else
        fail_test "ghprop repo-set wrote the literal --dry-run as a value"
    fi

    ## --- empty target: git remote beats the profile org; profile org only outside a repo ---
    if zsh -c "$prelude
        cd \"$DEVTOOLS_DIR\"
        GH_PROFILE_ORG=someorg _gh_parse_target '' 2>/dev/null || exit 1
        [[ \"\$_GH_SCOPE\" == repo && \"\$_GH_TARGET_LABEL\" == */hubers-devtools-system ]] || exit 1
        cd /tmp
        GH_PROFILE_ORG=someorg _gh_parse_target '' 2>/dev/null || exit 1
        [[ \"\$_GH_SCOPE\" == org && \"\$_GH_TARGET_LABEL\" == someorg ]] || exit 1
        exit 0
    " > /dev/null 2>&1; then
        pass_test "empty target means the current git repo; the profile org is only the fallback outside a repo"
    else
        fail_test "empty-target resolution still prefers the profile org inside a repo"
    fi

    ## --- ghruleset: path resolution for org vs repo ---
    if zsh -c "$prelude
        _gh_ruleset_path alvaria-bu   || exit 1; [[ \"\$_GH_RS_PATH\" == '/orgs/alvaria-bu/rulesets' ]] || exit 1
        _gh_ruleset_path alvaria-bu/x || exit 1; [[ \"\$_GH_RS_PATH\" == '/repos/alvaria-bu/x/rulesets' ]] || exit 1
        _gh_ruleset_path a/b/c 2> /dev/null && exit 1
        exit 0
    " > /dev/null 2>&1; then
        pass_test "ghruleset target → org/repo API path"
    else
        fail_test "ghruleset target resolution failed"
    fi

    ## --- ghruleset: name → id, numeric passthrough, unknown name fails, duplicate name refused ---
    if zsh -c "$prelude
        _gh_ruleset_path alvaria-bu/x
        [[ \"\$_GH_RS_LIST_QS\" == *includes_parents=false* ]] || exit 1
        _gh_ruleset_path alvaria-bu
        [[ \"\$_GH_RS_LIST_QS\" != *includes_parents* ]] || exit 1
        _gh_ruleset_path alvaria-bu/x
        _gh_ruleset_resolve_id scrm-baseline || exit 1; [[ \"\$_GH_RS_ID\" == '42' ]] || exit 1
        _gh_ruleset_resolve_id 7 || exit 1;             [[ \"\$_GH_RS_ID\" == '7' ]]  || exit 1
        _gh_ruleset_resolve_id nope > /dev/null 2>&1 && exit 1
        ## two rulesets with the same name: refuse rather than head -1
        gh() { case \"\$*\" in *'rulesets?per_page'*) echo '[{\"id\":1,\"name\":\"dup\"},{\"id\":2,\"name\":\"dup\"}]' ;; *) echo '[]' ;; esac; }
        _gh_ruleset_resolve_id dup > /dev/null 2>&1 && exit 1
        exit 0
    " > /dev/null 2>&1; then
        pass_test "ghruleset: repo listings exclude inherited rulesets, name→id, ids pass through, duplicate names refused"
    else
        fail_test "ghruleset id resolution or parent-exclusion failed"
    fi

    ## --- ghruleset: export strips server-side fields; apply sees existing → UPDATE ---
    if zsh -c "$prelude
        out=\$(ghruleset export alvaria-bu/x scrm-baseline)
        for k in id node_id created_at updated_at _links source source_type; do
            echo \"\$out\" | jq -e \"has(\\\"\$k\\\") | not\" > /dev/null || exit 1
        done
        ## allow-list: only these keys can ever reach a PUT
        [[ \"\$(echo \"\$out\" | jq -r 'keys | join(\",\")')\" == 'conditions,enforcement,name,rules,target' ]] || exit 1
        ## a backslash in a rule pattern must survive the clean step (printf path, not echo)
        fx='{\"id\":1,\"name\":\"n\",\"rules\":[{\"type\":\"p\",\"parameters\":{\"pattern\":\"^JIRA-\\\\d+\"}}]}'
        printf '%s\n' \"\$fx\" | _gh_ruleset_clean | jq -e '.rules[0].parameters.pattern == \"^JIRA-\\\\d+\"' > /dev/null || exit 1
        [[ \"\$(echo \"\$out\" | jq -r .name)\" == 'scrm-baseline' ]] || exit 1
        f=\$(mktemp); echo \"\$out\" > \"\$f\"
        ghruleset apply alvaria-bu/x \"\$f\" --dry-run | grep -q 'UPDATE .*PUT /repos/alvaria-bu/x/rulesets/42' || exit 1
        echo \"\$out\" | jq '.name=\"brand-new\"' > \"\$f\"
        ghruleset apply alvaria-bu/x \"\$f\" --dry-run | grep -q 'CREATE .*POST /repos/alvaria-bu/x/rulesets' || exit 1
        echo '{\"rules\":[]}' > \"\$f\"
        ghruleset apply alvaria-bu/x \"\$f\" --dry-run > /dev/null 2>&1 && exit 1
        rm -f \"\$f\"
        exit 0
    " > /dev/null 2>&1; then
        pass_test "ghruleset export is re-applyable; apply picks UPDATE vs CREATE by name; no-name refused"
    else
        fail_test "ghruleset export/apply round trip failed"
    fi

    ## --- ghruleset: enforce validates level and reports the transition ---
    if zsh -c "$prelude
        ghruleset enforce alvaria-bu/x scrm-baseline active --dry-run | grep -q 'evaluate → active' || exit 1
        ghruleset enforce alvaria-bu/x scrm-baseline loud --dry-run > /dev/null 2>&1 && exit 1
        exit 0
    " > /dev/null 2>&1; then
        pass_test "ghruleset enforce --dry-run shows was→now and rejects bad levels"
    else
        fail_test "ghruleset enforce validation failed"
    fi

    ## --- dry-run never writes the audit log ---
    if zsh -c "$prelude
        err=\$( { ghprop schema-set o n --dry-run; ghruleset enforce alvaria-bu/x 42 active --dry-run; ghprop bulk-set o p v --repos a --dry-run; } 2>&1 >/dev/null )
        echo \"\$err\" | grep -q 'AUDIT-WRITE' && exit 1
        exit 0
    " > /dev/null 2>&1; then
        pass_test "--dry-run makes no audit-log write (ghprop, ghruleset)"
    else
        fail_test "a --dry-run path wrote to the audit log"
    fi

    ## --- GHE script fronting: found vs missing, and the ghaudit dispatch ---
    if zsh -c "$prelude
        d=\$(mktemp -d); mkdir -p \"\$d/audits\"; printf '#!/bin/bash\necho GHE-STUB \$*\n' > \"\$d/audits/audit-deploy-keys.sh\"
        export GH_GHE_BUILDOUT=\"\$d\"
        [[ \"\$(_gh_ghe_script audits/audit-deploy-keys.sh)\" == \"\$d/audits/audit-deploy-keys.sh\" ]] || exit 1
        _gh_ghe_script audits/nope.sh > /dev/null 2>&1 && exit 1
        ghaudit keys --json | grep -q 'GHE-STUB --json' || exit 1
        ghaudit apps > /dev/null 2>&1 && exit 1     # not stubbed in \$d → must fail, not hang
        ghaudit help > /dev/null || exit 1
        ghaudit bogus > /dev/null 2>&1 && exit 1
        rm -rf \"\$d\"
        exit 0
    " > /dev/null 2>&1; then
        pass_test "GHE fronting: _gh_ghe_script honours GH_GHE_BUILDOUT; ghaudit keys/apps/help dispatch correctly"
    else
        fail_test "GHE script fronting or ghaudit dispatch failed"
    fi

    ## --- help screens list every subcommand and mention the audit log ---
    if zsh -c "$prelude
        for sc in schema-list schema-get schema-set schema-delete repo-list repo-set bulk-set; do ghprop 2>&1 | grep -q \"\$sc\" || exit 1; done
        for sc in list show export apply delete enforce reconcile; do ghruleset 2>&1 | grep -q \"  \$sc \" || exit 1; done
        ghhelp | grep -q 'ghprop schema-set' || exit 1
        ghhelp | grep -q 'ghruleset enforce' || exit 1
        ghhelp | grep -q 'ghaudit keys' || exit 1
        exit 0
    " > /dev/null 2>&1; then
        pass_test "ghprop/ghruleset help and ghhelp list every subcommand"
    else
        fail_test "a subcommand is missing from help text"
    fi
}
