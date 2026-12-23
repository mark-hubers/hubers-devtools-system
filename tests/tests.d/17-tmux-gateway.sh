#!/bin/zsh
# ============================================================================
# tmux Tests — tmux is OPT-IN: a new tab starts none, `tat` starts one
# ============================================================================
## 2026-12-23: the auto-attach is gone (Mark's call). From 2026-09-09 every
## plain iTerm2 shell ran `tmux -CC new-session -A -s main`. It broke new
## windows on 11-02, lost the session on 12-22 (17 gateways after a reboot),
## and on 12-23 opened a tmux window by itself that was gone 12 seconds later.
##
## What these tests pin:
##   - _devtools_tmux-persist.zsh only defines functions. Sourcing it, as a new
##     iTerm2 tab does, starts no tmux and prints nothing.
##   - The INSTALLED shell does the same (real ~/.zshrc on a real pty).
##   - `tat <name>` still starts a session with a control client, and still
##     refuses a second gateway on a session that has one.
##
## Nothing here touches the real tmux server: every case runs with TMUX_TMPDIR
## pointed at a throwaway dir.

## One shell, one call. Prints the return code of the named function.
_tgw_call() {
    local file="$1" fn="$2" name="$3" sandbox="$4"
    env -u TMUX TMUX_TMPDIR="$sandbox" \
        zsh -c 'source "$1"; "$2" "$3"; echo $?' _ "$file" "$fn" "$name" 2>&1
}

## Start a shell on a REAL pty, the way iTerm2 starts a tab: TERM_PROGRAM is
## iTerm.app, no TMUX, no NO_TMUX, no SSH. tmux, if anything starts it, lands
## on a private server under $1.
##   $1 sandbox dir   $2 file for the shell to see as $GW_SRC
##   $3 the command line zpty runs. It must end by writing $GW_DONE
##   $4 how many 0.1 s ticks to wait
## Stops waiting when the shell finishes or a control client shows up.
## Prints: ran=yes|no sessions=[a,b] control=[1] output=[what the pty showed]
_tgw_pty_start() {
    local sandbox="$1" file="$2" line="$3" ticks="${4:-50}"
    mkdir -p "$sandbox"
    (
        zmodload zsh/zpty 2>/dev/null || { echo "no-zpty"; exit 0; }
        export TERM_PROGRAM=iTerm.app TMUX_TMPDIR="$sandbox" XDG_CACHE_HOME="$sandbox/cache"
        export GW_SRC="$file" GW_DONE="$sandbox/done"
        unset TMUX NO_TMUX SSH_CONNECTION SSH_TTY DEVTOOLS_NO_AUTORELOAD
        rm -f "$GW_DONE"
        local n=0 chunk="" seen="" names="" ctl="" s
        zpty gwstart "$line"
        while (( n < ticks )); do
            while zpty -r -t gwstart chunk 2>/dev/null; do seen+="$chunk"; done
            [[ -e "$GW_DONE" ]] && break
            names=$(tmux list-sessions -F '#{session_name}' 2>/dev/null)
            ctl=""
            for s in ${(f)names}; do
                ctl+=$(tmux list-clients -t "=$s" -F '#{client_control_mode}' 2>/dev/null)
            done
            [[ "$ctl" == *1* ]] && break
            sleep 0.1
            (( n++ ))
        done
        while zpty -r -t gwstart chunk 2>/dev/null; do seen+="$chunk"; done
        names=$(tmux list-sessions -F '#{session_name}' 2>/dev/null)
        ctl=""
        for s in ${(f)names}; do
            ctl+=$(tmux list-clients -t "=$s" -F '#{client_control_mode}' 2>/dev/null)
        done
        echo "ran=$([[ -e "$GW_DONE" ]] && echo yes || echo no) sessions=[${names//$'\n'/,}] control=[${ctl//$'\n'/}] output=[${seen//[$'\r\n']/}]"
        tmux kill-server 2>/dev/null
        zpty -d gwstart 2>/dev/null
    )
}

test_tmux_gateway() {
    step "tmux is opt-in (a new tab starts none; tat starts one)"

    local src="$DEVTOOLS_DIR/terminal-config/home/.zsh/extensions.d/_devtools_tmux-persist.zsh"

    if [[ -f "$src" ]] && zsh -n "$src" > /dev/null 2>&1; then
        pass_test "_devtools_tmux-persist.zsh exists and passes zsh -n"
    else
        fail_test "_devtools_tmux-persist.zsh missing or fails zsh -n"
        return
    fi

    local T
    T=$(mktemp -d "${TMPDIR:-/tmp}/dtgw.XXXXXX")
    local out

    ## --- sourcing the file in a script prints nothing ---
    out=$(env -u TMUX -u NO_TMUX TERM_PROGRAM=iTerm.app TMUX_TMPDIR="$T" \
        zsh -c 'source "$1"; echo loaded' _ "$src" 2>&1)
    if [[ "$out" == "loaded" ]]; then
        pass_test "non-interactive source prints nothing"
    else
        fail_test "non-interactive source printed: '${out//$'\n'/ | }'"
    fi

    ## --- it defines the helpers and nothing else ---
    ## The claim function went with the auto-attach. If it comes back, so did
    ## the thing that needed it.
    out=$(env -u TMUX TMUX_TMPDIR="$T" zsh -f -c '
        before=( ${(k)functions} )
        source "$1"
        after=( ${(ok)functions} )
        print -r -- ${after:|before}' _ "$src" 2>&1)
    if [[ "$out" == "_tmux_gateway_attached tat tls tstudio" ]]; then
        pass_test "the file defines tls, tat, tstudio and one helper, nothing else"
    else
        fail_test "function list: expected '_tmux_gateway_attached tat tls tstudio', got '$out'"
    fi

    if ! command -v tmux > /dev/null 2>&1; then
        skip_test "tmux not installed: the pty and attached-gateway checks were not run"
        rm -rf "$T"
        return
    fi

    ## --- a new iTerm2 tab: the file is sourced, twice, and nothing starts ---
    ## Real pty, iTerm.app, interactive, no TMUX, no NO_TMUX, no SSH. Until
    ## 2026-12-23 this exact start became a tmux -CC gateway.
    local started
    started=$(_tgw_pty_start "$T/w1" "$src" "zsh -f -i -c 'source \$GW_SRC; source \$GW_SRC; : > \$GW_DONE'")
    if [[ "$started" == "no-zpty" ]]; then
        skip_test "zsh/zpty not available: the new-tab check was not run"
    elif [[ "$started" == "ran=yes sessions=[] control=[] output=[]" ]]; then
        pass_test "a new iTerm2 tab on a real pty: no tmux session, nothing printed"
    else
        fail_test "new-tab start: expected 'ran=yes sessions=[] control=[] output=[]', got '${started[1,200]}'"
    fi

    ## --- planted fault: put the old auto-attach line back in a copy ---
    ## Proves the check above can fail.
    local planted="$T/planted-autoattach.zsh"
    {
        /bin/cat "$src"
        print -r -- '[[ -t 0 && -t 1 ]] && tmux -CC new-session -A -s main'
    } > "$planted"
    started=$(_tgw_pty_start "$T/w2" "$planted" "zsh -f -i -c 'source \$GW_SRC; : > \$GW_DONE'")
    if [[ "$started" == "no-zpty" ]]; then
        skip_test "zsh/zpty not available: the planted auto-attach check was not run"
    elif [[ "$started" == "ran=no sessions=[main] control=[1]"* ]]; then
        pass_test "planted fault (auto-attach line put back): tmux 'main' starts, and the check catches it"
    else
        fail_test "planted fault (auto-attach put back): expected 'ran=no sessions=[main] control=[1]', got '${started[1,120]}'. The new-tab check is blind"
    fi

    ## --- the INSTALLED shell: real ~/.zshrc, real ~/.zsh, real pty ---
    ## This is what a new tab on this Mac does. It fails until the installer
    ## has put the file above into ~/.zsh.
    started=$(_tgw_pty_start "$T/w3" "$src" "zsh -i -c ': > \$GW_DONE'" 150)
    if [[ "$started" == "no-zpty" ]]; then
        skip_test "zsh/zpty not available: the installed-shell check was not run"
    elif [[ "$started" == "ran=yes sessions=[] control=[]"* ]]; then
        pass_test "installed shell: a new iTerm2 tab starts no tmux"
    else
        fail_test "installed shell starts tmux in a new tab (${${started%% output=*}[1,120]}): run ./setup.sh --yes, then test again"
    fi

    ## --- opt-in still works: tat starts a session with a control client ---
    started=$(_tgw_pty_start "$T/w4" "$src" "zsh -f -i -c 'source \$GW_SRC; tat gwoptin; : > \$GW_DONE'")
    if [[ "$started" == "no-zpty" ]]; then
        skip_test "zsh/zpty not available: the tat check was not run"
    elif [[ "$started" == "ran=no sessions=[gwoptin] control=[1]"* ]]; then
        pass_test "tat <name> on a real pty: creates the session and attaches as a control client"
    else
        fail_test "tat on a real pty: expected 'ran=no sessions=[gwoptin] control=[1]', got '${started[1,120]}'"
    fi

    ## --- tat inside tmux refuses ---
    out=$(TMUX=/fake/socket,1,0 TMUX_TMPDIR="$T" zsh -c 'source "$1"; tat inside; echo "rc=$?"' _ "$src" 2>&1)
    if [[ "$out" == *"already inside tmux"* && "$out" == *"rc=1" ]]; then
        pass_test "tat inside tmux refuses and says how to switch"
    else
        fail_test "tat inside tmux: got '${out//$'\n'/ | }'"
    fi

    ## --- a REAL control client on a private tmux server ---
    local sess="gw-selftest"
    if ! env -u TMUX TMUX_TMPDIR="$T" tmux -f /dev/null new-session -d -s "$sess" 2>/dev/null; then
        fail_test "could not start a private tmux server for the attached-gateway checks"
        rm -rf "$T"
        return
    fi

    out=$(_tgw_call "$src" _tmux_gateway_attached "$sess" "$T")
    if [[ "$out" == "1" ]]; then
        pass_test "session with no client: not reported as having a gateway"
    else
        fail_test "session with no client: expected rc 1, got '$out'"
    fi

    ## hold a control-mode client open through a fifo; closing the fd ends it
    local ctlfd tries=0 modes=""
    mkfifo "$T/ctl"
    env -u TMUX TMUX_TMPDIR="$T" tmux -C attach-session -t "=$sess" < "$T/ctl" > /dev/null 2>&1 &
    exec {ctlfd}> "$T/ctl"
    while (( tries < 30 )); do
        modes=$(env -u TMUX TMUX_TMPDIR="$T" tmux list-clients -t "=$sess" -F '#{client_control_mode}' 2>/dev/null)
        [[ "$modes" == *1* ]] && break
        sleep 0.1
        (( tries++ ))
    done

    if [[ "$modes" == *1* ]]; then
        out=$(_tgw_call "$src" _tmux_gateway_attached "$sess" "$T")
        if [[ "$out" == "0" ]]; then
            pass_test "real control client attached: gateway is detected"
        else
            fail_test "real control client attached but not detected (rc '$out')"
        fi

        out=$(_tgw_call "$src" _tmux_gateway_attached "gw-self" "$T")
        if [[ "$out" == "1" ]]; then
            pass_test "exact match: 'gw-self' does not match session '$sess'"
        else
            fail_test "prefix 'gw-self' matched session '$sess' (rc '$out')"
        fi

        ## tat must refuse a second gateway. It only reaches that check outside tmux.
        out=$(env -u TMUX TMUX_TMPDIR="$T" \
            zsh -c 'source "$1"; tat "$2"; echo "rc=$?"' _ "$src" "$sess" 2>&1)
        if [[ "$out" == *"already has an iTerm2 gateway"* && "$out" == *"rc=1" ]]; then
            pass_test "tat refuses to start a second gateway on the same session"
        else
            fail_test "tat with a gateway attached: got '${out//$'\n'/ | }'"
        fi
    else
        fail_test "control client never showed up on the private server: attached checks did NOT run"
    fi

    exec {ctlfd}>&-
    env -u TMUX TMUX_TMPDIR="$T" tmux kill-server 2>/dev/null
    wait
    rm -rf "$T"
}
