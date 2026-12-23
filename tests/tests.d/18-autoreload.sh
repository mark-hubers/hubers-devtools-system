#!/bin/zsh
# ============================================================================
# autoreload Tests — a running shell picks up a changed ~/.zsh file by itself
# ============================================================================
## 2026-12-22: `bm go` was deployed at 17:43, every tab had started at 15:59,
## and `bm go gh_runners` ran the old bm. functions.d/_devtools_autoreload.zsh
## now reloads a changed file just before the next command.
##
## Most cases build a throwaway ~/.zsh tree and drive the REPO copy of the
## hook in a real interactive zsh. File times are set with `touch -t`, so no
## case depends on the clock, except the "still being written" one, which
## samples until write and check land in the same second.
##
## The last case is different: it runs the INSTALLED hook over every INSTALLED
## file in a real `zsh -i` and checks that a reload of each file, alone,
## changes nothing it should not. That is the contract the hook depends on.

## Build the throwaway tree in $1 from hook file $2.
_ar_make_tree() {
    local T="$1" hook="$2" Z="$1/.zsh"
    mkdir -p "$Z/functions.d" "$Z/aliases.d" "$Z/extensions.d" "$Z/path.d"
    cp "$hook" "$Z/functions.d/_devtools_autoreload.zsh"
    print -r -- 'DEMO_LOADS=$(( ${DEMO_LOADS:-0} + 1 )); demo() { echo demo-v1 }' > "$Z/functions.d/demo.zsh"
    print -r -- "alias aldemo='echo alias-v1'"                                    > "$Z/aliases.d/al.zsh"
    print -r -- 'tool() { echo tool-v1 }'                                         > "$Z/tool.zsh"
    print -r -- 'NOTLOADED_RAN=1; notloaded() { echo x }'                         > "$Z/notloaded.zsh"
    print -r -- 'PATHD_LOADS=$(( ${PATHD_LOADS:-0} + 1 ))'                        > "$Z/path.d/p.zsh"
    print -r -- 'export PATH="/dtar/bin:$PATH"'                                   > "$Z/extensions.d/padd.zsh"
    touch -t 202601010000 "$Z"/*.zsh "$Z"/*/*.zsh

    ## the loader stands in for .zshrc: same order, notloaded.zsh left out
    cat > "$T/loader.zsh" <<'EOS'
Z="$AR_T/.zsh"
# -- an inherited PATH often carries duplicates. Plant one, so every case can
# -- show a reload leaves entries it did not add alone.
path+=( /dtar/dup /dtar/dup )
for f in "$Z"/path.d/*.zsh(N) "$Z"/aliases.d/*.zsh(N) "$Z"/functions.d/*.zsh(N) "$Z"/tool.zsh "$Z"/extensions.d/*.zsh(N); do
    source "$f"
done
unset f
zmodload zsh/datetime
zmodload -F zsh/stat b:zstat
put() {   # put <path under .zsh> <touch stamp | now> <content>
    print -r -- "$3" >| "$Z/$1"
    [[ "$2" == now ]] || touch -t "$2" "$Z/$1"
}
chk() {   # run the hook, print "<label>=[what it printed]"
    _devtools_autoreload_check >| "$AR_T/c.out" 2>&1
    print -r -- "$1=[${"$(<"$AR_T/c.out")"//$'\n'/ | }]"
}
chk init
EOS
}

## Run scenario file $2 in an interactive zsh over the tree in $1.
_ar_run() {
    env -u TMUX -u DEVTOOLS_NO_AUTORELOAD NO_TMUX=1 AR_T="$1" \
        zsh -f -i -c 'source "$AR_T/loader.zsh"; source "$1"' _ "$2" < /dev/null 2>&1
}

## pass when $1 (all output) has the exact line $2
_ar_expect() {
    if print -r -- "$1" | grep -qxF -- "$2"; then
        pass_test "$3"
    else
        fail_test "$3: expected the line '$2'"
    fi
}

test_autoreload() {
    step "autoreload (a changed ~/.zsh file reaches running shells)"

    local src="$DEVTOOLS_DIR/terminal-config/home/.zsh/functions.d/_devtools_autoreload.zsh"
    if [[ -f "$src" ]] && zsh -n "$src" > /dev/null 2>&1; then
        pass_test "_devtools_autoreload.zsh exists and passes zsh -n"
    else
        fail_test "_devtools_autoreload.zsh missing or fails zsh -n"
        return
    fi

    local T out
    T=$(mktemp -d "${TMPDIR:-/tmp}/dtar.XXXXXX")
    _ar_make_tree "$T" "$src"

    ## --- a script must never get the hooks ---
    out=$(env -u TMUX NO_TMUX=1 zsh -f -c 'source "$1"; print "hooks=${#precmd_functions}+${#preexec_functions}"' _ "$src" 2>&1)
    if [[ "$out" == "hooks=0+0" ]]; then
        pass_test "non-interactive shell: no hooks registered, nothing printed"
    else
        fail_test "non-interactive shell: expected 'hooks=0+0', got '${out//$'\n'/ | }'"
    fi

    ## --- the main scenario, one shell, step by step ---
    cat > "$T/main.zsh" <<'EOS'
print -r -- "hooks=${(M)#precmd_functions:#_devtools_autoreload_check}+${(M)#preexec_functions:#_devtools_autoreload_check}"
chk quiet
print -r -- "start=$(demo) loads=$DEMO_LOADS"

put functions.d/demo.zsh 202601020000 'DEMO_LOADS=$(( ${DEMO_LOADS:-0} + 1 )); demo() { echo demo-v2 }'
chk changed
print -r -- "after_change=$(demo) loads=$DEMO_LOADS"
chk again

# -- the installer case: new time, same bytes
touch -t 202601030000 "$Z/functions.d/demo.zsh"
chk samebytes
print -r -- "samebytes_loads=$DEMO_LOADS"

# -- a file that does not parse
put functions.d/demo.zsh 202601040000 'demo() { echo broken'
chk broken
print -r -- "after_broken=$(demo) loads=$DEMO_LOADS"
chk broken_again
put functions.d/demo.zsh 202601050000 'DEMO_LOADS=$(( ${DEMO_LOADS:-0} + 1 )); demo() { echo demo-v3 }'
chk fixed
print -r -- "after_fixed=$(demo)"

# -- still being written: time stamp = this very second. Sample until the
# -- write and the check land in the same second, a new version each try.
fresh="never-sampled"
for i in 1 2 3 4 5 6; do
    put functions.d/demo.zsh now "demo() { echo demo-w$i }"
    zstat -A st +mtime "$Z/functions.d/demo.zsh"
    _devtools_autoreload_check >| "$AR_T/c.out" 2>&1
    if (( EPOCHSECONDS == st[1] )); then
        fresh="out=[$(<"$AR_T/c.out")] loaded=$([[ "$(demo)" == "demo-w$i" ]] && echo yes || echo no)"
        break
    fi
done
print -r -- "fresh $fresh"
touch -t 202601060000 "$Z/functions.d/demo.zsh"
chk settled
print -r -- "settled_loaded=$([[ "$(demo)" == "demo-w$i" ]] && echo yes || echo no)"

# -- a top-level file this shell never sourced
put notloaded.zsh 202601070000 'NOTLOADED_RAN=1; notloaded() { echo y }'
chk notloaded
print -r -- "notloaded_ran=${NOTLOADED_RAN:-0}"

# -- a NEW file dropped into a .d folder
put functions.d/newtool.zsh 202601080000 'newtool() { echo new-v1 }'
chk newfile
print -r -- "newtool=$(newtool 2>&1)"

# -- an alias-only file, and a loaded top-level file
put aliases.d/al.zsh 202601090000 "alias aldemo='echo alias-v2'"
chk aliasfile
print -r -- "alias=${aliases[aldemo]}"
put tool.zsh 202601100000 'tool() { echo tool-v2 }'
chk toplevel
print -r -- "tool=$(tool)"

# -- path.d: a notice, never a second read
put path.d/p.zsh 202601110000 'PATHD_LOADS=$(( ${PATHD_LOADS:-0} + 1 )) # edited'
chk pathd
print -r -- "pathd_loads=$PATHD_LOADS"

# -- a file that adds to PATH: no duplicate after a reload, a new entry kept
n=${#path}
put extensions.d/padd.zsh 202601120000 'export PATH="/dtar/bin:$PATH" # edited'
chk pathdup
print -r -- "path_delta=$(( ${#path} - n )) dtar_bin=${(M)#path:#/dtar/bin} dup=${(M)#path:#/dtar/dup}"
put extensions.d/padd.zsh 202601130000 'export PATH="/dtar/bin:$PATH"; export PATH="/dtar/new:$PATH"; export PATH="$PATH:/dtar/tail"'
chk pathnew
print -r -- "path_delta=$(( ${#path} - n )) dtar_bin=${(M)#path:#/dtar/bin} dup=${(M)#path:#/dtar/dup} first=${path[1]} last=${path[-1]}"

# -- the reload signal, an option set by a file, and plain global names
put functions.d/demo.zsh 202601140000 'SAW="${_DEVTOOLS_RELOADING:-unset}"; setopt rcquotes; file=global-ok; name=global-ok; demo() { echo demo-v5 }'
chk signal
print -r -- "saw=$SAW after=${_DEVTOOLS_RELOADING:-unset} rcquotes=$([[ -o rcquotes ]] && echo on || echo off) file=${file:-lost} name=${name:-lost}"

# -- two files in one go: one line
put functions.d/demo.zsh 202601150000 'demo() { echo demo-v6 }'
put tool.zsh 202601150000 'tool() { echo tool-v3 }'
chk two

# -- the off switch, set in the tab, and back on
DEVTOOLS_NO_AUTORELOAD=1
put functions.d/demo.zsh 202601160000 'demo() { echo demo-v7 }'
chk off
print -r -- "off_demo=$(demo)"
unset DEVTOOLS_NO_AUTORELOAD
chk on
print -r -- "on_demo=$(demo)"

# -- the hook file watches itself: still one hook of each kind after
print -r -- '# edited' >> "$Z/functions.d/_devtools_autoreload.zsh"
touch -t 202601170000 "$Z/functions.d/_devtools_autoreload.zsh"
chk self
print -r -- "hooks_after_self=${(M)#precmd_functions:#_devtools_autoreload_check}+${(M)#preexec_functions:#_devtools_autoreload_check}"
put functions.d/demo.zsh 202601180000 'demo() { echo demo-v8 }'
chk after_self
EOS
    out=$(_ar_run "$T" "$T/main.zsh")

    _ar_expect "$out" "init=[]"                       "first call only records the files, prints nothing"
    _ar_expect "$out" "hooks=1+1"                     "one precmd hook and one preexec hook"
    _ar_expect "$out" "quiet=[]"                      "nothing changed: prints nothing"
    _ar_expect "$out" "start=demo-v1 loads=1"         "nothing changed: file was read once, at startup"
    _ar_expect "$out" "changed=[-INFO- reloaded functions.d/demo.zsh (changed on disk)]" \
                                                      "changed file: reloaded, one -INFO- line names it"
    _ar_expect "$out" "after_change=demo-v2 loads=2"  "changed file: the new function is the one that runs"
    _ar_expect "$out" "again=[]"                      "the same change is not reloaded twice"
    _ar_expect "$out" "samebytes=[]"                  "new time, same bytes (the installer): no reload, no line"
    _ar_expect "$out" "samebytes_loads=2"             "new time, same bytes: the file was NOT read again"
    _ar_expect "$out" "broken=[-WARNING- functions.d/demo.zsh changed on disk but does not parse. This tab keeps the old version.]" \
                                                      "file that does not parse: one -WARNING-, not loaded"
    _ar_expect "$out" "after_broken=demo-v2 loads=2"  "file that does not parse: the old function still works"
    _ar_expect "$out" "broken_again=[]"               "the parse warning is said once, not on every command"
    _ar_expect "$out" "after_fixed=demo-v3"           "the fixed file is picked up"
    _ar_expect "$out" "fresh out=[] loaded=no"        "file written this very second: left for the next command"
    _ar_expect "$out" "settled_loaded=yes"            "that file is picked up once its time stamp is a second old"
    _ar_expect "$out" "notloaded=[]"                  "a file this shell never sourced: no line"
    _ar_expect "$out" "notloaded_ran=0"               "a file this shell never sourced is NOT loaded by a change"
    _ar_expect "$out" "newtool=new-v1"                "a new file dropped into functions.d is loaded"
    _ar_expect "$out" "alias=echo alias-v2"           "an alias-only file is reloaded"
    _ar_expect "$out" "tool=tool-v2"                  "a loaded top-level file is reloaded"
    _ar_expect "$out" "pathd=[-INFO- path.d/p.zsh changed on disk. PATH changes need a new tab.]" \
                                                      "path.d change: a notice"
    _ar_expect "$out" "pathd_loads=1"                 "path.d change: the file is NOT read a second time"
    _ar_expect "$out" "path_delta=0 dtar_bin=1 dup=2" "a file that re-adds its PATH entry: PATH is unchanged, older duplicates left alone"
    _ar_expect "$out" "path_delta=2 dtar_bin=1 dup=2 first=/dtar/new last=/dtar/tail" \
                                                      "a file that adds NEW PATH entries: each kept once, in front and behind as written"
    _ar_expect "$out" "saw=1 after=unset rcquotes=on file=global-ok name=global-ok" \
                                                      "reload signal is set during and gone after; options and plain globals survive"
    _ar_expect "$out" "two=[-INFO- reloaded tool.zsh, functions.d/demo.zsh (changed on disk)]" \
                                                      "two changed files: one line"
    _ar_expect "$out" "off=[]"                        "DEVTOOLS_NO_AUTORELOAD=1: prints nothing"
    _ar_expect "$out" "off_demo=demo-v6"              "DEVTOOLS_NO_AUTORELOAD=1: the old function keeps running"
    _ar_expect "$out" "on_demo=demo-v7"               "switch off again: the pending change is picked up"
    _ar_expect "$out" "hooks_after_self=1+1"          "the hook file reloads itself and still has one hook of each kind"
    _ar_expect "$out" "after_self=[-INFO- reloaded functions.d/demo.zsh (changed on disk)]" \
                                                      "it keeps working after reloading itself"

    ## --- planted fault 1: take out the same-bytes check ---
    ## Proves "new time, same bytes: no reload" can fail.
    local P1="$T/p1" hook1="$T/hook-nosum.zsh"
    grep -v -F '"$sum" == "${_DEVTOOLS_AUTORELOAD_SUM[$file]-}" ]] && continue' "$src" > "$hook1"
    if ! diff -q "$src" "$hook1" > /dev/null 2>&1 && zsh -n "$hook1" > /dev/null 2>&1; then
        _ar_make_tree "$P1" "$hook1"
        print -r -- 'touch -t 202601030000 "$Z/functions.d/demo.zsh"; chk samebytes; print -r -- "loads=$DEMO_LOADS"' > "$P1/s.zsh"
        out=$(_ar_run "$P1" "$P1/s.zsh")
        if print -r -- "$out" | grep -qxF "loads=2"; then
            pass_test "planted fault (same-bytes check removed): the file IS read again, and the check catches it"
        else
            fail_test "planted fault (same-bytes check removed): expected 'loads=2', got '${out//$'\n'/ | }'"
        fi
    else
        fail_test "planted fault 1 did not change the hook or broke its syntax: the line moved, fix this test"
    fi

    ## --- planted fault 2: take out the parse check ---
    local P2="$T/p2" hook2="$T/hook-noparse.zsh"
    sed 's/elif ! zsh -f -n "$file" 2>\/dev\/null; then/elif false; then/' "$src" > "$hook2"
    if ! diff -q "$src" "$hook2" > /dev/null 2>&1 && zsh -n "$hook2" > /dev/null 2>&1; then
        _ar_make_tree "$P2" "$hook2"
        print -r -- "put functions.d/demo.zsh 202601040000 'demo() { echo broken'; chk broken" > "$P2/s.zsh"
        out=$(_ar_run "$P2" "$P2/s.zsh")
        if [[ "$out" == *"broken=["*"parse error"* && "$out" != *"-WARNING-"* ]]; then
            pass_test "planted fault (parse check removed): the broken file IS sourced, and the check catches it"
        else
            fail_test "planted fault (parse check removed): expected a parse error and no -WARNING-, got '${out//$'\n'/ | }'"
        fi
    else
        fail_test "planted fault 2 did not change the hook or broke its syntax: the line moved, fix this test"
    fi

    ## --- planted fault 3: take out the PATH repair ---
    local P3="$T/p3" hook3="$T/hook-nopath.zsh"
    grep -v -x -E '[[:space:]]*_devtools_autoreload_fix_path' "$src" > "$hook3"
    if ! diff -q "$src" "$hook3" > /dev/null 2>&1 && zsh -n "$hook3" > /dev/null 2>&1; then
        _ar_make_tree "$P3" "$hook3"
        print -r -- 'n=${#path}; put extensions.d/padd.zsh 202601120000 '"'"'export PATH="/dtar/bin:$PATH" # edited'"'"'; chk pathdup; print -r -- "path_delta=$(( ${#path} - n ))"' > "$P3/s.zsh"
        out=$(_ar_run "$P3" "$P3/s.zsh")
        if print -r -- "$out" | grep -qxF "path_delta=1"; then
            pass_test "planted fault (PATH repair removed): PATH grows by one, and the check catches it"
        else
            fail_test "planted fault (PATH repair removed): expected 'path_delta=1', got '${out//$'\n'/ | }'"
        fi
    else
        fail_test "planted fault 3 did not change the hook or broke its syntax: the line moved, fix this test"
    fi

    ## --- the real thing: a tab idle at its prompt, a deploy, then a typed command ---
    ## This is Mark's case. The prompt was drawn BEFORE the file changed, so
    ## only the preexec hook can save the command. Keys go in through a pty.
    local W="$T/w" wiring
    _ar_make_tree "$W" "$src"
    wiring=$(
        zmodload zsh/zpty 2>/dev/null || { echo "no-zpty"; exit 0; }
        export AR_T="$W" NO_TMUX=1
        unset TMUX DEVTOOLS_NO_AUTORELOAD
        local chunk="" screen="" n=0
        _ar_wait() {   # wait for file $1, keep the pty drained
            n=0
            while (( n < 100 )) && [[ ! -e "$1" ]]; do
                while zpty -r -t arw chunk 2>/dev/null; do screen+="$chunk"; done
                sleep 0.1
                (( n++ ))
            done
            while zpty -r -t arw chunk 2>/dev/null; do screen+="$chunk"; done
            [[ -e "$1" ]]
        }
        zpty arw "zsh -f -i"
        zpty -w arw 'source $AR_T/loader.zsh > /dev/null 2>&1'
        zpty -w arw ': > $AR_T/ready1'
        _ar_wait "$W/ready1" || { echo "shell-never-ready"; zpty -d arw; exit 0; }
        sleep 0.3
        ## the tab is idle at a prompt. The deploy happens now, from outside.
        print -r -- 'demo() { echo demo-typed-v2 }' >| "$W/.zsh/functions.d/demo.zsh"
        touch -t 202601020000 "$W/.zsh/functions.d/demo.zsh"
        zpty -w arw 'demo > $AR_T/typed.out 2>&1'
        zpty -w arw 'false'
        zpty -w arw 'print -r -- $? > $AR_T/status.out'
        zpty -w arw ': > $AR_T/ready2'
        _ar_wait "$W/ready2"
        zpty -w arw 'exit'
        zpty -d arw 2>/dev/null
        echo "typed=$(<"$W/typed.out") status=$(<"$W/status.out") line=$([[ "$screen" == *'-INFO- reloaded functions.d/demo.zsh (changed on disk)'* ]] && echo yes || echo no)"
    )
    if [[ "$wiring" == "no-zpty" ]]; then
        skip_test "zsh/zpty not available: the typed-command check was not run"
    elif [[ "$wiring" == "typed=demo-typed-v2 status=1 line=yes" ]]; then
        pass_test "idle tab, file changes, command typed: the NEW function runs, one line says so, \$? is kept"
    else
        fail_test "typed command after a deploy: expected 'typed=demo-typed-v2 status=1 line=yes', got '$wiring'"
    fi

    ## --- `reload` (source ~/.zshrc) must get to the end ---
    ## autoreload does not watch ~/.zshrc, and a tab that started before the
    ## hook existed has no hook. `reload` is how such a tab catches up. On
    ## 2026-12-22 a second load stopped at an `imgcat()` definition with rc 126
    ## ("defining function based on alias") and never reached the extensions.
    local second
    second=$(
        zmodload zsh/zpty 2>/dev/null || { echo "no-zpty"; exit 0; }
        export NO_TMUX=1 AR_ERR="$T/second.err" AR_DONE="$T/second.done"
        unset TMUX DEVTOOLS_NO_AUTORELOAD
        local chunk="" n=0
        zpty ars "zsh -i -c 'source ~/.zshrc > /dev/null 2> \$AR_ERR; print -r -- \"rc=\$?\" >> \$AR_ERR; : > \$AR_DONE'"
        while (( n < 600 )) && [[ ! -e "$AR_DONE" ]]; do
            while zpty -r -t ars chunk 2>/dev/null; do :; done
            sleep 0.1
            (( n++ ))
        done
        zpty -d ars 2>/dev/null
        [[ -e "$AR_DONE" ]] && echo "finished" || echo "timeout"
    )
    if [[ "$second" == "no-zpty" ]]; then
        skip_test "zsh/zpty not available: the second-load check was not run"
    elif [[ "$second" != "finished" ]]; then
        fail_test "a second load of ~/.zshrc did not finish ($second)"
    elif [[ "$(tail -1 "$T/second.err")" == "rc=0" ]] && ! grep -q -i -E 'parse error|defining function based on alias' "$T/second.err"; then
        pass_test "a second load of ~/.zshrc (the reload alias) reaches the end: rc 0, no parse error"
    else
        fail_test "a second load of ~/.zshrc fails: $(head -3 "$T/second.err" | tr '\n' ';' | sed "s|$HOME|~|g")"
    fi

    ## --- the contract, on this machine's real files ---
    ## A real `zsh -i`, the INSTALLED hook, every file it watches: force a
    ## reload of each one, alone, and compare the shell before and after.
    local installed="$HOME/.zsh/functions.d/_devtools_autoreload.zsh"
    if [[ ! -f "$installed" ]]; then
        fail_test "autoreload is not installed in ~/.zsh: run terminal-config/INSTALL.sh, then test again"
        rm -rf "$T"
        return
    fi
    cat > "$T/contract.zsh" <<'EOS'
zmodload zsh/parameter
: >| "$AR_OUT"
if (( ! $+functions[_devtools_autoreload_check] )); then
    print -r -- "NOHOOK" >> "$AR_OUT"; : > "$AR_OUT.done"; return 0
fi
[[ -n "$_DEVTOOLS_AUTORELOAD_READY" ]] || _devtools_autoreload_check > /dev/null 2>&1
if [[ "$_DEVTOOLS_AUTORELOAD_READY" != 1 ]]; then
    print -r -- "NOTREADY" >> "$AR_OUT"; : > "$AR_OUT.done"; return 0
fi
_devtools_autoreload_list
typeset -A c_fsrc c_alias c_env
typeset -a c_files c_bad
c_files=( $_DEVTOOLS_AUTORELOAD_FILES )
print -r -- "FILES=${#c_files}" >> "$AR_OUT"
for c_file in $c_files; do
    c_fsrc=( "${(@kv)functions_source}" )
    c_alias=( "${(@kv)aliases}" )
    c_path="$PATH"
    c_hooks="$precmd_functions / $preexec_functions / $chpwd_functions"
    c_env=()
    for c_name in ${(k)parameters[(R)*export*]}; do c_env[$c_name]="${(P)c_name}"; done

    _DEVTOOLS_AUTORELOAD_MTIME[$c_file]=0
    _DEVTOOLS_AUTORELOAD_SUM[$c_file]=force
    _devtools_autoreload_check >| "$AR_OUT.tmp" 2>&1

    c_rel="${c_file#$_DEVTOOLS_AUTORELOAD_DIR/}"
    c_bad=()
    [[ "$(<"$AR_OUT.tmp")" == "-INFO- reloaded $c_rel (changed on disk)" ]] || c_bad+=( "printed-or-not-reloaded" )
    [[ "$PATH" == "$c_path" ]] || c_bad+=( "PATH" )
    [[ "$precmd_functions / $preexec_functions / $chpwd_functions" == "$c_hooks" ]] || c_bad+=( "hooks" )
    for c_name in ${(k)functions_source}; do
        [[ "${functions_source[$c_name]}" == "${c_fsrc[$c_name]-}" ]] || c_bad+=( "function:$c_name" )
    done
    for c_name in ${(k)aliases}; do
        [[ "${aliases[$c_name]}" == "${c_alias[$c_name]-__none__}" ]] || c_bad+=( "alias:$c_name" )
    done
    for c_name in ${(k)parameters[(R)*export*]}; do
        [[ "$c_name" == (_|SECONDS|RANDOM|EPOCH*|LINENO|OLDPWD|PWD|SHLVL|AR_*) ]] && continue
        [[ "${(P)c_name}" == "${c_env[$c_name]-__unset__}" ]] || c_bad+=( "env:$c_name" )
    done
    (( ${#c_bad} )) && print -r -- "BAD|$c_rel|${(j:,:)c_bad}" >> "$AR_OUT"
done
: > "$AR_OUT.done"
EOS
    local contract
    contract=$(
        zmodload zsh/zpty 2>/dev/null || { echo "no-zpty"; exit 0; }
        export NO_TMUX=1 AR_OUT="$T/contract.out" AR_SRC="$T/contract.zsh"
        unset TMUX DEVTOOLS_NO_AUTORELOAD
        local chunk="" n=0
        zpty arc "zsh -i -c 'source \$AR_SRC'"
        while (( n < 900 )) && [[ ! -e "$AR_OUT.done" ]]; do
            while zpty -r -t arc chunk 2>/dev/null; do :; done
            sleep 0.1
            (( n++ ))
        done
        zpty -d arc 2>/dev/null
        [[ -e "$AR_OUT.done" ]] && echo "finished" || echo "timeout"
    )
    local files_line bad_lines
    files_line=$(grep '^FILES=' "$T/contract.out" 2>/dev/null)
    bad_lines=$(grep '^BAD|' "$T/contract.out" 2>/dev/null)
    if [[ "$contract" == "no-zpty" ]]; then
        skip_test "zsh/zpty not available: the installed-files contract was not run"
    elif [[ "$contract" != "finished" ]]; then
        fail_test "installed-files contract did not finish ($contract): it did NOT run to the end"
    elif grep -qx 'NOHOOK' "$T/contract.out"; then
        fail_test "a real zsh -i has no autoreload hook: the installed file is not being loaded"
    elif grep -qx 'NOTREADY' "$T/contract.out"; then
        fail_test "the installed hook did not start (zsh/stat or zsh/parameter missing?)"
    elif [[ -z "$files_line" || "${files_line#FILES=}" -lt 10 ]]; then
        fail_test "installed-files contract watched too few files (${files_line:-none}): the check ran on nothing"
    elif [[ -n "$bad_lines" ]]; then
        fail_test "reloading these installed files alone changes the shell: ${bad_lines//$'\n'/ ; }"
    else
        pass_test "installed files: each of ${files_line#FILES=} reloads alone with no other change (names, aliases, PATH, hooks, env)"
    fi

    rm -rf "$T"
}
