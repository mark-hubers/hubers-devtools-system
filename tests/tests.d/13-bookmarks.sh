#!/bin/zsh
# ============================================================================
# Bookmark Tests — bm v2 (save, jump, tags, scope, remote, migration)
# ============================================================================
## Every case points BOOKMARKS_FILE at a temp dir, so the real file is never
## touched, and stubs ssh so nothing leaves the machine. Each case reproduces
## a bug found in the 2026-09-19 reviews.

test_bookmarks() {
    step "Bookmarks (bm v2)"

    local src="$DEVTOOLS_DIR/terminal-config/home/.zsh/bookmarks.zsh"

    if [[ -f "$src" ]] && zsh -n "$src" > /dev/null 2>&1; then
        pass_test "bookmarks.zsh exists and passes zsh -n"
    else
        fail_test "bookmarks.zsh missing or fails zsh -n"
        return
    fi

    ## Prelude: temp file, stub ssh, stubbed hostname so scope is predictable
    local prelude="
        T=\$(mktemp -d)
        export BOOKMARKS_FILE=\"\$T/bookmarks.txt\" BOOKMARK_STACK=\"\$T/stack.txt\"
        export BM_START_FILE=\"\$T/bm-start.txt\"
        autoload -Uz compinit; compinit -u -d \"\$T/zcompdump\" 2>/dev/null
        source \"$src\" > /dev/null
        _bm_host() { echo thishost; }
        ## No tty, so a jump names no tab. Without this, running the tests
        ## in an iTerm2 tab would rename THAT tab after test bookmarks.
        _bm_this_tty() { :; }
        ssh() { printf 'SSH-ARGS:'; printf ' [%s]' \"\$@\"; echo; }
        cleanup() { rm -rf \"\$T\"; }
    "

    ## --- save/jump with spaces, ampersand and backslash in the path ---
    if zsh -c "$prelude
        mkdir -p \"\$T/dir with spaces/sub\" \"\$T/a&b\" \"\$T/back\\\\slash\"
        bm sp \"\$T/dir with spaces/sub\" > /dev/null || exit 1
        bm amp \"\$T/a&b\" > /dev/null || exit 1
        bm bs \"\$T/back\\\\slash\" > /dev/null || exit 1
        [[ \"\$(_bm_get bs | cut -d'|' -f2)\" == \"\$T/back\\\\slash\" ]] || exit 1
        cd /; bm sp > /dev/null || exit 1; [[ \"\$PWD\" == \"\$T/dir with spaces/sub\" ]] || exit 1
        cd /; bm bs > /dev/null || exit 1; [[ \"\$PWD\" == \"\$T/back\\\\slash\" ]] || exit 1
        [[ \"\$(_bm_get sp | cut -d'|' -f3)\" == 1 ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm keeps spaces, & and backslashes in paths (awk ENVIRON, not -v)"
    else
        fail_test "bm mangled a path with spaces, & or backslash"
    fi

    ## --- a relative folder is looked up HERE, never through CDPATH ---
    ## With CDPATH set, `cd proj` goes to a `proj` under a CDPATH folder when
    ## there is none here, so the save used to store a folder the user never
    ## named. The three saves after it pin what must not change: a relative
    ## folder, one with `..` in it, and a symlink (kept as typed, not resolved).
    if zsh -c "$prelude
        mkdir -p \"\$T/elsewhere/proj\" \"\$T/here/sub\"
        ln -s \"\$T/here/sub\" \"\$T/here/link\"
        cd \"\$T/here\"; CDPATH=\"\$T/elsewhere\"
        bm p2 proj > /dev/null 2>&1 && exit 1
        [[ -z \"\$(_bm_get p2)\" ]] || exit 1
        bm p3 sub > /dev/null || exit 1
        [[ \"\$(_bm_get p3 | cut -d'|' -f2)\" == \"\$T/here/sub\" ]] || exit 1
        bm p4 ../here/sub > /dev/null || exit 1
        [[ \"\$(_bm_get p4 | cut -d'|' -f2)\" == \"\$T/here/sub\" ]] || exit 1
        bm p5 link > /dev/null || exit 1
        [[ \"\$(_bm_get p5 | cut -d'|' -f2)\" == \"\$T/here/link\" ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm saves a relative folder from here, not from CDPATH; .. and symlinks as before"
    else
        fail_test "bm saved a folder found through CDPATH, or changed how a relative folder is stored"
    fi

    ## --- record validation: | newline tab in tag/rename/scope are refused ---
    if zsh -c "$prelude
        bm t / > /dev/null || exit 1
        bm tag t 'a|b' > /dev/null 2>&1 && exit 1
        ## whitespace (incl. tab) is stripped from tags, never stored
        bm tag t \$'a\tb' > /dev/null 2>&1 || exit 1
        [[ \"\$(_bm_get t | cut -d'|' -f5)\" == 'ab' ]] || exit 1
        bmrename t 'x|y' > /dev/null 2>&1 && exit 1
        bm scope t 'h|h' > /dev/null 2>&1 && exit 1
        bm 'bad|name' / > /dev/null 2>&1 && exit 1
        bm -dash / > /dev/null 2>&1 && exit 1
        [[ \"\$(_bm_get t | awk -F'|' '{print NF}')\" == 6 ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm refuses '|' and leading-dash in name/tag/scope/rename; strips tabs from tags (record stays 6 fields)"
    else
        fail_test "bm accepted a delimiter into a record"
    fi

    ## --- tags are normalized on save and rename keeps every field ---
    if zsh -c "$prelude
        bm t / --tag 'work, git' > /dev/null || exit 1
        [[ \"\$(_bm_get t | cut -d'|' -f5)\" == 'work,git' ]] || exit 1
        [[ \"\$(_bm_rows git | wc -l | xargs)\" == 1 ]] || exit 1
        bm tag t ' ops ' > /dev/null || exit 1
        [[ \"\$(_bm_get t | cut -d'|' -f5)\" == 'ops' ]] || exit 1
        bmrename t u > /dev/null || exit 1
        [[ \"\$(_bm_get u | cut -d'|' -f5)\" == 'ops' ]] || exit 1
        [[ -z \"\$(_bm_get t all)\" ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "tags normalized on save; bm ls <tag> finds them; rename keeps fields"
    else
        fail_test "tag normalization or rename lost data"
    fi

    ## --- scope: hidden entries are neither listed nor jumped to, not even fuzzily ---
    if zsh -c "$prelude
        bm here / --here > /dev/null || exit 1
        [[ \"\$(_bm_get here | cut -d'|' -f6)\" == thishost ]] || exit 1
        bm other / --scope OtherHost > /dev/null || exit 1
        [[ \"\$(_bm_get other all | cut -d'|' -f6)\" == otherhost ]] || exit 1
        [[ \"\$(_bm_rows | wc -l | xargs)\" == 1 ]] || exit 1
        [[ \"\$(_bm_rows --all | wc -l | xargs)\" == 2 ]] || exit 1
        cd /tmp; bm other > /dev/null 2>&1 && exit 1
        bm oth > /dev/null 2>&1 && exit 1
        ## re-saving keeps the scope unless one is given
        echo y | bm here \$T > /dev/null 2>&1
        [[ \"\$(_bm_get here | cut -d'|' -f6)\" == thishost ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "scope honoured on list; an unknown other host cannot be jumped to (no ssh alias); re-save keeps scope"
    else
        fail_test "scope leaked on list, jump to an unknown host succeeded, or re-save lost scope"
    fi

    ## --- a local path on the OTHER Mac becomes an ssh jump through its alias; local saves default to here ---
    if zsh -c "$prelude
        BM_HOST_SSH[otherbox]=obox; BM_HOST_LABELS[otherbox]=ob
        mkdir -p \"\$T/repo\"
        bm mine \"\$T/repo\" > /dev/null || exit 1
        [[ \"\$(_bm_get mine | cut -d'|' -f6)\" == thishost ]] || exit 1          # local default = this Mac
        bm shared \"\$T/repo\" --any > /dev/null || exit 1
        [[ \"\$(_bm_get shared | cut -d'|' -f6)\" == any ]] || exit 1
        bm theirs \"\$T/repo\" --scope otherbox > /dev/null || exit 1
        out=\$(bm theirs)
        [[ \"\$out\" == *'is on ob; ssh obox'* ]] || exit 1
        [[ \"\$out\" == *'[-t] [--] [obox]'* ]] || exit 1
        [[ \"\$out\" == *\"cd -- '\$T/repo'\"* ]] || exit 1
        bml | grep -q 'OTHER MACS' || exit 1
        bml | grep -q 'THIS MAC' || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "local saves scope to this Mac (--any opts out); a bookmark on the other Mac ssh's there via BM_HOST_SSH; list is grouped"
    else
        fail_test "other-Mac routing, default scope, or grouped listing failed"
    fi

    ## --- fuzzy matches the NAME field only, literally ---
    if zsh -c "$prelude
        mkdir -p \"\$T/work\" \"\$T/x\"
        bm proj \"\$T/work\" > /dev/null || exit 1
        bm 'a.c' \"\$T/x\" > /dev/null || exit 1
        cd /tmp; bm work > /dev/null 2>&1 && exit 1      # 'work' is only in the path
        bm abc > /dev/null 2>&1 && exit 1                # 'a.c' must not act as a regex
        bm pro > /dev/null || exit 1; [[ \"\$PWD\" == \"\$T/work\" ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "fuzzy jump: name field only, literal (no regex, no path/tag matches)"
    else
        fail_test "fuzzy jump matched outside the name or treated input as regex"
    fi

    ## --- remote: host validated, path quoted, ssh gets -- and a safe command ---
    if zsh -c "$prelude
        bm evil '-oProxyCommand=x:/tmp' > /dev/null 2>&1 && exit 1
        bm bad 'host:relative' > /dev/null 2>&1 && exit 1
        bm r \"work-mac:/tmp/it's here\" > /dev/null || exit 1
        out=\$(bm r)
        [[ \"\$out\" == *'[-t] [--] [work-mac]'* ]] || exit 1
        [[ \"\$out\" == *\"cd -- '/tmp/it'\\\\''s here'\"* ]] || exit 1
        bm home 'work-mac:' > /dev/null || exit 1
        [[ \"\$(bm home)\" == *'[--] [work-mac]'* ]] || exit 1
        ## a hostile host written straight into the file is refused at jump time
        printf 'x|-oProxyCommand=evil:/tmp|0|1||any\n' >> \"\$BOOKMARKS_FILE\"
        bm x > /dev/null 2>&1 && exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "remote: leading-dash host refused (save and jump), path quoted for the remote shell, ssh -- used"
    else
        fail_test "remote bookmark quoting or host validation failed"
    fi

    ## --- migration v1 -> v2 keeps every record, backs up, is a no-op afterwards ---
    if zsh -c "
        T=\$(mktemp -d)
        export BOOKMARKS_FILE=\"\$T/bookmarks.txt\" BOOKMARK_STACK=\"\$T/stack.txt\"
        export BM_START_FILE=\"\$T/bm-start.txt\"
        printf 'ush:/tmp:0:1700000000\nold:/var:3:1700000001\n' > \"\$BOOKMARKS_FILE\"
        source \"$src\" > /dev/null
        [[ \"\$(grep -c '|' \"\$BOOKMARKS_FILE\")\" == 2 ]] || exit 1
        [[ \"\$(_bm_get old all)\" == 'old|/var|3|1700000001||any' ]] || exit 1
        ls \"\$T\"/bookmarks.txt.v1-* > /dev/null || exit 1
        before=\$(shasum \"\$BOOKMARKS_FILE\")
        _bm_migrate; [[ \"\$(shasum \"\$BOOKMARKS_FILE\")\" == \"\$before\" ]] || exit 1
        rm -rf \"\$T\"; exit 0
    " > /dev/null 2>&1; then
        pass_test "v1 file migrates once with a backup; second load is a no-op"
    else
        fail_test "migration lost a record, made no backup, or re-ran"
    fi

    ## --- duplicate-name save with no tty cancels; bmedit takes a multi-word EDITOR ---
    if zsh -c "$prelude
        bm d / > /dev/null || exit 1
        bm d /tmp < /dev/null > /dev/null 2>&1 && exit 1
        [[ \"\$(_bm_get d | cut -d'|' -f2)\" == / ]] || exit 1
        EDITOR='/usr/bin/true --wait' bmedit > /dev/null || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "dup save without a tty cancels; bmedit works with EDITOR='cmd --flag'"
    else
        fail_test "dup-save or multi-word EDITOR handling failed"
    fi

    ## --- rewrites keep mode 644 and use a same-directory temp file ---
    if zsh -c "$prelude
        bm m / > /dev/null || exit 1
        bm m > /dev/null || exit 1
        mode=\$(stat -f '%Lp' \"\$BOOKMARKS_FILE\" 2>/dev/null || stat -c '%a' \"\$BOOKMARKS_FILE\")
        [[ \"\$mode\" == 644 ]] || exit 1
        ls \"\$T\"/bookmarks.txt.?????? > /dev/null 2>&1 && exit 1   # no temp left behind
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "rewrite leaves mode 644 and no temp file behind"
    else
        fail_test "rewrite changed the file mode or left a temp file"
    fi

    ## A fake osascript first on PATH, so no tab is opened and the real iTerm2
    ## is never asked. It has to be on PATH: the code calls `command osascript`.
    ##   asked to open, select or type into a tab -> adds its arguments to \$OSA_LOG
    ##   asked which tabs are open -> prints \$OSA_OPEN, one tab per line as
    ##                               window|tab number|tty|job|folder,
    ##                               and fails when that file is missing
    local fake_iterm="
        export OSA_LOG=\"\$T/osa.log\" OSA_OPEN=\"\$T/open.txt\" TERM_PROGRAM=iTerm.app
        mkdir -p \"\$T/bin\"
        print -r -- '#!/bin/sh' > \"\$T/bin/osascript\"
        print -r -- 'if [ \"\$2\" = \"on run argv\" ]; then printf \"%s\\n\" \"\$@\" >> \"\$OSA_LOG\"; else cat \"\$OSA_OPEN\"; fi' >> \"\$T/bin/osascript\"
        chmod +x \"\$T/bin/osascript\"; PATH=\"\$T/bin:\$PATH\"
        : > \"\$OSA_OPEN\"
        ## the line a new tab shows first, so it cannot be read as a restart
        hello() { print -r -- \"echo 'bm: this is a NEW tab, opened for \$1. The tab you were in is still open.'\"; }
    "

    ## --- bm tabs: one tab per LOCAL bookmark with the tag (2026-12-22) ---
    if zsh -c "$prelude$fake_iterm
        mkdir -p \"\$T/one\" \"\$T/it's two\" \"\$T/untagged\"
        bm one \"\$T/one\" --tag grp > /dev/null || exit 1
        bm two \"\$T/it's two\" --tag grp,x > /dev/null || exit 1
        bm other \"\$T/untagged\" > /dev/null || exit 1
        bm far somehost:/srv --tag grp > /dev/null || exit 1
        ## --dry lists the two local ones and opens nothing
        out=\$(bm tabs grp --dry) || exit 1
        [[ \"\$out\" == *one* && \"\$out\" == *two* && \"\$out\" != *far* && \"\$out\" != *other* ]] || exit 1
        [[ ! -e \"\$OSA_LOG\" ]] || exit 1
        ## no tag, a tag nobody has, an unknown option: all refused
        bm tabs > /dev/null 2>&1 && exit 1
        bm tabs nosuchtag > /dev/null 2>&1 && exit 1
        bm tabs grp --bogus > /dev/null 2>&1 && exit 1
        ## outside iTerm2 it refuses and opens nothing, dry run or not
        TERM_PROGRAM=Apple_Terminal bm tabs grp > /dev/null 2>&1 && exit 1
        TERM_PROGRAM=Apple_Terminal bm tabs grp --dry > /dev/null 2>&1 && exit 1
        [[ ! -e \"\$OSA_LOG\" ]] || exit 1
        ## inside iTerm2: two tabs, each with its name and a cd to the quoted folder
        bm tabs grp > /dev/null 2>&1 || exit 1
        [[ \"\$(grep -c '^on run argv\$' \"\$OSA_LOG\")\" == 2 ]] || exit 1
        grep -qxF 'one' \"\$OSA_LOG\" || exit 1
        ## the line typed into the tab: the cd, then the line that says bm opened it
        grep -qxF \"cd '\$T/it'\\\\''s two' && \$(hello two)\" \"\$OSA_LOG\" || exit 1
        ## the tab is opened the way a tab opened by hand is: no start command.
        ## The script gets two arguments, the name and the line to type, and
        ## the line after them is the start of the next tab's script.
        grep -qF 'set newTab to (create tab with default profile)' \"\$OSA_LOG\" || exit 1
        grep -qF 'NO_TMUX' \"\$OSA_LOG\" && exit 1
        [[ \"\$(grep -A3 -xF 'end run' \"\$OSA_LOG\" | sed -n 2p)\" == 'one' ]] || exit 1
        [[ \"\$(grep -A3 -xF 'end run' \"\$OSA_LOG\" | sed -n 4p)\" == '-e' ]] || exit 1
        ## --claude adds a claude start, named after the bookmark
        : > \"\$OSA_LOG\"
        bm tabs grp --claude > /dev/null 2>&1 || exit 1
        grep -qxF \"cd '\$T/one' && \$(hello one) && claude --name 'one'\" \"\$OSA_LOG\" || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm tabs opens one tab per local tagged bookmark, quotes the folder, and --dry opens nothing"
    else
        fail_test "bm tabs opened the wrong tabs, or opened one when it should not"
    fi

    ## --- bm tabs: a folder that already has a tab is skipped; --continue (2026-12-22) ---
    ## The chat folder name is worked out here with sed, not with the code's
    ## own expression, so the test does not just repeat the code.
    if zsh -c "$prelude$fake_iterm
        export BM_CLAUDE_PROJECTS=\"\$T/projects\"
        mkdir -p \"\$T/one\" \"\$T/it's two\"
        bm one \"\$T/one\" --tag grp > /dev/null || exit 1
        bm two \"\$T/it's two\" --tag grp > /dev/null || exit 1
        ## iTerm2 says a tab already sits in one's folder: only two opens
        print -r -- \"w|1|/dev/ttys001|zsh|\$T/one\" > \"\$OSA_OPEN\"
        out=\$(bm tabs grp --dry) || exit 1
        print -r -- \"\$out\" | grep -q '^   one  *already open' || exit 1
        print -r -- \"\$out\" | grep -q '^   two  */' || exit 1
        [[ ! -e \"\$OSA_LOG\" ]] || exit 1
        bm tabs grp --claude > /dev/null 2>&1 || exit 1
        [[ \"\$(grep -c '^on run argv\$' \"\$OSA_LOG\")\" == 1 ]] || exit 1
        grep -qF \"claude --name 'two'\" \"\$OSA_LOG\" || exit 1
        grep -qF \"claude --name 'one'\" \"\$OSA_LOG\" && exit 1
        ## iTerm2 gives no list: stop and open nothing, never open doubles on a guess
        rm \"\$OSA_OPEN\" \"\$OSA_LOG\"
        bm tabs grp > /dev/null 2>&1 && exit 1
        [[ ! -e \"\$OSA_LOG\" ]] || exit 1
        ## --continue: one has a saved chat and picks it up; two has none and starts new
        : > \"\$OSA_OPEN\"
        chats=\"\$T/projects/\$(print -r -- \"\$T/one\" | sed 's/[^A-Za-z0-9]/-/g')\"
        mkdir -p \"\$chats\"; : > \"\$chats/chat.jsonl\"
        bm tabs grp --continue > /dev/null 2>&1 || exit 1
        grep -qxF \"cd '\$T/one' && \$(hello one) && claude --continue\" \"\$OSA_LOG\" || exit 1
        grep -qF \"still open.' && claude --name 'two'\" \"\$OSA_LOG\" || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm tabs skips a folder that already has a tab, stops when iTerm2 gives no list, and --continue picks up a saved chat"
    else
        fail_test "bm tabs opened a second tab in an open folder, opened on a guess, or --continue chose wrong"
    fi

    ## --- bm tab, bm tabs ls / save / restore: tabs and their Claude sessions (2026-12-22) ---
    ## bm tab was named bm go on its first day.
    ## A fake claude prints \$CLAUDE_JSON. A fake ps gives pid 111 the tty
    ## ttys001, 222 ttys002 and 333 ttys003. jq is the real one. The yes/no
    ## question of restore is answered yes.
    if zsh -c "$prelude$fake_iterm
        export BOOKMARK_TABS=\"\$T/tabs.txt\" CLAUDE_JSON=\"\$T/claude.json\"
        _bm_confirm() { return 0; }
        print -r -- '#!/bin/sh' > \"\$T/bin/claude\"
        print -r -- 'cat \"\$CLAUDE_JSON\"' >> \"\$T/bin/claude\"
        print -r -- '#!/bin/sh' > \"\$T/bin/ps\"
        print -r -- 'case \"\$*\" in *\"-p 111\") echo ttys001 ;; *\"-p 222\") echo ttys002 ;; *\"-p 333\") echo ttys003 ;; esac' >> \"\$T/bin/ps\"
        chmod +x \"\$T/bin/claude\" \"\$T/bin/ps\"; rehash
        mkdir -p \"\$T/one\" \"\$T/two\" \"\$T/three\"
        bm one \"\$T/one\" > /dev/null || exit 1
        bm two \"\$T/two\" > /dev/null || exit 1
        bm three \"\$T/three\" > /dev/null || exit 1
        ## three tabs; tabs 2 and 3 sit in the SAME folder. The arguments say what runs in each.
        fake_tabs() { print -r -- \"w|1|/dev/ttys001|\$1|\$T/one\"; print -r -- \"w|2|/dev/ttys002|\$2|\$T/two\"; print -r -- \"w|3|/dev/ttys003|\$3|\$T/two\"; }
        fake_tabs claude claude claude > \"\$OSA_OPEN\"
        print -r -- '[{\"pid\":111,\"status\":\"busy\",\"sessionId\":\"aaaa-1\"},{\"pid\":222,\"status\":\"idle\",\"sessionId\":\"cccc-2\"},{\"pid\":333,\"status\":\"busy\",\"sessionId\":\"dddd-3\"},{\"kind\":\"background\",\"sessionId\":\"eeee-4\"}]' > \"\$CLAUDE_JSON\"
        ## ls: tab number, what runs, Claude's status, the bookmark's name
        out=\$(bm tabs ls) || exit 1
        print -r -- \"\$out\" | grep -Eq '^ +1 +claude +busy +one\$' || exit 1
        print -r -- \"\$out\" | grep -Eq '^ +2 +claude +idle +two\$' || exit 1
        print -r -- \"\$out\" | grep -q '3 tabs, 3 with a Claude session' || exit 1
        ## tab: the open tab is selected by its tty, and no new tab opens
        bm tab two > /dev/null || exit 1
        grep -q 'tell tab tabNumber of w to select' \"\$OSA_LOG\" || exit 1
        grep -qxF '/dev/ttys002' \"\$OSA_LOG\" || exit 1
        grep -q 'create tab' \"\$OSA_LOG\" && exit 1
        ## a bookmark no tab is in: a new tab opens in its folder
        : > \"\$OSA_LOG\"
        bm tab three > /dev/null || exit 1
        grep -q 'create tab' \"\$OSA_LOG\" || exit 1
        grep -qxF \"cd '\$T/three' && \$(hello three)\" \"\$OSA_LOG\" || exit 1
        bm tab nosuch > /dev/null 2>&1 && exit 1
        ## outside iTerm2 it refuses, and nothing is selected or opened
        : > \"\$OSA_LOG\"
        TERM_PROGRAM=Apple_Terminal bm tab two > /dev/null 2>&1 && exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## tab and tabs are one letter apart. Each names the other when it is
        ## given the other's word, and nothing is opened or selected on the way.
        bm tag one grp > /dev/null || exit 1
        out=\$(bm tab grp 2>&1) && exit 1
        [[ \"\$out\" == *'bm tabs grp'* ]] || exit 1
        ## `bm tab ls` and `bm tab list` are what he typed to see what there
        ## is (Mark, 2026-12-23). Until that day they only pointed to
        ## `bm tabs ls`. Now they show that list. `save` and `restore` still
        ## only point: those two act.
        out=\$(bm tab ls 2>&1) || exit 1
        [[ \"\$out\" == *'3 tabs'* ]] || exit 1
        out=\$(bm tab list 2>&1) || exit 1
        [[ \"\$out\" == *'3 tabs'* ]] || exit 1
        out=\$(bm tabs list 2>&1) || exit 1
        [[ \"\$out\" == *'3 tabs'* ]] || exit 1
        out=\$(bm tab save 2>&1) && exit 1
        [[ \"\$out\" == *'bm tabs save'* ]] || exit 1
        out=\$(bm tabs two 2>&1) && exit 1
        [[ \"\$out\" == *'bm tab two'* ]] || exit 1
        out=\$(bm tabs nosuchtag 2>&1) && exit 1
        [[ \"\$out\" == *'bm tags'* ]] || exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## the old name, bm go: it points to bm tab, and it saves no bookmark
        ## called go, not even from a folder that holds one of the name given
        out=\$(cd \"\$T\" && bm go two 2>&1) && exit 1
        [[ \"\$out\" == *'bm tab two'* ]] || exit 1
        grep -q '^go|' \"\$BOOKMARKS_FILE\" && exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## save: one line per tab, in tab order
        bm tabs save > /dev/null || exit 1
        want=\$(printf '%s\n' \"aaaa-1|\$T/one\" \"cccc-2|\$T/two\" \"dddd-3|\$T/two\")
        [[ \"\$(< \"\$BOOKMARK_TABS\")\" == \"\$want\" ]] || exit 1
        ## after a reboot the tabs are back at a prompt and no claude runs.
        ## A save made now must keep every remembered session.
        fake_tabs zsh zsh zsh > \"\$OSA_OPEN\"
        print -r -- '[]' > \"\$CLAUDE_JSON\"
        bm tabs save > /dev/null || exit 1
        [[ \"\$(< \"\$BOOKMARK_TABS\")\" == \"\$want\" ]] || exit 1
        ## restore --dry types nothing
        : > \"\$OSA_LOG\"
        bm tabs restore --dry > /dev/null || exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## the question is answered no: nothing is typed
        _bm_confirm() { return 1; }
        bm tabs restore > /dev/null 2>&1 && exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        _bm_confirm() { return 0; }
        ## restore: each tab gets its OWN session, the two in one folder too
        bm tabs restore > /dev/null || exit 1
        [[ \"\$(grep -c '^on run argv\$' \"\$OSA_LOG\")\" == 3 ]] || exit 1
        grep -A1 -xF '/dev/ttys001' \"\$OSA_LOG\" | grep -qxF 'claude --resume aaaa-1' || exit 1
        grep -A1 -xF '/dev/ttys002' \"\$OSA_LOG\" | grep -qxF 'claude --resume cccc-2' || exit 1
        grep -A1 -xF '/dev/ttys003' \"\$OSA_LOG\" | grep -qxF 'claude --resume dddd-3' || exit 1
        ## left alone: a tab that runs something else (1), a tab where claude runs again (2)
        fake_tabs vim zsh zsh > \"\$OSA_OPEN\"
        print -r -- '[{\"pid\":222,\"status\":\"busy\",\"sessionId\":\"ffff-9\"}]' > \"\$CLAUDE_JSON\"
        : > \"\$OSA_LOG\"
        bm tabs restore > /dev/null || exit 1
        [[ \"\$(grep -c '^on run argv\$' \"\$OSA_LOG\")\" == 1 ]] || exit 1
        grep -qxF 'claude --resume dddd-3' \"\$OSA_LOG\" || exit 1
        ## a hand-edited line that is not a session id is never typed into a shell
        print -r -- \"x;touch \$T/pwned|\$T/one\" > \"\$BOOKMARK_TABS\"
        fake_tabs zsh zsh zsh > \"\$OSA_OPEN\"; print -r -- '[]' > \"\$CLAUDE_JSON\"; : > \"\$OSA_LOG\"
        bm tabs restore > /dev/null 2>&1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## iTerm2 reports no tabs at all, or gives no list: save fails and
        ## the file stays as it was. A good save is never replaced by an empty one.
        before=\$(< \"\$BOOKMARK_TABS\"); : > \"\$OSA_OPEN\"
        bm tabs save > /dev/null 2>&1 && exit 1
        [[ \"\$(< \"\$BOOKMARK_TABS\")\" == \"\$before\" ]] || exit 1
        rm \"\$OSA_OPEN\"
        bm tabs save > /dev/null 2>&1 && exit 1
        [[ \"\$(< \"\$BOOKMARK_TABS\")\" == \"\$before\" ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm tab selects the open tab and names bm tabs when given its word; bm tabs ls shows Claude's status; save keeps sessions across a reboot; restore gives each tab its own and types nothing unsafe"
    else
        fail_test "bm tab, bm tabs ls, save or restore is wrong"
    fi

    ## --- bm tab NAME --claude: one folder, one tab, with Claude (2026-12-23) ---
    ## Four cases, by what is in the bookmark's folder: no tab (open one and
    ## start Claude), a tab at a shell prompt (go there and type the start),
    ## a tab where Claude runs (go there, type nothing), a tab that runs
    ## something else (go there, type nothing, say so, fail).
    ## In the log a typed line follows its tty; a select ends with its tty.
    if zsh -c "$prelude$fake_iterm
        mkdir -p \"\$T/one\" \"\$T/three\"
        bm one \"\$T/one\" > /dev/null || exit 1
        bm three \"\$T/three\" > /dev/null || exit 1
        typed() { grep -A1 -xF \"\$1\" \"\$OSA_LOG\" | grep -qxF \"\$2\"; }
        ## no tab in the folder: a new tab, and the line typed into it starts Claude
        bm tab three --claude > /dev/null || exit 1
        grep -q 'create tab' \"\$OSA_LOG\" || exit 1
        grep -qxF \"cd '\$T/three' && \$(hello three) && claude --name 'three'\" \"\$OSA_LOG\" || exit 1
        ## the option may come first
        : > \"\$OSA_LOG\"
        bm tab --claude three > /dev/null || exit 1
        grep -qF \"claude --name 'three'\" \"\$OSA_LOG\" || exit 1
        ## a tab at a shell prompt: selected, and the start is typed into THAT tab
        print -r -- \"w|1|/dev/ttys001|zsh|\$T/one\" > \"\$OSA_OPEN\"
        : > \"\$OSA_LOG\"
        out=\$(bm tab one --claude) || exit 1
        grep -q 'tell tab tabNumber of w to select' \"\$OSA_LOG\" || exit 1
        typed /dev/ttys001 \"claude --name 'one'\" || exit 1
        grep -q 'create tab' \"\$OSA_LOG\" && exit 1
        [[ \"\$out\" == *'Started Claude'* ]] || exit 1
        ## without --claude nothing is typed into it
        : > \"\$OSA_LOG\"
        bm tab one > /dev/null || exit 1
        grep -qF 'claude' \"\$OSA_LOG\" && exit 1
        ## Claude already runs there: selected, nothing typed, still a success
        print -r -- \"w|1|/dev/ttys001|claude|\$T/one\" > \"\$OSA_OPEN\"
        : > \"\$OSA_LOG\"
        out=\$(bm tab one --claude) || exit 1
        grep -q 'tell tab tabNumber of w to select' \"\$OSA_LOG\" || exit 1
        grep -qF 'claude --name' \"\$OSA_LOG\" && exit 1
        [[ \"\$out\" == *'already runs'* ]] || exit 1
        ## something else runs there: selected, nothing typed, it says what, and fails
        print -r -- \"w|1|/dev/ttys001|vim|\$T/one\" > \"\$OSA_OPEN\"
        : > \"\$OSA_LOG\"
        out=\$(bm tab one --claude 2>&1) && exit 1
        grep -q 'tell tab tabNumber of w to select' \"\$OSA_LOG\" || exit 1
        grep -qF 'claude --name' \"\$OSA_LOG\" && exit 1
        [[ \"\$out\" == *vim* ]] || exit 1
        ## an option it does not know: refused before iTerm2 is asked anything
        : > \"\$OSA_LOG\"
        bm tab one --bogus > /dev/null 2>&1 && exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## a name copied with the comma or period that followed it in a
        ## sentence (Mark, 2026-12-23: 'bm tab gh_runners,'): read as the
        ## bookmark, and it says so. The exact name wins when it exists.
        print -r -- \"w|1|/dev/ttys001|zsh|\$T/one\" > \"\$OSA_OPEN\"
        : > \"\$OSA_LOG\"
        out=\$(bm tab one, 2>&1) || exit 1
        [[ \"\$out\" == *\"read as 'one'\"* ]] || exit 1
        grep -qxF '/dev/ttys001' \"\$OSA_LOG\" || exit 1
        bm tab one. > /dev/null 2>&1 || exit 1
        bm tab nosuch, > /dev/null 2>&1 && exit 1
        mkdir -p \"\$T/dot\"; bm one. \"\$T/dot\" > /dev/null || exit 1
        : > \"\$OSA_LOG\"
        out=\$(bm tab one. 2>&1) || exit 1
        [[ \"\$out\" != *'read as'* ]] || exit 1
        grep -q 'create tab' \"\$OSA_LOG\" || exit 1
        ## the same for a plain jump
        ## (not inside \$( ): a cd in there would not move this shell)
        cd /; bm three, > \"\$T/jump.out\" 2>&1 || exit 1
        [[ \"\$PWD\" == \"\$T/three\" && \"\$(< \"\$T/jump.out\")\" == *\"read as 'three'\"* ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm tab NAME --claude starts Claude in a new tab or at a shell prompt, and types nothing into a tab that is busy"
    else
        fail_test "bm tab NAME --claude started Claude in the wrong place, or typed into a busy tab"
    fi

    ## --- bm tab with no name: a pick list, so no name has to be remembered (2026-12-23) ---
    ## Mark: "what hard is i am force to remember all my names!"
    ## A fake fzf keeps what it was shown in menu.txt and picks the first row
    ## that holds \$FZF_PICK. A pick that matches no row is a cancelled menu.
    ## The second list, what to start, is told apart by its prompt. It is
    ## kept in startmenu.txt and answered by \$FZF_START. With no \$FZF_START
    ## the first row is taken, and that row starts nothing.
    local fake_fzf="
        fzf() {
            if [[ \"\$*\" == *'start> '* ]]; then
                command tee \"\$T/startmenu.txt\" | command grep -m1 -F -- \"\${FZF_START:-just go}\"
            else
                command tee \"\$T/menu.txt\" | command grep -m1 -F -- \"\$FZF_PICK\"
            fi
        }
    "
    if zsh -c "$prelude$fake_iterm
        $fake_fzf
        ## a fake claude with no sessions, so the real one is never asked. The
        ## what-to-start list (next test) gets its first row: start nothing
        export CLAUDE_JSON=\"\$T/claude.json\"; print -r -- '[]' > \"\$CLAUDE_JSON\"
        print -r -- '#!/bin/sh' > \"\$T/bin/claude\"
        print -r -- 'cat \"\$CLAUDE_JSON\"' >> \"\$T/bin/claude\"
        chmod +x \"\$T/bin/claude\"; rehash
        mkdir -p \"\$T/one\" \"\$T/three\"
        bm one \"\$T/one\" > /dev/null || exit 1
        bm three \"\$T/three\" > /dev/null || exit 1
        bm far somehost:/srv > /dev/null || exit 1
        print -r -- \"w|4|/dev/ttys001|zsh|\$T/one\" > \"\$OSA_OPEN\"
        ## the menu: every local bookmark, the open one with its tab number,
        ## and no remote one. The row picked has no tab, so one is opened
        FZF_PICK=three bm tab > /dev/null || exit 1
        grep -qE \$'^one\tone +tab 4' \"\$T/menu.txt\" || exit 1
        grep -q \$'^three\t' \"\$T/menu.txt\" || exit 1
        grep -q 'tab 4' <(grep '^three' \"\$T/menu.txt\") && exit 1
        grep -q '^far' \"\$T/menu.txt\" && exit 1
        grep -q 'create tab' \"\$OSA_LOG\" || exit 1
        grep -qxF \"cd '\$T/three' && \$(hello three)\" \"\$OSA_LOG\" || exit 1
        ## picking the one that is open goes to its tab, and opens nothing
        : > \"\$OSA_LOG\"
        out=\$(FZF_PICK=one bm tab) || exit 1
        grep -qxF '/dev/ttys001' \"\$OSA_LOG\" || exit 1
        grep -q 'create tab' \"\$OSA_LOG\" && exit 1
        [[ \"\$out\" == *'one is tab 4'* ]] || exit 1
        ## --claude goes with the pick
        : > \"\$OSA_LOG\"
        FZF_PICK=three bm tab --claude > /dev/null || exit 1
        grep -qF \"claude --name 'three'\" \"\$OSA_LOG\" || exit 1
        ## a cancelled menu does nothing and is not a success
        : > \"\$OSA_LOG\"
        FZF_PICK=__no_such_row__ bm tab > /dev/null 2>&1 && exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## outside iTerm2 no menu is shown
        rm -f \"\$T/menu.txt\"
        TERM_PROGRAM=Apple_Terminal FZF_PICK=one bm tab > /dev/null 2>&1 && exit 1
        [[ ! -e \"\$T/menu.txt\" ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm tab with no name shows a pick list of the local bookmarks with their tab numbers, and goes to the one picked"
    else
        fail_test "bm tab with no name: the pick list is wrong, or the pick went to the wrong place"
    fi

    ## --- the pick list says where Claude runs, and offers to start it (2026-12-23) ---
    ## Mark: "can we make it smart to see if claude is running in each of them
    ## or not and can we have it ask like a yn if want ot start a claude code
    ## sesson with session name?"
    ## Then, the same hour: "should we make it detect if fact claude or copilot
    ## and maybe later opencode?" and "for session that not have anything
    ## running can i get a list of basic thing to start and it config what it
    ## use as  args for the tools". So the y/n became a short list, read from
    ## a file of his.
    ## Five folders: one has a tab at a shell prompt, two a tab where Claude
    ## is idle, four a tab that runs vim, five a tab that runs copilot, three
    ## no tab.
    if zsh -c "$prelude$fake_iterm
        $fake_fzf
        export CLAUDE_JSON=\"\$T/claude.json\"
        print -r -- '[{\"pid\":222,\"status\":\"idle\",\"sessionId\":\"cccc-2\"}]' > \"\$CLAUDE_JSON\"
        print -r -- '#!/bin/sh' > \"\$T/bin/claude\"
        print -r -- 'cat \"\$CLAUDE_JSON\"' >> \"\$T/bin/claude\"
        print -r -- '#!/bin/sh' > \"\$T/bin/ps\"
        print -r -- 'case \"\$*\" in *\"-p 222\") echo ttys002 ;; esac' >> \"\$T/bin/ps\"
        chmod +x \"\$T/bin/claude\" \"\$T/bin/ps\"; rehash
        typed() { grep -A1 -xF \"\$1\" \"\$OSA_LOG\" | grep -qxF \"\$2\"; }
        ## start over: empty log, and no start list left from the case before
        fresh() { : > \"\$OSA_LOG\"; rm -f \"\$T/startmenu.txt\"; }
        mkdir -p \"\$T/one\" \"\$T/two\" \"\$T/three\" \"\$T/four\" \"\$T/five\"
        for b in one two three four five; do bm \$b \"\$T/\$b\" > /dev/null || exit 1; done
        print -r -- \"w|4|/dev/ttys001|zsh|\$T/one\" > \"\$OSA_OPEN\"
        print -r -- \"w|5|/dev/ttys002|claude|\$T/two\" >> \"\$OSA_OPEN\"
        print -r -- \"w|6|/dev/ttys003|vim|\$T/four\" >> \"\$OSA_OPEN\"
        print -r -- \"w|7|/dev/ttys004|copilot|\$T/five\" >> \"\$OSA_OPEN\"
        ## the menu: a third column says what runs in the tab. Copilot is
        ## known as an AI tool, not shown as some other program
        FZF_PICK=__no_such_row__ bm tab > /dev/null 2>&1
        ## (a row is name<TAB>the text shown; the name is what comes back)
        grep -qxE \$'one\tone +tab 4 +no AI' \"\$T/menu.txt\" || exit 1
        grep -qxE \$'two\ttwo +tab 5 +claude idle' \"\$T/menu.txt\" || exit 1
        grep -qxE \$'four\tfour +tab 6 +runs vim' \"\$T/menu.txt\" || exit 1
        grep -qxE \$'five\tfive +tab 7 +copilot' \"\$T/menu.txt\" || exit 1
        grep -qxE \$'three\tthree +-' \"\$T/menu.txt\" || exit 1
        ## the tab list counts it too
        out=\$(bm tabs ls) || exit 1
        [[ \"\$out\" == *'4 tabs, 1 with a Claude session, 1 with copilot'* ]] || exit 1
        ## the columns sit close: no long look sideways. The first real menu
        ## had the Claude word at column 52. Longest name here is 5 letters.
        awk -F'\t' '\$1 == \"two\" { exit (index(\$2, \"claude idle\") <= 20 ? 0 : 1) }' \"\$T/menu.txt\" || exit 1
        [[ ! -e \"\$T/startmenu.txt\" ]] || exit 1
        ## no tab, and claude picked from the start list. The list: its first
        ## row starts nothing, and each tool has the bookmark's name filled in
        fresh
        FZF_START=claude FZF_PICK=three bm tab > /dev/null || exit 1
        head -1 \"\$T/startmenu.txt\" | grep -q \$'^-\t.*just go' || exit 1
        grep \$'^claude\t' \"\$T/startmenu.txt\" | grep -qF \"claude --name 'three'\" || exit 1
        grep \$'^copilot\t' \"\$T/startmenu.txt\" | grep -qF \"copilot --name 'three'\" || exit 1
        grep -qxF \"cd '\$T/three' && \$(hello three) && claude --name 'three'\" \"\$OSA_LOG\" || exit 1
        ## the file the list comes from was written, for him to change
        grep -q '^claude' \"\$BM_START_FILE\" || exit 1
        ## no tab, the first row taken: the new tab opens with nothing started
        fresh
        FZF_PICK=three bm tab > /dev/null || exit 1
        grep -qxF \"cd '\$T/three' && \$(hello three)\" \"\$OSA_LOG\" || exit 1
        ## a tab at a shell prompt, copilot picked: go there, and it is typed in
        fresh
        FZF_START=copilot FZF_PICK=one bm tab > /dev/null || exit 1
        grep -qxF '/dev/ttys001' \"\$OSA_LOG\" || exit 1
        typed /dev/ttys001 \"copilot --name 'one'\" || exit 1
        ## the same, the first row taken: go there, nothing typed
        fresh
        FZF_PICK=one bm tab > /dev/null || exit 1
        grep -qxF '/dev/ttys001' \"\$OSA_LOG\" || exit 1
        grep -qF -- '--name' \"\$OSA_LOG\" && exit 1
        ## the start list closed with Escape: nothing at all happens
        fresh
        FZF_START=__no_such_row__ FZF_PICK=one bm tab > /dev/null 2>&1 && exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## Claude runs there already: no list, nothing typed
        fresh
        FZF_START=claude FZF_PICK=two bm tab > /dev/null || exit 1
        [[ ! -e \"\$T/startmenu.txt\" ]] || exit 1
        grep -qxF '/dev/ttys002' \"\$OSA_LOG\" || exit 1
        grep -qF -- '--name' \"\$OSA_LOG\" && exit 1
        ## Copilot runs there: the same
        fresh
        FZF_START=claude FZF_PICK=five bm tab > /dev/null || exit 1
        [[ ! -e \"\$T/startmenu.txt\" ]] || exit 1
        grep -qxF '/dev/ttys004' \"\$OSA_LOG\" || exit 1
        grep -qF -- '--name' \"\$OSA_LOG\" && exit 1
        ## something else runs there: no list, he is only going there, and it is a success
        fresh
        FZF_START=claude FZF_PICK=four bm tab > /dev/null || exit 1
        [[ ! -e \"\$T/startmenu.txt\" ]] || exit 1
        grep -qF -- '--name' \"\$OSA_LOG\" && exit 1
        ## a name typed by hand gets no list
        fresh
        FZF_START=claude bm tab one > /dev/null || exit 1
        [[ ! -e \"\$T/startmenu.txt\" ]] || exit 1
        grep -qF -- '--name' \"\$OSA_LOG\" && exit 1
        ## --claude was given: that is the answer, so no list
        fresh
        FZF_START=copilot FZF_PICK=three bm tab --claude > /dev/null || exit 1
        [[ ! -e \"\$T/startmenu.txt\" ]] || exit 1
        grep -qF \"claude --name 'three'\" \"\$OSA_LOG\" || exit 1
        ## --claude on a tab where Copilot runs: said, nothing typed, no failure
        fresh
        out=\$(bm tab five --claude) || exit 1
        [[ \"\$out\" == *'Copilot already runs'* ]] || exit 1
        grep -qF -- '--name' \"\$OSA_LOG\" && exit 1
        ## his own file: his rows are the list, his args are used, a comment
        ## and a line with no bar are skipped, and the file is left as he wrote it
        print -r -- '# mine' > \"\$BM_START_FILE\"
        print -r -- 'lazy | lazygit' >> \"\$BM_START_FILE\"
        print -r -- 'claude | claude --name {name} --model best' >> \"\$BM_START_FILE\"
        print -r -- 'no bar here' >> \"\$BM_START_FILE\"
        sum=\$(cksum < \"\$BM_START_FILE\")
        fresh
        FZF_START=lazy FZF_PICK=one bm tab > /dev/null || exit 1
        typed /dev/ttys001 'lazygit' || exit 1
        grep -q \$'^copilot\t' \"\$T/startmenu.txt\" && exit 1
        grep -q 'no bar' \"\$T/startmenu.txt\" && exit 1
        grep -q 'mine' \"\$T/startmenu.txt\" && exit 1
        grep \$'^claude\t' \"\$T/startmenu.txt\" | grep -qF \"claude --name 'one' --model best\" || exit 1
        fresh
        bm tab three --claude > /dev/null || exit 1
        grep -qxF \"cd '\$T/three' && \$(hello three) && claude --name 'three' --model best\" \"\$OSA_LOG\" || exit 1
        [[ \"\$(cksum < \"\$BM_START_FILE\")\" == \"\$sum\" ]] || exit 1
        ## his file has no claude row: --claude still starts a plain named claude
        print -r -- 'lazy | lazygit' > \"\$BM_START_FILE\"
        fresh
        bm tab three --claude > /dev/null || exit 1
        grep -qxF \"cd '\$T/three' && \$(hello three) && claude --name 'three'\" \"\$OSA_LOG\" || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "the pick list tells Claude and Copilot from other programs, and offers his own list of things to start where nothing runs"
    else
        fail_test "the pick list: the AI column is wrong, or the list of things to start is wrong or was shown when it should not be"
    fi

    ## --- a jump in an iTerm2 tab takes the tab's name with it (2026-12-24) ---
    ## Mark had a tab opened for gh_platform, did \`bm melanoma\` in it, and the
    ## tab bar still said gh_platform. The name is set by a script that looks
    ## the tab up by its tty. That took 517 ms for real with 17 tabs, so it
    ## runs behind the jump: the fake osascript here sleeps a second, and the
    ## jump must still come back at once.
    if zsh -c "$prelude$fake_iterm
        zmodload zsh/datetime
        print -r -- '#!/bin/sh' > \"\$T/bin/osascript\"
        print -r -- 'sleep 1; printf \"%s\\n\" \"\$@\" >> \"\$OSA_LOG\"' >> \"\$T/bin/osascript\"
        _bm_this_tty() { print -r -- /dev/ttys009; }
        ## wait for the script that runs behind the jump, at most 5 seconds
        named() { local i; for i in {1..50}; do grep -A1 -xF /dev/ttys009 \"\$OSA_LOG\" 2>/dev/null | grep -qxF \"\$1\" && return 0; sleep 0.1; done; return 1; }
        mkdir -p \"\$T/one\" \"\$T/three\" \"\$T/plain\"
        bm one \"\$T/one\" > /dev/null || exit 1
        bm three \"\$T/three\" > /dev/null || exit 1
        ## a jump: the tab of this shell is named after the bookmark, and
        ## the jump does not wait for it
        : > \"\$OSA_LOG\"; cd /
        t=\$EPOCHREALTIME
        bm three > /dev/null || exit 1
        (( EPOCHREALTIME - t < 0.7 )) || exit 1
        [[ \"\$PWD\" == \"\$T/three\" ]] || exit 1
        named three || exit 1
        ## the script leaves a tab alone that has a title typed by hand
        grep -qF 'tab.titleOverride' \"\$OSA_LOG\" || exit 1
        ## a fuzzy jump names it after the bookmark found, not the letters typed
        : > \"\$OSA_LOG\"; cd /
        bm thr > /dev/null || exit 1
        named three || exit 1
        ## back: the name goes back too. A folder that is no bookmark gives its own name
        : > \"\$OSA_LOG\"; cd \"\$T/one\"
        bm three > /dev/null || exit 1
        named three || exit 1
        : > \"\$OSA_LOG\"
        bm back > /dev/null || exit 1
        named one || exit 1
        : > \"\$OSA_LOG\"; cd \"\$T/plain\"
        bm three > /dev/null || exit 1
        named three || exit 1
        : > \"\$OSA_LOG\"
        bm back > /dev/null || exit 1
        named plain || exit 1
        ## a jump that fails names nothing
        : > \"\$OSA_LOG\"
        bm nosuchbookmark > /dev/null 2>&1 && exit 1
        sleep 1.5; [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## not in iTerm2: nothing is asked of it
        : > \"\$OSA_LOG\"; cd /
        TERM_PROGRAM=Apple_Terminal bm three > /dev/null || exit 1
        sleep 1.5; [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## no tty (a script, a pipe): the same
        _bm_this_tty() { :; }
        : > \"\$OSA_LOG\"; cd /
        bm three > /dev/null || exit 1
        sleep 1.5; [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "a jump in an iTerm2 tab names the tab after the bookmark, behind the jump, and bm back names it back"
    else
        fail_test "a jump did not name its tab, or waited for it, or named one when it should not"
    fi

    ## --- the list and the menu: group, mark and order for every kind of row (2026-12-23) ---
    ## The rows are written straight into the file, one of each kind: a
    ## folder here, a folder missing here, one for all Macs, one with no
    ## scope, a folder on another Mac, a remote host, and a remote host that
    ## belongs to another Mac (never listed).
    if zsh -c "$prelude
        mkdir -p \"\$T/ok\"
        printf '%s\n' \
           \"low|\$T/ok|1|0||thishost\" \
           \"gone|\$T/nope|5|0|t1|thishost\" \
           \"top|\$T/ok|9|0|t1|any\" \
           \"bare|\$T/ok|0|0||\" \
           \"far|/Users/x|3|0||marks-macbook-pro\" \
           \"box|host1:/var|2|0|t1|any\" \
           \"hidden|host2:/x|8|0|t1|marks-macbook-pro\" > \"\$BOOKMARKS_FILE\"
        ## the list cut down to heading, or mark and name, in the order shown
        shape() { grep -E '^  (✓|✗|⇄|THIS MAC|OTHER MACS|REMOTE HOSTS)' | awk '{ print \$1, \$2 }' | paste -sd'|' -; }
        [[ \"\$(bml | shape)\" == 'THIS MAC|✓ top|✗ gone|✓ low|✓ bare|OTHER MACS|⇄ far|REMOTE HOSTS|⇄ box' ]] || exit 1
        ## with a tag: a group that has no row left gets no heading
        [[ \"\$(bml t1 | shape)\" == 'THIS MAC|✓ top|✗ gone|REMOTE HOSTS|⇄ box' ]] || exit 1
        bml | grep -q 'hidden' && exit 1
        bml | grep -E '^  ✓ top ' | grep -qF '[t1]  (all Macs)  (used 9)' || exit 1
        bml | grep -E '^  ⇄ far ' | grep -qF '@mbp  (used 3)' || exit 1
        bml | grep -E '^  ✓ bare ' | grep -Eq 'all Macs|used' && exit 1
        ## the menu gets the same rows in the same order
        fzf() { command cat > \"\$T/menu\"; return 1; }
        bm > /dev/null 2>&1
        want=\$(printf '%s\t%s\t%s\t%s\n' '✓ @any' top \"\$T/ok\" t1  '✗ @thishost' gone \"\$T/nope\" t1  '✓ @thishost' low \"\$T/ok\" -  '✓ @any' bare \"\$T/ok\" -  '⇄ @mbp' far /Users/x -  '⇄ @any' box host1:/var t1)
        [[ \"\$(< \"\$T/menu\")\" == \"\$want\" ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm ls and the menu: every kind of row is in its group, with its mark, most used first; a remote host of another Mac is never listed"
    else
        fail_test "bm ls or the menu has a row in the wrong group, with the wrong mark or order, or lists a hidden one"
    fi

    ## --- nothing left in the shell, no question answers itself, a colon in a name, bm back per shell (2026-12-23) ---
    if zsh -c "$prelude
        mkdir -p \"\$T/one\" \"\$T/two\" \"\$T/start\" \"\$T/elsewhere\"
        bm one \"\$T/one\" > /dev/null || exit 1
        bm onetwo \"\$T/two\" > /dev/null || exit 1
        ## the commands that loop over the file leave no variable behind.
        ## 'bm on' matches two names, so it runs the loop that lists matches.
        _describe() { :; }
        V=(name target count ts tags scope extra rest n t c tg sc dir)
        unset \$V 2> /dev/null
        bml > /dev/null; bmstats > /dev/null; bmcheck > /dev/null; bm prune > /dev/null 2>&1
        bm on > /dev/null 2>&1
        _bm_names_desc
        for v in \$V; do (( \${(P)+v} )) && exit 1; done
        ## a question that cannot be asked is a no, even after an old yes.
        ## This read fails the way the real one does with no terminal: it
        ## returns 1 and leaves REPLY as it was.
        read() { [[ \"\$1\" == -q ]] && return 1; builtin read \"\$@\"; }
        REPLY=y; _bm_confirm 'anything' > /dev/null 2>&1 && exit 1
        REPLY=y; bmrm one > /dev/null 2>&1 && exit 1
        _bm_exists one || exit 1
        REPLY=y; bm one \"\$T/start\" > /dev/null 2>&1 && exit 1
        [[ \"\$(_bm_get one | cut -d'|' -f2)\" == \"\$T/one\" ]] || exit 1
        rmdir \"\$T/two\"
        REPLY=y; bm prune > /dev/null 2>&1 && exit 1
        _bm_exists onetwo || exit 1
        unfunction read
        ## a name with a colon reaches completion with the colon quoted
        bm 'a:b' \"\$T/one\" > /dev/null || exit 1
        _describe() { print -rl -- \"\${(@P)2}\" > \"\$T/words\"; }
        _bm_names_desc
        grep -qxF \"a\\\\:b:\$T/one\" \"\$T/words\" || exit 1
        ## bm back goes to this shell's own place, not to the one another
        ## tab wrote into the shared file
        cd \"\$T/start\"; bm one > /dev/null || exit 1
        print -r -- \"\$T/elsewhere\" > \"\$BOOKMARK_STACK\"
        bm back > /dev/null || exit 1
        [[ \"\$PWD\" == \"\$T/start\" ]] || exit 1
        ## a shell that has not jumped yet falls back to the file
        unset _BM_BACK
        bm back > /dev/null || exit 1
        [[ \"\$PWD\" == \"\$T/elsewhere\" ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm leaves no loop variable in the shell; a question that cannot be asked is a no; a colon in a name is quoted for completion; bm back is per shell"
    else
        fail_test "bm left a variable behind, took an old yes for an answer, cut a name at its colon, or bm back went to another tab's place"
    fi

    ## --- _bm_host folds a macOS "-N" rename back onto a known Mac (2026-12-14) ---
    ## The real _bm_host (no prelude stub). A fake `hostname` first on PATH,
    ## because the code calls `command hostname`, which skips shell functions.
    local stubdir
    stubdir="$(mktemp -d)"
    local ok=1 pair fake want got
    for pair in "Marks-Mac-Studio-2:marks-mac-studio" "marks-mac-studio:marks-mac-studio" \
                "marks-macbook-pro-3:marks-macbook-pro" "some-box-2:some-box-2" \
                "marks-mac-studio-x:marks-mac-studio-x" "build-2:build-2"; do
        fake="${pair%%:*}"; want="${pair#*:}"
        printf '#!/bin/sh\necho %s\n' "$fake" > "$stubdir/hostname"; chmod +x "$stubdir/hostname"
        ## build and build-2 are BOTH known here: build-2 must stay build-2
        got="$(PATH="$stubdir:$PATH" zsh -fc "
            typeset -gA BM_HOST_LABELS BM_HOST_SSH
            BM_HOST_LABELS=(marks-mac-studio studio marks-macbook-pro mbp build b1 build-2 b2)
            BM_HOST_SSH=(marks-mac-studio studio marks-macbook-pro macbook build b1 build-2 b2)
            BOOKMARKS_FILE=\"$stubdir/bm.txt\" source \"$src\" > /dev/null 2>&1
            _bm_host")"
        [[ "$got" == "$want" ]] || { ok=0; echo "    $fake -> $got (want $want)"; }
    done
    rm -rf "$stubdir"
    if (( ok )); then
        pass_test "_bm_host folds a macOS '-N' rename onto a known Mac only; a registered '-N' name stays itself"
    else
        fail_test "_bm_host host folding is wrong"
    fi
}
