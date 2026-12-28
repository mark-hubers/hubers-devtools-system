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
        export BM_START_FILE=\"\$T/bm-start.txt\" BM_NEXT_FILE=\"\$T/next.txt\"
        ## BM_IT2 set to nothing: iTerm2's own it2 command is on PATH on his
        ## Macs, and a test that ran it would ask the REAL iTerm2 about his
        ## real tabs. The tests that want it put a fake one in its place.
        export BM_IT2=''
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
        bm label t set 'a|b' > /dev/null 2>&1 && exit 1
        bm label t '+a|b' > /dev/null 2>&1 && exit 1
        ## whitespace (incl. tab) is stripped from labels, never stored
        bm label t set \$'a\tb' > /dev/null 2>&1 || exit 1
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
        bm t / --label 'work, git' > /dev/null || exit 1
        [[ \"\$(_bm_get t | cut -d'|' -f5)\" == 'work,git' ]] || exit 1
        [[ \"\$(_bm_rows git | wc -l | xargs)\" == 1 ]] || exit 1
        bm label t set ' ops ' > /dev/null || exit 1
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
    ## (The bookmark was called \"here\" until 2026-12-26. \`bm here\` is a
    ## command now, so the name is another one. What is checked is the same.)
    if zsh -c "$prelude
        bm home / --here > /dev/null || exit 1
        [[ \"\$(_bm_get home | cut -d'|' -f6)\" == thishost ]] || exit 1
        bm other / --scope OtherHost > /dev/null || exit 1
        [[ \"\$(_bm_get other all | cut -d'|' -f6)\" == otherhost ]] || exit 1
        [[ \"\$(_bm_rows | wc -l | xargs)\" == 1 ]] || exit 1
        [[ \"\$(_bm_rows --all | wc -l | xargs)\" == 2 ]] || exit 1
        cd /tmp; bm other > /dev/null 2>&1 && exit 1
        bm oth > /dev/null 2>&1 && exit 1
        ## re-saving keeps the scope unless one is given
        echo y | bm home \$T > /dev/null 2>&1
        [[ \"\$(_bm_get home | cut -d'|' -f6)\" == thishost ]] || exit 1
        ## and \`bm here\` with more words is refused, it does not save
        bm here / --here > /dev/null 2>&1 && exit 1
        _bm_exists here && exit 1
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
        ## 2026-12-26: the other Mac's rows are listed with --all only
        bml --all | grep -q 'OTHER MACS' || exit 1
        bml | grep -q 'OTHER MACS' && exit 1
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
        ## To start with, one tab that no test folder sits in: the tab the
        ## command is typed in. An answer with no tab at all counts as no
        ## answer since 2026-12-24 (inside iTerm2 there is always one), so
        ## \"nothing of mine is open\" is this, not an empty file.
        only_my_tab() { print -r -- 'w|1|/dev/ttys000|zsh|/nowhere' > \"\$OSA_OPEN\"; }
        only_my_tab
        ## the line a new tab shows first, so it cannot be read as a restart
        hello() { print -r -- \"echo 'bm: this is a NEW tab, opened for \$1. The tab you were in is still open.'\"; }
    "

    ## --- bm tabs: one tab per LOCAL bookmark with the tag (2026-12-22) ---
    if zsh -c "$prelude$fake_iterm
        mkdir -p \"\$T/one\" \"\$T/it's two\" \"\$T/untagged\"
        bm one \"\$T/one\" --label grp > /dev/null || exit 1
        bm two \"\$T/it's two\" --label grp,x > /dev/null || exit 1
        bm other \"\$T/untagged\" > /dev/null || exit 1
        bm far somehost:/srv --label grp > /dev/null || exit 1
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
        ## More than one tab to open: it asks first (2026-12-24). \`bm tabs wf\`
        ## and \`bm labels wf\` are one letter apart, and only one of them opened
        ## five tabs with no question. Answered no: it says what it would have
        ## opened, and opens nothing.
        _bm_confirm() { print -r -- \"\$1\" >> \"\$T/asked.txt\"; return \${ANSWER:-0}; }
        out=\$(ANSWER=1 bm tabs grp 2>&1) && exit 1
        [[ \"\$out\" == *one* && \"\$out\" == *two* ]] || exit 1
        grep -q '2' \"\$T/asked.txt\" || exit 1
        [[ ! -e \"\$OSA_LOG\" ]] || exit 1
        ## inside iTerm2, answered yes: two tabs, each with its name and a cd to the quoted folder
        bm tabs grp > /dev/null 2>&1 || exit 1
        [[ \"\$(grep -c '^on run argv\$' \"\$OSA_LOG\")\" == 2 ]] || exit 1
        ## one tab to open is not asked about, and it does open: the label x
        ## is on two only. (A reviewer showed the first form of this check
        ## passed when nothing opened.)
        : > \"\$T/asked.txt\"; command cp \"\$OSA_LOG\" \"\$OSA_LOG.keep\"; : > \"\$OSA_LOG\"
        ANSWER=1 bm tabs x > /dev/null 2>&1 || exit 1
        [[ ! -s \"\$T/asked.txt\" ]] || exit 1
        [[ \"\$(grep -c '^on run argv\$' \"\$OSA_LOG\")\" == 1 ]] || exit 1
        grep -qxF 'two' \"\$OSA_LOG\" || exit 1
        command cp \"\$OSA_LOG.keep\" \"\$OSA_LOG\"
        ## two bookmarks on ONE folder with one label: one tab, not two
        mkdir -p \"\$T/shared\"
        bm twin1 \"\$T/shared\" --label pair > /dev/null || exit 1
        bm twin2 \"\$T/shared\" --label pair > /dev/null || exit 1
        : > \"\$OSA_LOG\"
        out=\$(bm tabs pair 2>&1) || exit 1
        [[ \"\$(grep -c '^on run argv\$' \"\$OSA_LOG\")\" == 1 ]] || exit 1
        [[ \"\$out\" == *'same folder'* ]] || exit 1
        command cp \"\$OSA_LOG.keep\" \"\$OSA_LOG\"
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
        bm one \"\$T/one\" --label grp > /dev/null || exit 1
        bm two \"\$T/it's two\" --label grp > /dev/null || exit 1
        ## iTerm2 says a tab already sits in one's folder: only two opens
        print -r -- \"w|1|/dev/ttys001|zsh|\$T/one\" > \"\$OSA_OPEN\"
        out=\$(bm tabs grp --dry) || exit 1
        ## 2026-12-24: the row is two short lines, like bm ls (name, then folder)
        print -r -- \"\$out\" | grep -q '^   one: already open' || exit 1
        print -r -- \"\$out\" | grep -qx '   two' || exit 1
        print -r -- \"\$out\" | grep -q \"^      .*it's two\$\" || exit 1
        [[ ! -e \"\$OSA_LOG\" ]] || exit 1
        bm tabs grp --claude > /dev/null 2>&1 || exit 1
        [[ \"\$(grep -c '^on run argv\$' \"\$OSA_LOG\")\" == 1 ]] || exit 1
        grep -qF \"claude --name 'two'\" \"\$OSA_LOG\" || exit 1
        grep -qF \"claude --name 'one'\" \"\$OSA_LOG\" && exit 1
        ## iTerm2 gives no list: stop and open nothing, never open doubles on a guess
        rm \"\$OSA_OPEN\" \"\$OSA_LOG\"
        bm tabs grp > /dev/null 2>&1 && exit 1
        [[ ! -e \"\$OSA_LOG\" ]] || exit 1
        ## --continue: one has a saved chat and picks it up; two has none and starts new.
        ## Two tabs to open, so it asks first (2026-12-24): answered yes here.
        _bm_confirm() { return 0; }
        only_my_tab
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
        bm label one +grp > /dev/null || exit 1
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
        [[ \"\$out\" == *'bm labels'* ]] || exit 1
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
        ## "Starting", not "Started": the line was typed into the tab, and
        ## whether Claude came up there is not known here
        [[ \"\$out\" == *'Starting Claude'* ]] || exit 1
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
        ## and it says what runs in a tab in the same words as the pick list
        ## and \`bm labels\`: one column, not a job name and a status apart
        print -r -- \"\$out\" | grep -qxE ' +tab +runs +where' || exit 1
        print -r -- \"\$out\" | grep -qxE ' +4 +no AI +one' || exit 1
        print -r -- \"\$out\" | grep -qxE ' +5 +claude idle +two' || exit 1
        print -r -- \"\$out\" | grep -qxE ' +6 +runs vim +four' || exit 1
        print -r -- \"\$out\" | grep -qxE ' +7 +copilot +five' || exit 1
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

    ## --- bm label NAME +a -b: add or drop one, the rest stay (2026-12-24) ---
    ## Each gh bookmark got two labels, so marking one as in play the old way
    ## meant typing all three again. Mark had already said of a line like
    ## that "how in world i know to do all that".
    ## The word was "tag" until the evening of 2026-12-24. bm tab and bm tag
    ## are one letter apart, and the tag side wrote with no question: a
    ## review showed \`bm tag NAME\` with nothing after it wiped every tag.
    ## Mark picked "label". These tests changed with that decision of his.
    if zsh -c "$prelude
        tags() { _bm_get \"\$1\" | cut -d'|' -f5; }
        bm t / --label 'gh,runners' > /dev/null || exit 1
        row=\$(_bm_get t | cut -d'|' -f1-4,6)
        ## add one: it goes last, the others stay as they were
        out=\$(bm label t +now) || exit 1
        [[ \"\$(tags t)\" == 'gh,runners,now' ]] || exit 1
        [[ \"\$out\" == *'gh,runners,now'* ]] || exit 1
        ## add one it already has: nothing doubles, and it says so
        out=\$(bm label t +now) || exit 1
        [[ \"\$(tags t)\" == 'gh,runners,now' ]] || exit 1
        [[ \"\$out\" == *'already'* ]] || exit 1
        ## drop one from the middle
        bm label t -runners > /dev/null || exit 1
        [[ \"\$(tags t)\" == 'gh,now' ]] || exit 1
        ## drop one it does not have: nothing changes, and it says so
        out=\$(bm label t -nosuch) || exit 1
        [[ \"\$(tags t)\" == 'gh,now' ]] || exit 1
        [[ \"\$out\" == *'no label'* ]] || exit 1
        ## several at once, and a comma list after one sign
        bm label t +a,b -now > /dev/null || exit 1
        [[ \"\$(tags t)\" == 'gh,a,b' ]] || exit 1
        ## a name that only starts like another is not dropped with it
        bm label t +ab > /dev/null || exit 1
        bm label t -a > /dev/null || exit 1
        [[ \"\$(tags t)\" == 'gh,b,ab' ]] || exit 1
        ## drop the last one left: no tags, and no stray comma
        bm u / --label 'solo' > /dev/null || exit 1
        bm label u -solo > /dev/null || exit 1
        [[ -z \"\$(tags u)\" ]] || exit 1
        ## add to one that has none
        bm label u +first > /dev/null || exit 1
        [[ \"\$(tags u)\" == 'first' ]] || exit 1
        ## refused, and nothing written: a bare sign, a word with no sign
        ## (alone, or mixed with signed ones), a bad character, a label that
        ## is a command word of bm tabs, a name that is no bookmark
        before=\$(cksum < \"\$BOOKMARKS_FILE\")
        bm label t + > /dev/null 2>&1 && exit 1
        bm label t - > /dev/null 2>&1 && exit 1
        bm label t +x plain > /dev/null 2>&1 && exit 1
        bm label t plain +x > /dev/null 2>&1 && exit 1
        bm label t '+a|b' > /dev/null 2>&1 && exit 1
        bm label t '+a*b' > /dev/null 2>&1 && exit 1
        bm label t +save > /dev/null 2>&1 && exit 1
        bm label t set > /dev/null 2>&1 && exit 1
        bm label nosuchbookmark +x > /dev/null 2>&1 && exit 1
        ## A forgotten +. Until 2026-12-24 this replaced the whole list.
        ## Now it writes nothing and shows the line he meant.
        out=\$(bm label t now 2>&1) && exit 1
        [[ \"\$out\" == *'bm label t +now'* ]] || exit 1
        [[ \"\$(cksum < \"\$BOOKMARKS_FILE\")\" == \"\$before\" ]] || exit 1
        ## Nothing after the name. Until 2026-12-24 this wiped every label,
        ## one letter away from bm tab NAME. Now it shows them.
        out=\$(bm label t) || exit 1
        [[ \"\$out\" == *'gh,b,ab'* ]] || exit 1
        [[ \"\$(cksum < \"\$BOOKMARKS_FILE\")\" == \"\$before\" ]] || exit 1
        ## a label where a bookmark's name belongs: it says which is which
        out=\$(bm label gh +x 2>&1) && exit 1
        [[ \"\$out\" == *'bm labels gh'* ]] || exit 1
        [[ \"\$(cksum < \"\$BOOKMARKS_FILE\")\" == \"\$before\" ]] || exit 1
        ## no other field of the row moved
        [[ \"\$(_bm_get t | cut -d'|' -f1-4,6)\" == \"\$row\" ]] || exit 1
        ## set: the whole list is replaced, and it says what was there
        out=\$(bm label t set 'x,y') || exit 1
        [[ \"\$(tags t)\" == 'x,y' ]] || exit 1
        [[ \"\$out\" == *'gh,b,ab'* ]] || exit 1
        ## the same label twice is stored once, by set and by +
        bm label t set 'gh,gh,wf' > /dev/null || exit 1
        [[ \"\$(tags t)\" == 'gh,wf' ]] || exit 1
        bm label t +new,new > /dev/null || exit 1
        [[ \"\$(tags t)\" == 'gh,wf,new' ]] || exit 1
        ## clear: every label of this one bookmark, and it says what was there
        out=\$(bm label t clear) || exit 1
        [[ -z \"\$(tags t)\" ]] || exit 1
        [[ \"\$out\" == *'gh,wf,new'* ]] || exit 1
        ## A label with a star in it, put in the file by hand (bm edit). It
        ## cannot be added, and it can be dropped. A review showed the drop
        ## said nothing and left it there.
        print -r -- \"odd|/|0|0|keep,a*b|thishost\" >> \"\$BOOKMARKS_FILE\"
        bm label odd '-a*b' > /dev/null || exit 1
        [[ \"\$(tags odd)\" == 'keep' ]] || exit 1
        ## The old words say the new word and change nothing
        bm label t set 'p,q' > /dev/null || exit 1
        before=\$(cksum < \"\$BOOKMARKS_FILE\")
        out=\$(bm tag t +z 2>&1) && exit 1
        [[ \"\$out\" == *'bm label'* ]] || exit 1
        out=\$(bm tag t 2>&1) && exit 1
        out=\$(bm untag t 2>&1) && exit 1
        [[ \"\$out\" == *'bm label t clear'* ]] || exit 1
        out=\$(bm tags 2>&1) && exit 1
        [[ \"\$out\" == *'bm labels'* ]] || exit 1
        out=\$(bm v / --tag z 2>&1) && exit 1
        [[ \"\$out\" == *'--label'* ]] || exit 1
        [[ \"\$(cksum < \"\$BOOKMARKS_FILE\")\" == \"\$before\" ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm label NAME +a -b adds or drops one label; set and clear are their own words; a bare name or a forgotten + writes nothing; the old tag words only point"
    else
        fail_test "bm label changed the wrong labels, wrote on a refused line, or an old tag word still wrote"
    fi

    ## --- two shells and one bookmark: neither loses the other's change ---
    ## A review forced this on 2026-12-24: shell A read the row, shell B
    ## added a label, A wrote its old copy back, and B's label was gone. The
    ## lock covered the write and not the read before it. Here B's change
    ## lands right after A's first read of the row.
    if zsh -c "$prelude
        tags() { _bm_get_orig \"\$1\" all | cut -d'|' -f5; }
        mkdir -p \"\$T/d\"
        bm t \"\$T/d\" --label base > /dev/null || exit 1
        functions[_bm_get_orig]=\$functions[_bm_get]
        other_shell() {
            [[ -e \"\$T/b.done\" ]] && return 0
            : > \"\$T/b.done\"
            zsh -c \"source '$src' > /dev/null; _bm_host() { echo thishost; }; bm label t \$1\" > \"\$T/b.out\" 2>&1
        }
        _bm_get() { local found; found=\"\$(_bm_get_orig \"\$@\")\"; other_shell \"\$BCHANGE\"; print -r -- \"\$found\"; }
        ## A adds a label while B adds another
        BCHANGE=+b bm label t +a > /dev/null 2>&1 || exit 1
        [[ -e \"\$T/b.done\" ]] || exit 1
        [[ \",\$(tags t),\" == *,a,* && \",\$(tags t),\" == *,b,* && \",\$(tags t),\" == *,base,* ]] || exit 1
        ## A jumps (the use count goes up) while B adds a label
        rm -f \"\$T/b.done\"
        BCHANGE=+c bm t > /dev/null 2>&1 || exit 1
        [[ -e \"\$T/b.done\" ]] || exit 1
        [[ \",\$(tags t),\" == *,c,* && \",\$(tags t),\" == *,a,* ]] || exit 1
        [[ \"\$(_bm_get_orig t all | cut -d'|' -f3)\" == 1 ]] || exit 1
        ## A jumps while B removes the bookmark: the jump does not bring it back
        rm -f \"\$T/b.done\"
        other_shell() {
            [[ -e \"\$T/b.done\" ]] && return 0
            : > \"\$T/b.done\"
            zsh -c \"source '$src' > /dev/null; _bm_host() { echo thishost; }; _bm_delete_line t\" > \"\$T/b.out\" 2>&1
        }
        bm t > /dev/null 2>&1
        [[ -z \"\$(_bm_get_orig t all)\" ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "two shells changing one bookmark both keep their change; a jump does not bring back a bookmark removed meanwhile"
    else
        fail_test "one shell's change to a bookmark was lost to another shell's write"
    fi

    ## --- bm labels: what each tag points to, and the tab each one has (2026-12-24) ---
    ## \`bm labels\` gave counts only. Mark: "how i see right now each of the tags
    ## to tabs?" and "this need to be a lot more option to list what tags and
    ## what they point to and how to reset them all". Three forms, no more:
    ## bm labels, bm labels TAG, bm labels clear TAG.
    if zsh -c "$prelude$fake_iterm
        export CLAUDE_JSON=\"\$T/claude.json\"
        print -r -- '[{\"pid\":222,\"status\":\"idle\",\"sessionId\":\"cccc-2\"}]' > \"\$CLAUDE_JSON\"
        print -r -- '#!/bin/sh' > \"\$T/bin/claude\"
        print -r -- 'cat \"\$CLAUDE_JSON\"' >> \"\$T/bin/claude\"
        print -r -- '#!/bin/sh' > \"\$T/bin/ps\"
        print -r -- 'case \"\$*\" in *\"-p 222\") echo ttys002 ;; esac' >> \"\$T/bin/ps\"
        chmod +x \"\$T/bin/claude\" \"\$T/bin/ps\"; rehash
        _bm_confirm() { print -r -- \"\$1\" >> \"\$T/asked.txt\"; return \${ANSWER:-1}; }
        tags() { _bm_get \"\$1\" all | cut -d'|' -f5; }
        mkdir -p \"\$T/one\" \"\$T/two\" \"\$T/three\"
        bm one \"\$T/one\" --label 'grp,x' > /dev/null || exit 1
        bm two \"\$T/two\" --label grp > /dev/null || exit 1
        bm three \"\$T/three\" > /dev/null || exit 1
        bm far somehost:/srv --label grp > /dev/null || exit 1
        print -r -- \"w|4|/dev/ttys001|zsh|\$T/one\" > \"\$OSA_OPEN\"
        print -r -- \"w|5|/dev/ttys002|claude|\$T/two\" >> \"\$OSA_OPEN\"
        ## With no label after it: each label, how many, and the names on a
        ## line under it. No tab, no note, and iTerm2 is not asked. (Mark,
        ## 2026-12-26: the full list was 105 lines on his Mac, and he chose
        ## the short one. The full one is bm labels --all, checked below.)
        : > \"\$OSA_LOG\"
        out=\$(bm labels) || exit 1
        print -r -- \"\$out\" | grep -qxE 'grp +\(3\)' || exit 1
        print -r -- \"\$out\" | grep -qxE ' +far +one +two' || exit 1
        print -r -- \"\$out\" | grep -qxE '\(no label\) +\(1\)' || exit 1
        print -r -- \"\$out\" | grep -qxE ' +three' || exit 1
        [[ \"\$out\" != *'tab 4'* && \"\$out\" != *'claude idle'* && \"\$out\" == *'bm labels --all'* ]] || exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## an option it does not know is refused as an option, not looked
        ## up as a label. (A planted fault showed the bare rc check passed
        ## either way: a label nobody has is rc 1 too.)
        out=\$(bm labels --bogus 2>&1) && exit 1
        [[ \"\$out\" == *'Unknown option'* && \"\$out\" == *'--all'* ]] || exit 1
        ## every tag with its count, its bookmarks, and each one's tab
        bm labels --all > \"\$T/tags.out\" || exit 1
        grep -qxE 'grp +\(3\)' \"\$T/tags.out\" || exit 1
        grep -qxE 'x +\(1\)' \"\$T/tags.out\" || exit 1
        grep -qxE '\(no label\) +\(1\)' \"\$T/tags.out\" || exit 1
        grep -qxE ' +one +tab 4 +no AI' \"\$T/tags.out\" || exit 1
        grep -qxE ' +two +tab 5 +claude idle' \"\$T/tags.out\" || exit 1
        grep -qxE ' +three +-' \"\$T/tags.out\" || exit 1
        ## a bookmark that is not a folder here is listed, with where it is
        grep -qxE ' +far +on somehost' \"\$T/tags.out\" || exit 1
        ## tags by name, the untagged last; one is under grp and under x
        [[ \"\$(grep -n -E '^(grp|x|\(no label\)) +' \"\$T/tags.out\" | cut -d: -f2 | cut -d' ' -f1 | tr '\n' ' ')\" == 'grp x (no ' ]] || exit 1
        [[ \"\$(grep -c -E '^ +one ' \"\$T/tags.out\")\" == 2 ]] || exit 1
        ## one tag: only its rows
        out=\$(bm labels x) || exit 1
        [[ \"\$out\" == *one* && \"\$out\" != *two* && \"\$out\" != *three* ]] || exit 1
        ## a label nobody has
        bm labels nosuch > /dev/null 2>&1 && exit 1
        ## a bookmark's name where a label belongs: it says which is which
        out=\$(bm labels three 2>&1) && exit 1
        [[ \"\$out\" == *'bm label three'* ]] || exit 1
        ## Two tabs in one folder: the FIRST is the one shown, here and in
        ## the pick list, because it is the one bm tab goes to. (A review
        ## showed the pick list gave the last.)
        print -r -- \"w|9|/dev/ttys009|vim|\$T/one\" >> \"\$OSA_OPEN\"
        bm labels x | grep -qxE ' +one +tab 4 +no AI' || exit 1
        fzf() { command cat > \"\$T/pick.txt\"; return 130; }
        _bm_tab_pick \"\$(_bm_iterm_tabs)\" '' > /dev/null 2>&1
        grep -qxE \$'one\tone +tab 4 +no AI' \"\$T/pick.txt\" || exit 1
        ## A tab in a folder whose name goes on after a bar is not a tab
        ## of the bookmark on the part before the bar. (A planted fault on
        ## 2026-12-27: with the folder cut at the bar, nothing noticed.)
        mkdir -p \"\$T/three|x\"
        print -r -- \"w|7|/dev/ttys007|zsh|\$T/three|x\" >> \"\$OSA_OPEN\"
        _bm_tab_pick \"\$(_bm_iterm_tabs)\" '' > /dev/null 2>&1
        grep -qxE \$'three\tthree +-' \"\$T/pick.txt\" || exit 1
        bm labels --all | grep -qxE ' +three +-' || exit 1
        ## iTerm2 does not answer: the list still comes, and it says why no
        ## tab is shown. It used to come with no tab column and no word.
        command mv \"\$OSA_OPEN\" \"\$OSA_OPEN.away\"
        out=\$(bm labels --all 2>&1) || exit 1
        [[ \"\$out\" == *'did not say'* && \"\$out\" == *two* && \"\$out\" != *'tab 5'* ]] || exit 1
        ## iTerm2 answers with nothing at all: that is no answer either
        : > \"\$OSA_OPEN\"
        out=\$(bm labels --all 2>&1) || exit 1
        [[ \"\$out\" == *'did not say'* ]] || exit 1
        : > \"\$OSA_LOG\"
        bm tab three > /dev/null 2>&1 && exit 1
        grep -q 'create tab' \"\$OSA_LOG\" && exit 1
        command mv \"\$OSA_OPEN.away\" \"\$OSA_OPEN\"
        ## not in iTerm2: the same list with no tab column, and iTerm2 is not asked
        : > \"\$OSA_LOG\"
        out=\$(TERM_PROGRAM=Apple_Terminal bm labels --all) || exit 1
        [[ \"\$out\" == *two* && \"\$out\" != *'tab 5'* ]] || exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## clear, answered no: the question says how many, and nothing is written
        before=\$(cksum < \"\$BOOKMARKS_FILE\")
        ANSWER=1 bm labels clear grp > /dev/null 2>&1 && exit 1
        grep -q '3' \"\$T/asked.txt\" || exit 1
        [[ \"\$(cksum < \"\$BOOKMARKS_FILE\")\" == \"\$before\" ]] || exit 1
        ## clear with no tag, or a tag nobody has: refused, and no question
        : > \"\$T/asked.txt\"
        bm labels clear > /dev/null 2>&1 && exit 1
        ANSWER=0 bm labels clear nosuch > /dev/null 2>&1 && exit 1
        ## --all is an option word, not a label. A review showed it listed
        ## every bookmark and said the label was off all of them.
        ANSWER=0 bm labels clear --all > /dev/null 2>&1 && exit 1
        [[ ! -s \"\$T/asked.txt\" ]] || exit 1
        [[ \"\$(cksum < \"\$BOOKMARKS_FILE\")\" == \"\$before\" ]] || exit 1
        ## clear, answered yes: that label is gone from all three, the other
        ## label stays. All three rows change in ONE write of the file, so a
        ## stop half way cannot leave the label on some and off others.
        functions[_bm_rewrite_orig]=\$functions[_bm_rewrite]
        _bm_rewrite() { print w >> \"\$T/writes.txt\"; _bm_rewrite_orig \"\$@\"; }
        ANSWER=0 bm labels clear grp > /dev/null || exit 1
        [[ \"\$(tags one)\" == 'x' && -z \"\$(tags two)\" && -z \"\$(tags far)\" ]] || exit 1
        [[ \"\$(grep -c '' \"\$BOOKMARKS_FILE\")\" == 4 ]] || exit 1
        [[ \"\$(grep -c '' \"\$T/writes.txt\")\" == 1 ]] || exit 1
        ## a label with a star in it, put in the file by hand: clear takes it off
        print -r -- \"odd|/|0|0|keep,a*b|thishost\" >> \"\$BOOKMARKS_FILE\"
        ANSWER=0 bm labels clear 'a*b' > /dev/null || exit 1
        [[ \"\$(tags odd)\" == 'keep' ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm labels lists each tag with its bookmarks and their tabs; bm labels clear TAG takes one tag off all of them after a yes"
    else
        fail_test "bm labels: the listing is wrong, or clear wrote without a yes or took the wrong tag"
    fi

    ## --- bm waiting: only the Claude sessions that wait on him (2026-12-24) ---
    ## With 17 tabs, "which Claude is waiting for me" meant reading every row
    ## of bm tabs ls. This lists those and nothing else.
    if zsh -c "$prelude$fake_iterm
        export CLAUDE_JSON=\"\$T/claude.json\"
        print -r -- '#!/bin/sh' > \"\$T/bin/claude\"
        print -r -- 'cat \"\$CLAUDE_JSON\"' >> \"\$T/bin/claude\"
        print -r -- '#!/bin/sh' > \"\$T/bin/ps\"
        print -r -- 'case \"\$*\" in *\"-p 111\") echo ttys001 ;; *\"-p 222\") echo ttys002 ;; *\"-p 333\") echo ttys003 ;; esac' >> \"\$T/bin/ps\"
        chmod +x \"\$T/bin/claude\" \"\$T/bin/ps\"; rehash
        mkdir -p \"\$T/one\" \"\$T/two\" \"\$T/three\"
        bm one \"\$T/one\" > /dev/null || exit 1
        bm two \"\$T/two\" > /dev/null || exit 1
        bm three \"\$T/three\" > /dev/null || exit 1
        print -r -- \"w|1|/dev/ttys001|claude|\$T/one\" > \"\$OSA_OPEN\"
        print -r -- \"w|2|/dev/ttys002|claude|\$T/two\" >> \"\$OSA_OPEN\"
        print -r -- \"w|3|/dev/ttys003|claude|/somewhere/else\" >> \"\$OSA_OPEN\"
        print -r -- \"w|4|/dev/ttys004|zsh|\$T/three\" >> \"\$OSA_OPEN\"
        ## one busy, one idle, one waiting: the busy one and the shell tab stay out
        print -r -- '[{\"pid\":111,\"status\":\"busy\",\"sessionId\":\"a-1\"},{\"pid\":222,\"status\":\"idle\",\"sessionId\":\"b-2\"},{\"pid\":333,\"status\":\"waiting\",\"sessionId\":\"c-3\"}]' > \"\$CLAUDE_JSON\"
        out=\$(bm waiting) || exit 1
        print -r -- \"\$out\" | grep -qxE ' +tab 2 +idle +two' || exit 1
        print -r -- \"\$out\" | grep -qxE ' +tab 3 +waiting +/somewhere/else' || exit 1
        print -r -- \"\$out\" | grep -qE ' one\$| three\$' && exit 1
        [[ \"\$out\" == *'2 of 3'* ]] || exit 1
        ## all busy: it says nothing waits, and that is a success
        print -r -- '[{\"pid\":111,\"status\":\"busy\",\"sessionId\":\"a-1\"}]' > \"\$CLAUDE_JSON\"
        out=\$(bm waiting) || exit 1
        [[ \"\$out\" == *'Nothing waits'* ]] || exit 1
        print -r -- \"\$out\" | grep -q 'tab 1' && exit 1
        ## no AI session in any tab. (The words were \"No Claude session\"
        ## until 2026-12-26: Copilot has a state now and is counted too.)
        ## The tabs are at their shell prompt here. Until 2026-12-26 this
        ## case left three tabs running \"claude\" and only emptied Claude's
        ## own list; a tab where an AI tool runs is not \"no session\" (see
        ## the bm next test), so the setup now says what the check means.
        print -r -- \"w|1|/dev/ttys001|zsh|\$T/one\" > \"\$OSA_OPEN\"
        print -r -- \"w|2|/dev/ttys004|zsh|\$T/three\" >> \"\$OSA_OPEN\"
        print -r -- '[]' > \"\$CLAUDE_JSON\"
        out=\$(bm waiting) || exit 1
        [[ \"\$out\" == *'No AI session'* ]] || exit 1
        ## a tab runs claude and Claude's own list does not know it (a tab
        ## attached to a background session): it is counted, not denied
        print -r -- \"w|3|/dev/ttys003|claude|/somewhere/else\" >> \"\$OSA_OPEN\"
        out=\$(bm waiting) || exit 1
        [[ \"\$out\" != *'No AI session'* && \"\$out\" == *'AI sessions in tabs: 1'* ]] || exit 1
        ## Two windows, a folder with a bar in its name, and a Claude
        ## session in a tab whose job is not called claude (Claude Code
        ## shows its version number as the job at times). Planted faults
        ## on 2026-12-27 showed none of the three was checked: the window
        ## number, the whole folder, and no empty tool name after it.
        mkdir -p \"\$T/a|b\"
        print -r -- \"w|1|/dev/ttys001|zsh|\$T/one\" > \"\$OSA_OPEN\"
        print -r -- \"v|1|/dev/ttys002|2.1.357|\$T/a|b\" >> \"\$OSA_OPEN\"
        print -r -- \"v|2|/dev/ttys003|claude|\$T/two\" >> \"\$OSA_OPEN\"
        print -r -- '[{\"pid\":222,\"status\":\"idle\",\"sessionId\":\"b-2\"},{\"pid\":333,\"status\":\"waiting\",\"sessionId\":\"c-3\"}]' > \"\$CLAUDE_JSON\"
        out=\$(bm waiting) || exit 1
        print -r -- \"\$out\" | grep -qxF \"   tab 1   idle     \$T/a|b  (window 2)\" || exit 1
        print -r -- \"\$out\" | grep -qxE ' +tab 2 +waiting +two +\(window 2\)' || exit 1
        out=\$(bm tabs ls) || exit 1
        print -r -- \"\$out\" | grep -qxF '  window 2' || exit 1
        print -r -- \"\$out\" | grep -qxF \"    1  claude idle      \$T/a|b\" || exit 1
        [[ \"\$(print -r -- \"\$out\" | grep -c '^  window ')\" == 1 ]] || exit 1
        ## outside iTerm2, and when iTerm2 does not answer: refused
        TERM_PROGRAM=Apple_Terminal bm waiting > /dev/null 2>&1 && exit 1
        rm \"\$OSA_OPEN\"
        bm waiting > /dev/null 2>&1 && exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm waiting lists the Claude sessions that are not busy, with their tab, and nothing else"
    else
        fail_test "bm waiting listed a busy session or a shell tab, missed a waiting one, or ran outside iTerm2"
    fi

    ## --- smaller things the 2026-12-24 review found, each reproduced first ---
    if zsh -c "$prelude$fake_iterm
        export BOOKMARK_TABS=\"\$T/tabs.txt\"
        _bm_confirm() { return 0; }
        ## no real claude is asked: this one says no session runs
        print -r -- '#!/bin/sh' > \"\$T/bin/claude\"
        print -r -- 'echo \"[]\"' >> \"\$T/bin/claude\"
        chmod +x \"\$T/bin/claude\"; rehash
        ## ~ stands for the home folder and what is under it, not for a folder
        ## NEXT to it whose name starts the same (it printed ~-other/proj)
        mkdir -p \"\$T/home/x\" \"\$T/home-other/proj\"
        bm hx \"\$T/home/x\" > /dev/null || exit 1
        bm ho \"\$T/home-other/proj\" > /dev/null || exit 1
        bm hh \"\$T/home\" > /dev/null || exit 1
        HOME=\"\$T/home\" bml > \"\$T/ls.out\"
        [[ \"\$(grep -A1 -E '^  ✓ hx\$' \"\$T/ls.out\" | tail -1)\" == '      ~/x' ]] || exit 1
        [[ \"\$(grep -A1 -E '^  ✓ ho\$' \"\$T/ls.out\" | tail -1)\" == \"      \$T/home-other/proj\" ]] || exit 1
        [[ \"\$(grep -A1 -E '^  ✓ hh\$' \"\$T/ls.out\" | tail -1)\" == '      ~' ]] || exit 1
        ## a jump to a folder that is gone is not counted as a use
        mkdir -p \"\$T/gone1\" \"\$T/gone2\"
        bm g1 \"\$T/gone1\" > /dev/null || exit 1
        bm g2 \"\$T/gone2\" > /dev/null || exit 1
        rmdir \"\$T/gone1\" \"\$T/gone2\"
        bm g1 > /dev/null 2>&1 && exit 1
        [[ \"\$(_bm_get g1 | cut -d'|' -f3)\" == 0 ]] || exit 1
        ## a jump that works is counted, once
        bm hx > /dev/null || exit 1
        [[ \"\$(_bm_get hx | cut -d'|' -f3)\" == 1 ]] || exit 1
        ## prune takes both missing ones in ONE write and leaves the rest
        functions[_bm_rewrite_orig]=\$functions[_bm_rewrite]
        _bm_rewrite() { print w >> \"\$T/writes.txt\"; _bm_rewrite_orig \"\$@\"; }
        bm prune > /dev/null || exit 1
        [[ -z \"\$(_bm_get g1 all)\" && -z \"\$(_bm_get g2 all)\" && -n \"\$(_bm_get hx)\" && -n \"\$(_bm_get ho)\" ]] || exit 1
        [[ \"\$(grep -c '' \"\$T/writes.txt\")\" == 1 ]] || exit 1
        ## a word that is no option is refused, not skipped over
        print -r -- \"aaaa-1|\$T/home/x\" > \"\$BOOKMARK_TABS\"
        out=\$(bm tabs restore --dr 2>&1) && exit 1
        [[ \"\$out\" == *'--dr'* ]] || exit 1
        bm tabs save --dry > /dev/null 2>&1 && exit 1
        : > \"\$OSA_LOG\"
        out=\$(bm tab hx ho 2>&1) && exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## bm tabs save keeps the save before it, so a save made on a bad
        ## answer from iTerm2 can be taken back
        print -r -- \"w|1|/dev/ttys001|zsh|\$T/home/x\" > \"\$OSA_OPEN\"
        print -r -- \"w|2|/dev/ttys002|zsh|\$T/home-other/proj\" >> \"\$OSA_OPEN\"
        print -r -- \"aaaa-1|\$T/home/x\" > \"\$BOOKMARK_TABS\"
        print -r -- \"bbbb-2|\$T/home-other/proj\" >> \"\$BOOKMARK_TABS\"
        before=\$(< \"\$BOOKMARK_TABS\")
        print -r -- \"w|1|/dev/ttys001|zsh|\$T/home/x\" > \"\$OSA_OPEN\"
        out=\$(bm tabs save) || exit 1
        [[ \"\$(< \"\$BOOKMARK_TABS\")\" == \"aaaa-1|\$T/home/x\" ]] || exit 1
        [[ \"\$(< \"\$BOOKMARK_TABS.prev\")\" == \"\$before\" ]] || exit 1
        [[ \"\$out\" == *'1 '*'dropped'* ]] || exit 1
        ## the bm menu: one narrow column, and no pane at the side
        fzf() { print -r -- \"\$*\" > \"\$T/fzf.args\"; command cat > \"\$T/menu.txt\"; return 130; }
        bm > /dev/null 2>&1
        [[ -s \"\$T/menu.txt\" ]] || exit 1
        grep -q 'right' \"\$T/fzf.args\" && exit 1
        ## what is shown is the second field of each row; no row over 40 characters
        command cut -f2 \"\$T/menu.txt\" > \"\$T/menu.shown\"
        grep -q 'hx' \"\$T/menu.shown\" || exit 1
        LC_ALL=en_US.UTF-8 zsh -fc 'while IFS= read -r l; do (( \${#l} > 40 )) && exit 1; done; exit 0' < \"\$T/menu.shown\" || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "review fixes: ~ only for the home folder, a failed jump is not counted, prune in one write, unknown options refused, tabs save keeps the save before, the bm menu has no side pane"
    else
        fail_test "one of the 2026-12-24 review fixes does not hold (home prefix, use count, prune, an unknown option, the kept save, or the bm menu)"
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
        ## Two jumps one right after the other: the tab ends with the name of
        ## the LAST one. Each name is set by its own script behind the jump,
        ## and the first could finish after the second. The first is stopped.
        : > \"\$OSA_LOG\"; cd /
        bm one > /dev/null || exit 1
        bm three > /dev/null || exit 1
        named three || exit 1
        sleep 1.5
        grep -A1 -xF /dev/ttys009 \"\$OSA_LOG\" | grep -qxF one && exit 1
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
        ## 2026-12-26, Mark's call: the list is THIS Mac's by default. A folder
        ## on another Mac is counted in one line and listed with --all.
        [[ \"\$(bml | shape)\" == 'THIS MAC|✓ top|✗ gone|✓ low|✓ bare|REMOTE HOSTS|⇄ box' ]] || exit 1
        bml | grep -q 'far' && exit 1
        bml | grep -qE '1 more for mbp.*bm ls --all' || exit 1
        [[ \"\$(bml --all | shape)\" == 'THIS MAC|✓ top|✗ gone|✓ low|✓ bare|OTHER MACS|⇄ far|REMOTE HOSTS|⇄ box' ]] || exit 1
        bml --all | grep -q 'more for mbp' && exit 1
        ## with a tag: a group that has no row left gets no heading, and no
        ## count line when no hidden row has the tag
        [[ \"\$(bml t1 | shape)\" == 'THIS MAC|✓ top|✗ gone|REMOTE HOSTS|⇄ box' ]] || exit 1
        bml t1 | grep -q 'more for' && exit 1
        bml | grep -q 'hidden' && exit 1
        bml --all | grep -q 'hidden' && exit 1
        bml | grep -E '^  ✓ top ' | grep -qF '[t1]  (all Macs)  (used 9)' || exit 1
        bml --all | grep -E '^  ⇄ far ' | grep -qF '@mbp  (used 3)' || exit 1
        bml | grep -E '^  ✓ bare ' | grep -Eq 'all Macs|used' && exit 1
        ## Narrow (2026-12-24): the list was 111 characters wide on his Mac, with
        ## /Users/markhubers/... on the name's line. Now the folder is on the
        ## line under the name, with ~ for the home folder, and no line of the
        ## bookmark part is wider than 72. (The zoxide part lists his real
        ## folders, so it is left out of the width check.)
        ## Characters are counted by zsh in a UTF-8 locale. awk counts bytes
        ## here: it called the 56-character divider line 168 wide, and that
        ## wrong number was reported to Mark once.
        HOME=\"\$T\" bml > \"\$T/ls.out\"
        grep -E '^  ✓ top ' \"\$T/ls.out\" | grep -qF 'ok' && exit 1
        [[ \"\$(grep -A1 -E '^  ✓ top ' \"\$T/ls.out\" | tail -1)\" == '      ~/ok' ]] || exit 1
        [[ \"\$(grep -A1 -E '^  ⇄ box ' \"\$T/ls.out\" | tail -1)\" == '      host1:/var' ]] || exit 1
        LC_ALL=en_US.UTF-8 zsh -fc 'while IFS= read -r l; do [[ \"\$l\" == *\"Recent Directories\"* ]] && break; (( \${#l} > 72 )) && exit 1; done; exit 0' < \"\$T/ls.out\" || exit 1
        ## and the counting itself is checked: a 100-character line is caught
        print -r -- \"\${(l:100::x:)}\" > \"\$T/wide.out\"
        LC_ALL=en_US.UTF-8 zsh -fc 'while IFS= read -r l; do (( \${#l} > 72 )) && exit 1; done; exit 0' < \"\$T/wide.out\" && exit 1
        ## the menu gets the same rows in the same order
        fzf() { command cat > \"\$T/menu\"; return 1; }
        bm > /dev/null 2>&1
        ## 2026-12-24, Mark's call (no side pane): a row is the name, then what
        ## is shown (mark, name, labels, and where when it is not here), then
        ## the folder, which fzf shows under the list for the row in focus.
        want=\$(printf '%s\t%s\t%s\n' top '✓ top  [t1]' \"\$T/ok\"  gone '✗ gone  [t1]' \"\$T/nope\"  low '✓ low' \"\$T/ok\"  bare '✓ bare' \"\$T/ok\"  far '⇄ far  @mbp' /Users/x  box '⇄ box  [t1]  @host1' host1:/var)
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
        bml > /dev/null; bmcheck > /dev/null; bm prune > /dev/null 2>&1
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

    ## A fake it2 (iTerm2's own command line tool), used after \$fake_iterm.
    ##   tab list / session list -> prints the JSON in \$IT2_TABS / \$IT2_SESSIONS
    ##   session read            -> adds its arguments to \$IT2_LOG, prints \$IT2_SCREEN
    ## it2_tab adds one tab: <tty> <job> <state> <Claude's note> <folder>
    local fake_it2="
        export IT2_TABS=\"\$T/it2-tabs.json\" IT2_SESSIONS=\"\$T/it2-sessions.json\" IT2_LOG=\"\$T/it2.log\" IT2_SCREEN=\"\$T/it2-screen.txt\"
        print -r -- '#!/bin/sh' > \"\$T/bin/it2\"
        print -r -- 'case \"\$1 \$2\" in \"tab list\") cat \"\$IT2_TABS\" ;; \"session list\") cat \"\$IT2_SESSIONS\" ;; \"session read\") printf \"%s\\n\" \"\$*\" >> \"\$IT2_LOG\"; cat \"\$IT2_SCREEN\" ;; *) exit 1 ;; esac' >> \"\$T/bin/it2\"
        chmod +x \"\$T/bin/it2\"; export BM_IT2=\"\$T/bin/it2\"
        it2_reset() { IT2_N=0; print -r -- '[]' > \"\$IT2_TABS\"; print -r -- '[]' > \"\$IT2_SESSIONS\"; }
        it2_tab() {
            local tabs sess
            tabs=\$(jq -c --arg id \"t\$IT2_N\" --argjson i \$IT2_N '. + [{id: \$id, index: \$i, window_id: \"w1\"}]' \"\$IT2_TABS\")
            sess=\$(jq -c --arg id \"S\$IT2_N\" --arg tab \"t\$IT2_N\" --arg tty \"\$1\" --arg f \"\$2\"\$'\\t'\"\$3\"\$'\\t'\"\$4\"\$'\\t'\"\$5\" '. + [{id: \$id, tab_id: \$tab, window_id: \"w1\", tty: \$tty, formatted: \$f}]' \"\$IT2_SESSIONS\")
            print -r -- \"\$tabs\" > \"\$IT2_TABS\"; print -r -- \"\$sess\" > \"\$IT2_SESSIONS\"; IT2_N=\$(( IT2_N + 1 ))
        }
        it2_reset
    "

    if ! command -v jq > /dev/null 2>&1; then
        skip_test "jq not installed: the four it2 tests need it"
    else

    ## --- it2: the tabs, each AI tool's state and Claude's own note (2026-12-26) ---
    ## Measured on his Mac: it2 answers for 15 tabs in about 100 ms, the
    ## AppleScript walk in 700. It also gives a state for Copilot, and the
    ## one sentence Claude reports on where its session stands.
    if zsh -c "$prelude$fake_iterm$fake_it2
        mkdir -p \"\$T/one\" \"\$T/two\" \"\$T/three\" \"\$T/four\"
        bm one \"\$T/one\" > /dev/null || exit 1
        bm two \"\$T/two\" > /dev/null || exit 1
        bm three \"\$T/three\" > /dev/null || exit 1
        bm four \"\$T/four\" > /dev/null || exit 1
        it2_tab /dev/ttys001 claude working '' \"\$T/one\"
        it2_tab /dev/ttys002 claude done 'tests pass; not yet committed' \"\$T/two\"
        it2_tab /dev/ttys003 copilot idle '' \"\$T/three\"
        it2_tab /dev/ttys004 zsh '' '' \"\$T/four\"
        it2_tab /dev/ttys005 claude waiting 'needs a yes | or a no' /somewhere/else
        ## the tab rows come from it2, in the five fields every caller reads.
        ## (The AppleScript stand-in would answer with one tab in /nowhere.)
        [[ \"\$(_bm_iterm_tabs | sed -n 2p)\" == \"w1|2|/dev/ttys002|claude|\$T/two\" ]] || exit 1
        [[ \"\$(_bm_iterm_tabs | grep -c '')\" == 5 ]] || exit 1
        ## bm tabs ls: every AI tool with its state, a shell tab as before
        out=\$(bm tabs ls) || exit 1
        print -r -- \"\$out\" | grep -Eq '^ +1 +claude working +one\$' || exit 1
        print -r -- \"\$out\" | grep -Eq '^ +2 +claude done +two\$' || exit 1
        print -r -- \"\$out\" | grep -Eq '^ +3 +copilot idle +three\$' || exit 1
        print -r -- \"\$out\" | grep -Eq '^ +4 +no AI +four\$' || exit 1
        ## Claude's note is the line under its tab
        [[ \"\$(print -r -- \"\$out\" | grep -A1 -E '^ +2 +claude done' | tail -1)\" == *'tests pass; not yet committed' ]] || exit 1
        ## a bar in a note cannot move a field: it is taken out, and the
        ## whole note is still there on its own line
        print -r -- \"\$out\" | grep -qxE ' +needs a yes or a no' || exit 1
        print -r -- \"\$out\" | grep -qF '|' && exit 1
        print -r -- \"\$out\" | grep -q '5 tabs, 3 with a Claude session, 1 with copilot' || exit 1
        ## bm waiting: what needs him first (waiting, then done, then idle).
        ## The working one and the shell tab stay out. Copilot is named.
        out=\$(bm waiting) || exit 1
        [[ \"\$(print -r -- \"\$out\" | grep -E '^ +tab ' | awk '{ print \$2, \$3 }' | paste -sd'|' -)\" == '5 waiting|2 done|3 idle' ]] || exit 1
        [[ \"\$out\" == *'3 of 4'* ]] || exit 1
        [[ \"\$(print -r -- \"\$out\" | grep -A1 -E '^ +tab 2 ' | tail -1)\" == *'tests pass; not yet committed' ]] || exit 1
        print -r -- \"\$out\" | grep -E '^ +tab 3 ' | grep -q 'copilot' || exit 1
        ## A tab character in Claude's note cannot move the folder, so the
        ## open tab is still found. (Two reviewers, 2026-12-26: with one in
        ## the note, bm tab saw no tab there and opened a second one.) The
        ## note is shown with a space in its place.
        it2_reset
        it2_tab /dev/ttys001 claude done \$'fix the\\tbug' \"\$T/one\"
        [[ \"\$(_bm_tab_f \"\$(_bm_iterm_tabs)\" 5)\" == \"\$T/one\" ]] || exit 1
        bm waiting | grep -qxE ' +fix the bug' || exit 1
        ## A folder name with a line break in it cannot add a row of its own
        ## (a made-up tab on another tty that a command could be typed
        ## into), and an escape sequence in a folder name does not reach
        ## the screen.
        it2_reset
        it2_tab /dev/ttys001 claude working '' \$'/elsewhere\\nw1|1|/dev/ttys009|zsh|idle|S9||'\"\$T/one\"
        [[ \"\$(_bm_iterm_tabs | grep -c '')\" == 1 ]] || exit 1
        _bm_iterm_tabs | awk -F'|' '\$3 == \"/dev/ttys009\"' | grep -q . && exit 1
        it2_reset
        it2_tab /dev/ttys001 claude working '' \$'/tmp/x\\e]2;FORGED\\a'
        [[ \"\$(bm tabs ls)\" != *\$'\\e'* ]] || exit 1
        ## an it2 that prints an answer and then fails is not believed
        print -r -- '#!/bin/sh' > \"\$T/bin/it2bad\"
        print -r -- 'case \"\$1 \$2\" in \"tab list\") cat \"\$IT2_TABS\" ;; \"session list\") cat \"\$IT2_SESSIONS\"; exit 23 ;; esac' >> \"\$T/bin/it2bad\"
        chmod +x \"\$T/bin/it2bad\"
        it2_reset; it2_tab /dev/ttys001 claude done '' \"\$T/one\"
        BM_IT2=\"\$T/bin/it2bad\" _bm_it2_read > /dev/null && exit 1
        ## A long note is broken at a space, so no line is over 72 wide. All
        ## of its words are still there. (Seen on his Mac: Claude's line
        ## for a session at work made bm tabs ls 86 wide.)
        for cmd in 'bm tabs ls' 'bm waiting'; do
            it2_reset
            it2_tab /dev/ttys001 claude done 'Run the forty planted faults in eight parallel scratch copies and wait for all of them to end' \"\$T/one\"
            \${=cmd} > \"\$T/wide.out\" || exit 1
            LC_ALL=en_US.UTF-8 zsh -fc 'while IFS= read -r l; do (( \${#l} > 72 )) && exit 1; done; exit 0' < \"\$T/wide.out\" || exit 1
            [[ \"\$(tr -s ' \n' '  ' < \"\$T/wide.out\")\" == *'Run the forty planted faults in eight parallel scratch copies and wait for all of them to end'* ]] || exit 1
        done
        ## a state left on a tab that is back at its shell prompt is not shown
        it2_reset; it2_tab /dev/ttys001 zsh done 'left over' \"\$T/one\"
        out=\$(bm tabs ls) || exit 1
        print -r -- \"\$out\" | grep -Eq '^ +1 +no AI +one\$' || exit 1
        print -r -- \"\$out\" | grep -q 'left over' && exit 1
        ## a note iTerm2 holds with no state is not shown either: the note
        ## belongs to the state. (Not checked until a planted fault showed
        ## it on 2026-12-27.)
        it2_reset; it2_tab /dev/ttys001 copilot '' 'a note with no state' \"\$T/one\"
        out=\$(bm tabs ls) || exit 1
        print -r -- \"\$out\" | grep -Eq '^ +1 +copilot +one\$' || exit 1
        print -r -- \"\$out\" | grep -q 'a note with no state' && exit 1
        ## BM_IT2 set to nothing: it2 is never run, the old way answers
        print -r -- \"w|1|/dev/ttys009|zsh|\$T/four\" > \"\$OSA_OPEN\"
        [[ \"\$(BM_IT2='' _bm_iterm_tabs)\" == \"w|1|/dev/ttys009|zsh|\$T/four\" ]] || exit 1
        ## it2 gives no list (an older iTerm2, or no answer): the old way answers
        print -r -- 'not a list' > \"\$IT2_TABS\"
        [[ \"\$(_bm_iterm_tabs)\" == \"w|1|/dev/ttys009|zsh|\$T/four\" ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "it2: tabs, a state for Claude and Copilot, and Claude's note under its tab; bm waiting puts what needs him first; the old way answers when it2 does not"
    else
        fail_test "it2: wrong tab rows, a state or note missing or on the wrong tab, bm waiting in the wrong order, or no fallback"
    fi

    ## --- bm next: go to the AI session that is done or waiting (2026-12-26) ---
    if zsh -c "$prelude$fake_iterm$fake_it2
        export CLAUDE_JSON=\"\$T/claude.json\"
        print -r -- '#!/bin/sh' > \"\$T/bin/claude\"
        print -r -- 'cat \"\$CLAUDE_JSON\"' >> \"\$T/bin/claude\"
        print -r -- '#!/bin/sh' > \"\$T/bin/ps\"
        print -r -- 'case \"\$*\" in *\"-p 111\") echo ttys001 ;; *\"-p 222\") echo ttys002 ;; esac' >> \"\$T/bin/ps\"
        chmod +x \"\$T/bin/claude\" \"\$T/bin/ps\"; rehash
        print -r -- '[]' > \"\$CLAUDE_JSON\"
        mkdir -p \"\$T/one\" \"\$T/two\" \"\$T/three\"
        bm one \"\$T/one\" > /dev/null || exit 1
        bm two \"\$T/two\" > /dev/null || exit 1
        bm three \"\$T/three\" > /dev/null || exit 1
        it2_tab /dev/ttys001 claude working '' \"\$T/one\"
        it2_tab /dev/ttys002 claude done 'note of two' \"\$T/two\"
        it2_tab /dev/ttys003 claude idle '' \"\$T/three\"
        it2_tab /dev/ttys004 claude waiting 'wants a yes' /somewhere/else
        it2_tab /dev/ttys005 copilot done '' /another/place
        ## first: the one that is blocked on him, with its note
        out=\$(bm next) || exit 1
        [[ \"\$(tail -1 \"\$OSA_LOG\")\" == /dev/ttys004 ]] || exit 1
        [[ \"\$out\" == *'tab 4'* && \"\$out\" == *'wants a yes'* ]] || exit 1
        ## again: the one after it, though the first still waits. Then round.
        bm next > /dev/null || exit 1
        [[ \"\$(tail -1 \"\$OSA_LOG\")\" == /dev/ttys002 ]] || exit 1
        bm next > /dev/null || exit 1
        [[ \"\$(tail -1 \"\$OSA_LOG\")\" == /dev/ttys005 ]] || exit 1
        bm next > /dev/null || exit 1
        [[ \"\$(tail -1 \"\$OSA_LOG\")\" == /dev/ttys004 ]] || exit 1
        ## the working one and the idle one are never gone to
        grep -qE 'ttys001|ttys003' \"\$OSA_LOG\" && exit 1
        ## a word after it is refused and no tab is gone to (a reviewer,
        ## 2026-12-26: bm next --dry switched tabs)
        : > \"\$OSA_LOG\"
        bm next --dry > /dev/null 2>&1 && exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## the tab it went to cannot be written down: one line of its own
        ## says so, and no raw shell error is shown
        mkdir -p \"\$T/nextdir\"
        out=\$(BM_NEXT_FILE=\"\$T/nextdir\" bm next 2>&1) || exit 1
        [[ \"\$out\" == *'⚠'* && \"\$out\" != *'is a directory'* ]] || exit 1
        ## nothing is done or waiting: it says so and goes nowhere
        it2_reset
        it2_tab /dev/ttys001 claude working '' \"\$T/one\"
        it2_tab /dev/ttys003 claude idle '' \"\$T/three\"
        : > \"\$OSA_LOG\"
        out=\$(bm next) || exit 1
        [[ \"\$out\" == *'No AI session is done or waiting'* ]] || exit 1
        [[ ! -s \"\$OSA_LOG\" ]] || exit 1
        ## without it2 Claude's own word is all there is, and idle is gone to
        BM_IT2=''
        print -r -- \"w|1|/dev/ttys001|claude|\$T/one\" > \"\$OSA_OPEN\"
        print -r -- \"w|2|/dev/ttys002|claude|\$T/two\" >> \"\$OSA_OPEN\"
        print -r -- '[{\"pid\":111,\"status\":\"busy\",\"sessionId\":\"a-1\"},{\"pid\":222,\"status\":\"idle\",\"sessionId\":\"b-2\"}]' > \"\$CLAUDE_JSON\"
        bm next > /dev/null || exit 1
        [[ \"\$(tail -1 \"\$OSA_LOG\")\" == /dev/ttys002 ]] || exit 1
        ## Without it2 a Copilot tab has no state. bm waiting then says that
        ## one runs and that its state is not known. (A reviewer,
        ## 2026-12-26: it said \"No AI session runs in a tab\", which was
        ## not so.)
        print -r -- \"w|1|/dev/ttys007|copilot|\$T/one\" > \"\$OSA_OPEN\"
        print -r -- '[]' > \"\$CLAUDE_JSON\"
        out=\$(bm waiting) || exit 1
        [[ \"\$out\" != *'No AI session'* && \"\$out\" == *'AI sessions in tabs: 1'* && \"\$out\" == *'bm tabs ls'* ]] || exit 1
        ## next to one whose state is known, it gets a line of its own
        print -r -- \"w|2|/dev/ttys002|claude|\$T/two\" >> \"\$OSA_OPEN\"
        print -r -- '[{\"pid\":222,\"status\":\"idle\",\"sessionId\":\"b-2\"}]' > \"\$CLAUDE_JSON\"
        out=\$(bm waiting) || exit 1
        [[ \"\$out\" == *'1 of 1 AI sessions'* && \"\$out\" == *'1 more'* ]] || exit 1
        ## outside iTerm2: refused
        TERM_PROGRAM=Apple_Terminal bm next > /dev/null 2>&1 && exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm next goes to the session that waits on him, then the done ones in turn, never to a working or idle one, and says so when there is none"
    else
        fail_test "bm next went to the wrong tab, to a working or idle one, did not move on when typed again, or ran outside iTerm2"
    fi

    ## --- bm peek: the last lines of a bookmark's tab, without going there (2026-12-26) ---
    if zsh -c "$prelude$fake_iterm$fake_it2
        mkdir -p \"\$T/one\" \"\$T/two\"
        bm one \"\$T/one\" > /dev/null || exit 1
        bm two \"\$T/two\" > /dev/null || exit 1
        it2_tab /dev/ttys001 zsh '' '' /somewhere/else
        it2_tab /dev/ttys002 claude done '' \"\$T/one\"
        printf 'line 1\nline 2\nline 3   \n\n\n' > \"\$IT2_SCREEN\"
        out=\$(bm peek one) || exit 1
        ## asked for the screen of THAT tab's session, and never switched to it
        grep -q -- '--session S1' \"\$IT2_LOG\" || exit 1
        [[ ! -e \"\$OSA_LOG\" ]] || exit 1
        [[ \"\$out\" == *'line 1'* && \"\$out\" == *'tab 2'* ]] || exit 1
        ## it ends at the last line with text on it, spaces at its end cut
        [[ \"\$(print -r -- \"\$out\" | tail -1)\" == 'line 3' ]] || exit 1
        ## a number: that many lines
        out=\$(bm peek one 2) || exit 1
        [[ \"\$out\" != *'line 1'* && \"\$out\" == *'line 2'* && \"\$out\" == *'line 3'* ]] || exit 1
        ## an escape sequence on that screen does not reach this terminal
        printf 'red \\033[31mtext\n' > \"\$IT2_SCREEN\"
        out=\$(bm peek one) || exit 1
        [[ \"\$out\" == *'text'* && \"\$out\" != *\$'\\033'* ]] || exit 1
        ## refused, each with its reason: no tab in that folder, no such
        ## bookmark, no name, a count that is no number, and no it2
        out=\$(bm peek two 2>&1) && exit 1
        [[ \"\$out\" == *'No tab'* ]] || exit 1
        bm peek nosuch > /dev/null 2>&1 && exit 1
        bm peek > /dev/null 2>&1 && exit 1
        bm peek one many > /dev/null 2>&1 && exit 1
        out=\$(BM_IT2='' bm peek one 2>&1) && exit 1
        [[ \"\$out\" == *'it2'* ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm peek prints the last lines of that bookmark's tab, without switching, with no escape sequence passed on"
    else
        fail_test "bm peek read the wrong tab, switched tabs, passed an escape sequence on, or did not refuse"
    fi

    fi   ## jq

    ## --- bm ls @mbp: the other Mac's own bookmarks, read live, nothing kept (2026-12-26) ---
    ## Mark, 2026-12-26: bm never syncs. This only SHOWS what ssh printed.
    if zsh -c "$prelude
        ssh() { print -r -- \"\$*\" >> \"\$T/ssh.log\"; [[ -n \"\$SSH_FAIL\" ]] && return 255; command cat \"\$T/remote.txt\"; }
        printf '%s\n' \
           'theirs|/Users/x/proj|4|0|lab|marks-macbook-pro|their note' \
           'both|/Users/x/any|1|0||any' \
           'notthere|/Users/x/studio|9|0||thishost' \
           'box|host9:/srv|2|0||any' > \"\$T/remote.txt\"
        mkdir -p \"\$T/mine\"
        bm mine \"\$T/mine\" > /dev/null || exit 1
        : > \"\$T/ssh.log\"
        before=\$(cksum < \"\$BOOKMARKS_FILE\"); files_before=\$(command ls -A \"\$T\")
        out=\$(bm ls @mbp) || exit 1
        ## asked over ssh, by that Mac's alias, with no password question
        grep -q 'BatchMode=yes' \"\$T/ssh.log\" || exit 1
        grep -qw 'macbook' \"\$T/ssh.log\" || exit 1
        ## its own rows and the ones for every Mac. Not a row it holds for
        ## another Mac, and not this Mac's bookmarks
        [[ \"\$out\" == *theirs* && \"\$out\" == *both* && \"\$out\" == *box* ]] || exit 1
        [[ \"\$out\" != *notthere* && \"\$out\" != *mine* ]] || exit 1
        [[ \"\$out\" == *'[lab]'* && \"\$out\" == *'their note'* && \"\$out\" == *'/Users/x/proj'* ]] || exit 1
        ## a folder that is on every Mac says so. That Mac's own row does
        ## not, and neither does a remote host. (Not checked until a
        ## planted fault showed it on 2026-12-27.)
        print -r -- \"\$out\" | grep -qxE ' +⇄ +both +\(all Macs\) +\(used 1\)' || exit 1
        print -r -- \"\$out\" | grep -E 'theirs|box' | grep -q 'all Macs' && exit 1
        ## nothing is kept: this Mac's file is the same, and no file appeared
        [[ \"\$(cksum < \"\$BOOKMARKS_FILE\")\" == \"\$before\" ]] || exit 1
        [[ \"\$(command ls -A \"\$T\")\" == \"\$files_before\" ]] || exit 1
        ## with a label: only its rows. The label is compared whole: \"la\"
        ## is not \"lab\"
        out=\$(bm ls @mbp lab) || exit 1
        [[ \"\$out\" == *theirs* && \"\$out\" != *both* && \"\$out\" != *box* ]] || exit 1
        out=\$(bm ls @mbp la) || exit 1
        [[ \"\$out\" != *theirs* ]] || exit 1
        ## the ssh alias and the Mac's full name work as well as its short name
        bm ls @macbook > /dev/null || exit 1
        bm ls @marks-macbook-pro > /dev/null || exit 1
        ## no answer: it says so, lists nothing, and fails
        out=\$(SSH_FAIL=1 bm ls @mbp 2>&1) && exit 1
        [[ \"\$out\" == *'did not answer'* && \"\$out\" != *theirs* ]] || exit 1
        ## a Mac it has no name for: refused, and ssh is not run
        calls=\$(grep -c '' \"\$T/ssh.log\")
        bm ls @nosuch > /dev/null 2>&1 && exit 1
        [[ \"\$(grep -c '' \"\$T/ssh.log\")\" == \"\$calls\" ]] || exit 1
        ## this Mac's own name: its plain list, no ssh
        BM_HOST_LABELS[thishost]=me; BM_HOST_SSH[thishost]=me
        out=\$(bm ls @me) || exit 1
        [[ \"\$out\" == *'THIS MAC'* && \"\$out\" == *mine* ]] || exit 1
        [[ \"\$(grep -c '' \"\$T/ssh.log\")\" == \"\$calls\" ]] || exit 1
        ## an escape sequence in the other Mac's file does not reach this terminal
        printf 'esc|/x/\\033[31mred|0|0||any\n' > \"\$T/remote.txt\"
        out=\$(bm ls @mbp) || exit 1
        [[ \"\$out\" == *esc* && \"\$out\" != *\$'\\033'* ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm ls @mbp shows the other Mac's own bookmarks read over ssh, keeps nothing, and says so when that Mac does not answer"
    else
        fail_test "bm ls @mbp listed the wrong rows, wrote something on this Mac, or hid that the other Mac did not answer"
    fi

    ## --- a note per bookmark, and bm here (2026-12-26) ---
    ## The note is a seventh field. Every command that writes a row has to
    ## carry it, and every one that reads a row must not glue it onto the
    ## Mac's name (that would hide the bookmark).
    if zsh -c "$prelude$fake_iterm
        mkdir -p \"\$T/one/sub/deep\" \"\$T/two\"
        bm one \"\$T/one\" --label a > /dev/null || exit 1
        bm two \"\$T/two\" > /dev/null || exit 1
        ## no note: the row has six fields, as before
        [[ \"\$(_bm_get one | awk -F'|' '{ print NF }')\" == 6 ]] || exit 1
        bm note one > /dev/null || exit 1
        bm note one runner fleet, ARC on EKS > /dev/null || exit 1
        [[ \"\$(_bm_get one | cut -d'|' -f7)\" == 'runner fleet, ARC on EKS' ]] || exit 1
        [[ \"\$(bm note one)\" == *'runner fleet, ARC on EKS'* ]] || exit 1
        ## every other write keeps it: a jump, a label, a scope, a rename,
        ## and a save that points the bookmark somewhere else
        cd /; bm one > /dev/null || exit 1
        bm label one +b > /dev/null || exit 1
        bm scope one any > /dev/null || exit 1
        bmrename one uno > /dev/null || exit 1
        _bm_confirm() { return 0; }
        bm uno \"\$T/two\" > /dev/null || exit 1
        [[ \"\$(_bm_get uno)\" == \"uno|\$T/two|1|\"*'|a,b|any|runner fleet, ARC on EKS' ]] || exit 1
        ## the list: the note under the folder, and the row still reads as
        ## one for every Mac
        out=\$(bml)
        [[ \"\$(print -r -- \"\$out\" | grep -A2 -E '^  ✓ uno ' | tail -1)\" == '      # runner fleet, ARC on EKS' ]] || exit 1
        print -r -- \"\$out\" | grep -E '^  ✓ uno ' | grep -qF '(all Macs)' || exit 1
        ## bm check does not call a row with a note a bad line
        bmcheck | grep -q '0 bad lines' || exit 1
        ## the menu: the note is the fourth piece of its row, shown under the
        ## list with the folder. A row with no note is as it was
        fzf() { command cat > \"\$T/menu\"; return 1; }
        bm > /dev/null 2>&1
        [[ \"\$(grep '^uno' \"\$T/menu\")\" == \"\$(printf '%s\t%s\t%s\t%s' uno '✓ uno  [a,b]' \"\$T/two\" 'runner fleet, ARC on EKS')\" ]] || exit 1
        [[ \"\$(grep '^two' \"\$T/menu\")\" == \"\$(printf '%s\t%s\t%s' two '✓ two' \"\$T/two\")\" ]] || exit 1
        ## refused, and the old note stays: a bar in it, over 60 characters,
        ## a bookmark that is not there
        bm note uno 'a|b' > /dev/null 2>&1 && exit 1
        bm note uno \"\${(l:61::x:)}\" > /dev/null 2>&1 && exit 1
        bm note nosuch hello > /dev/null 2>&1 && exit 1
        [[ \"\$(_bm_get uno | cut -d'|' -f7)\" == 'runner fleet, ARC on EKS' ]] || exit 1
        ## 60 characters is taken
        bm note uno \"\${(l:60::x:)}\" > /dev/null || exit 1
        ## \"clear\" with a space typed after it clears too. It is not kept
        ## as a note that says \"clear\" (a reviewer, 2026-12-26)
        bm note uno 'clear ' > /dev/null || exit 1
        [[ \"\$(_bm_get uno | awk -F'|' '{ print NF }')\" == 6 ]] || exit 1
        bm note uno back again > /dev/null || exit 1
        ## clear: back to six fields
        bm note uno clear > /dev/null || exit 1
        [[ \"\$(_bm_get uno | awk -F'|' '{ print NF }')\" == 6 ]] || exit 1
        ## bm here: which bookmark this folder is, with its labels and note
        bm sub \"\$T/one/sub\" --label x > /dev/null || exit 1
        bm note sub the sub one > /dev/null || exit 1
        bm above \"\$T/one\" > /dev/null || exit 1
        cd \"\$T/one/sub\"
        out=\$(bm here) || exit 1
        [[ \"\$out\" == *sub* && \"\$out\" == *'[x]'* && \"\$out\" == *'the sub one'* && \"\$out\" != *above* ]] || exit 1
        ## a folder under one: it is no bookmark, and the NEAREST one above is named
        cd \"\$T/one/sub/deep\"
        out=\$(bm here) && exit 1
        [[ \"\$out\" == *'Inside'*sub* && \"\$out\" != *above* ]] || exit 1
        ## under none at all
        cd /
        out=\$(bm here) && exit 1
        [[ \"\$out\" == *'no bookmark'* && \"\$out\" != *Inside* ]] || exit 1
        ## the tab pick list: a note is the third piece of its row, and a
        ## row with no note is the two pieces it always was
        fzf() { command cat > \"\$T/pick.txt\"; return 130; }
        bm tab > /dev/null 2>&1
        grep -qxE \$'sub\tsub +-\tthe sub one' \"\$T/pick.txt\" || exit 1
        grep -qxE \$'above\tabove +-' \"\$T/pick.txt\" || exit 1
        ## bm labels: the note is under its row, as in bm ls, with one label
        ## or all of them, inside iTerm2 and outside. A row with no note
        ## gets no line. (Mark, 2026-12-26: he reads a group there, and
        ## asked where the notes were.)
        out=\$(bm labels x) || exit 1
        [[ \"\$(print -r -- \"\$out\" | grep -A1 -E '^   sub( |\$)' | tail -1)\" == '      # the sub one' ]] || exit 1
        out=\$(bm labels --all) || exit 1
        [[ \"\$(print -r -- \"\$out\" | grep -c '^      # ')\" == 1 ]] || exit 1
        ## the short list (no label after it) has names only, no note
        out=\$(bm labels) || exit 1
        [[ \"\$(print -r -- \"\$out\" | grep -c '^      # ')\" == 0 ]] || exit 1
        out=\$(TERM_PROGRAM=Apple_Terminal bm labels x) || exit 1
        [[ \"\$(print -r -- \"\$out\" | grep -A1 -E '^   sub( |\$)' | tail -1)\" == '      # the sub one' ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "a note per bookmark: every write keeps it, the list, the menu and bm labels show it, a bad one is refused; bm here names this folder's bookmark or the nearest above"
    else
        fail_test "a note was lost by another write, hid its bookmark, was not shown, or a bad one was taken; or bm here named the wrong bookmark"
    fi

    ## --- a bookmark is a path (~name), and bm NAME/sub (2026-12-26) ---
    if zsh -c "$prelude
        mkdir -p \"\$T/proj/docs/api\" \"\$T/other\"
        bm proj \"\$T/proj\" > /dev/null || exit 1
        ## ~proj is the folder, in any command
        [[ \"\${nameddirs[proj]}\" == \"\$T/proj\" ]] || exit 1
        x=~proj/docs
        [[ \"\$x\" == \"\$T/proj/docs\" ]] || exit 1
        ## renamed or removed: the old ~name goes with it
        bmrename proj pr > /dev/null || exit 1
        (( \${+nameddirs[proj]} )) && exit 1
        [[ \"\${nameddirs[pr]}\" == \"\$T/proj\" ]] || exit 1
        _bm_confirm() { return 0; }
        bmrm pr > /dev/null || exit 1
        (( \${+nameddirs[pr]} )) && exit 1
        ## not made: a ~name something else set, a name with a space, a remote
        ## host, a folder on another Mac
        hash -d taken=/tmp
        bm taken \"\$T/other\" > /dev/null || exit 1
        [[ \"\${nameddirs[taken]}\" == /tmp ]] || exit 1
        bm 'my name' \"\$T/other\" > /dev/null || exit 1
        bm far host1:/srv > /dev/null || exit 1
        bm away \"\$T/other\" --scope marks-macbook-pro > /dev/null || exit 1
        (( \${+nameddirs[my name]} + \${+nameddirs[far]} + \${+nameddirs[away]} )) && exit 1
        ## nor for / or the home folder: every path would then start ~name
        bm slash / > /dev/null || exit 1
        bm myhome \"\$HOME\" > /dev/null || exit 1
        (( \${+nameddirs[slash]} + \${+nameddirs[myhome]} )) && exit 1
        ## and taking it does not remove the one something else set
        bmrm taken > /dev/null || exit 1
        [[ \"\${nameddirs[taken]}\" == /tmp ]] || exit 1
        ## a bookmark another shell saved is there at the next prompt
        print -r -- \"late|\$T/other|0|0||any\" >> \"\$BOOKMARKS_FILE\"
        _bm_named_refresh
        [[ \"\${nameddirs[late]}\" == \"\$T/other\" ]] || exit 1
        ## two saves of the same size in the same second: the second one is
        ## seen too. (Two reviewers, 2026-12-26: only the file's time and
        ## size were compared, and a rename to a name of the same length
        ## kept the old ~name in every other tab.)
        print -r -- \"qa|\$T/other|0|0||any\" >> \"\$BOOKMARKS_FILE\"
        _bm_named_refresh
        [[ \"\${nameddirs[qa]}\" == \"\$T/other\" ]] || exit 1
        content=\"\$(< \"\$BOOKMARKS_FILE\")\"
        print -r -- \"\${content//qa\\|/qb|}\" > \"\$BOOKMARKS_FILE\"
        _bm_named_refresh
        [[ -z \"\${nameddirs[qa]}\" && \"\${nameddirs[qb]}\" == \"\$T/other\" ]] || exit 1
        ## a ~name that another tool has pointed somewhere else since is
        ## theirs now: bm does not take it away or point it back
        hash -d qb=/tmp
        _bm_named_dirs
        [[ \"\${nameddirs[qb]}\" == /tmp ]] || exit 1
        ## bm NAME/sub jumps into a folder under the bookmark, and counts as a use
        bm top \"\$T/proj\" > /dev/null || exit 1
        cd /; bm top/docs/api > /dev/null || exit 1
        [[ \"\$PWD\" == \"\$T/proj/docs/api\" ]] || exit 1
        [[ \"\$(_bm_get top | cut -d'|' -f3)\" == 1 ]] || exit 1
        ## a folder that is not there: refused, not counted, and we stay put
        cd /; bm top/nope > /dev/null 2>&1 && exit 1
        [[ \"\$PWD\" == / && \"\$(_bm_get top | cut -d'|' -f3)\" == 1 ]] || exit 1
        ## a bookmark whose own name holds a slash wins as typed
        bm 'top/docs' \"\$T/other\" > /dev/null || exit 1
        cd /; bm top/docs > /dev/null || exit 1
        [[ \"\$PWD\" == \"\$T/other\" ]] || exit 1
        ## on a remote host the folder goes onto the path
        bm box host1:/srv > /dev/null || exit 1
        out=\$(bm box/logs) || exit 1
        [[ \"\$out\" == *\"/srv/logs\"* ]] || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "~name is the bookmark's folder and follows a rename, a removal and another shell's save; bm NAME/sub jumps under a bookmark"
    else
        fail_test "~name was wrong, stale, or took a name that was not bm's; or bm NAME/sub went to the wrong place or counted a failed jump"
    fi

    ## --- bm tree: a bookmark for every folder under one (2026-12-26) ---
    ## Mark, 2026-12-22: \"make our bm tool bookmark all those new folder\".
    if zsh -c "$prelude
        mkdir -p \"\$T/work/alpha\" \"\$T/work/beta\" \"\$T/work/has space\" \"\$T/work/.hidden\" \"\$T/work/gamma\" \"\$T/elsewhere\" \"\$T/here/x\"
        : > \"\$T/work/afile\"
        bm gamma_old \"\$T/work/gamma\" > /dev/null || exit 1
        bm beta \"\$T/elsewhere\" > /dev/null || exit 1
        _bm_confirm() { print -r -- \"\$1\" >> \"\$T/asked.txt\"; return \${ANSWER:-1}; }
        before=\$(cksum < \"\$BOOKMARKS_FILE\")
        ## --dry: the list, no question, nothing written
        out=\$(bm tree \"\$T/work\" +grp --dry) || exit 1
        [[ \"\$out\" == *alpha* && \"\$out\" == *has_space* ]] || exit 1
        [[ ! -e \"\$T/asked.txt\" && \"\$(cksum < \"\$BOOKMARKS_FILE\")\" == \"\$before\" ]] || exit 1
        ## it says what it leaves alone and why
        [[ \"\$out\" == *gamma_old* && \"\$out\" == *beta* ]] || exit 1
        ## answered no: asked about the 2, nothing written
        bm tree \"\$T/work\" +grp > /dev/null 2>&1 && exit 1
        grep -q '2' \"\$T/asked.txt\" || exit 1
        [[ \"\$(cksum < \"\$BOOKMARKS_FILE\")\" == \"\$before\" ]] || exit 1
        ## answered yes: the two new ones, with the label, for this Mac
        ANSWER=0 bm tree \"\$T/work\" +grp > /dev/null 2>&1 || exit 1
        [[ \"\$(_bm_get alpha)\" == \"alpha|\$T/work/alpha|0|\"*'|grp|thishost' ]] || exit 1
        [[ \"\$(_bm_get has_space | cut -d'|' -f2)\" == \"\$T/work/has space\" ]] || exit 1
        ## left alone: the folder that had a bookmark, the name that was
        ## taken, the hidden folder and the file
        [[ \"\$(_bm_get beta | cut -d'|' -f2)\" == \"\$T/elsewhere\" ]] || exit 1
        _bm_exists gamma && exit 1
        _bm_exists .hidden && exit 1
        _bm_exists afile && exit 1
        [[ \"\$(grep -c '' \"\$BOOKMARKS_FILE\")\" == 4 ]] || exit 1
        ## again: nothing is left to add, it says so and asks nothing
        : > \"\$T/asked.txt\"
        out=\$(ANSWER=0 bm tree \"\$T/work\" +grp) || exit 1
        [[ \"\$out\" == *'Nothing to add'* && ! -s \"\$T/asked.txt\" ]] || exit 1
        ## no folder given: the one we are in. No label given: none is set
        cd \"\$T/here\"
        ANSWER=0 bm tree > /dev/null 2>&1 || exit 1
        [[ \"\$(_bm_get x)\" == \"x|\$T/here/x|0|\"*'||thishost' ]] || exit 1
        ## another shell bookmarks one of the folders, under another name,
        ## while the question waits: that folder does not get a second
        ## bookmark, and the other folder is still added
        mkdir -p \"\$T/race/p\" \"\$T/race/q\"
        _bm_confirm() { bm elsewhere_p \"\$T/race/p\" > /dev/null; return 0; }
        bm tree \"\$T/race\" > /dev/null 2>&1
        [[ \"\$(awk -F'|' -v t=\"\$T/race/p\" '\$2 == t' \"\$BOOKMARKS_FILE\" | grep -c '')\" == 1 ]] || exit 1
        [[ \"\$(_bm_get q | cut -d'|' -f2)\" == \"\$T/race/q\" ]] || exit 1
        ## refused: no such folder, a second plain word, a bad label, an unknown option
        bm tree \"\$T/nope\" > /dev/null 2>&1 && exit 1
        bm tree \"\$T/work\" grp > /dev/null 2>&1 && exit 1
        bm tree \"\$T/work\" '+a*b' > /dev/null 2>&1 && exit 1
        bm tree \"\$T/work\" --bogus > /dev/null 2>&1 && exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm tree adds a bookmark for each folder under one after a yes, with the label, and leaves alone what has a bookmark or whose name is taken"
    else
        fail_test "bm tree wrote without a yes, took over a name, bookmarked a folder twice, or added a hidden folder or a file"
    fi

    ## --- the AI review of 2026-12-26, older code, and bm undo ---
    ## Mark, 2026-12-26: \"yes fix those and test it\". Three things two
    ## reviewers found, each seen here first: \`bm rm .\` saved a bookmark
    ## called rm; \`bm tabs a b\` took only b; \`bm prune\` removed by name
    ## after its question, so a bookmark another tab had repaired meanwhile
    ## went too. And bm undo, which both reviewers asked for.
    if zsh -c "$prelude$fake_iterm
        mkdir -p \"\$T/one\" \"\$T/two\" \"\$T/g1\" \"\$T/g2\" \"\$T/g3\"
        ## no change has been made yet: there is nothing to undo
        bm undo > /dev/null 2>&1 && exit 1
        bm one \"\$T/one\" --label a > /dev/null || exit 1
        bm two \"\$T/two\" --label b > /dev/null || exit 1
        _bm_confirm() { return 0; }
        ## bm rm, bm rename, bm code are not commands and never a name: each
        ## says what the command is, and saves nothing
        cd \"\$T/one\"
        for word in rm rename code; do
            out=\$(bm \$word . 2>&1) && exit 1
            [[ \"\$out\" == *\"bm\$word\"* ]] || exit 1
            _bm_exists \$word && exit 1
        done
        bm rm one > /dev/null 2>&1 && exit 1
        _bm_exists one || exit 1
        cd /
        ## bm tabs with two labels is refused. The last one is not taken
        out=\$(bm tabs a b --dry 2>&1) && exit 1
        [[ \"\$out\" == *'one label'* ]] || exit 1
        ## prune looks again after the yes: a bookmark that was pointed
        ## somewhere else meanwhile stays, and so does one whose folder is
        ## back. Only the one still missing goes, and the count says so.
        bm fixme \"\$T/g1\" > /dev/null || exit 1
        bm cameback \"\$T/g2\" > /dev/null || exit 1
        bm dead \"\$T/g3\" > /dev/null || exit 1
        rmdir \"\$T/g1\" \"\$T/g2\" \"\$T/g3\"
        asked=0
        _bm_confirm() { if (( ! asked )); then asked=1; bm fixme \"\$T/two\" > /dev/null; mkdir \"\$T/g2\"; fi; return 0; }
        bm prune > \"\$T/prune.out\" || exit 1
        _bm_exists dead && exit 1
        [[ \"\$(_bm_get fixme | cut -d'|' -f2)\" == \"\$T/two\" ]] || exit 1
        _bm_exists cameback || exit 1
        grep -q 'Removed 1 ' \"\$T/prune.out\" || exit 1
        _bm_confirm() { return 0; }
        ## bm undo puts back what the last change took: here, the prune
        bm undo > /dev/null || exit 1
        [[ \"\$(_bm_get dead | cut -d'|' -f2)\" == \"\$T/g3\" ]] || exit 1
        ## typed again, the change is back
        bm undo > /dev/null || exit 1
        _bm_exists dead && exit 1
        ## a note, a second note, a jump, then undo: the first note is back
        ## and the jump is still counted. It says what goes back.
        bm note two first > /dev/null || exit 1
        bm note two second > /dev/null || exit 1
        cd /; bm two > /dev/null || exit 1
        out=\$(bm undo) || exit 1
        [[ \"\$(_bm_get two | cut -d'|' -f7)\" == first ]] || exit 1
        [[ \"\$(_bm_get two | cut -d'|' -f3)\" == 1 ]] || exit 1
        [[ \"\$out\" == *two* && \"\$out\" == *note* && \"\$out\" == *first* ]] || exit 1
        ## a no changes nothing
        before=\$(cksum < \"\$BOOKMARKS_FILE\")
        _bm_confirm() { return 1; }
        bm undo > /dev/null 2>&1 && exit 1
        [[ \"\$(cksum < \"\$BOOKMARKS_FILE\")\" == \"\$before\" ]] || exit 1
        _bm_confirm() { return 0; }
        ## a removal, a new bookmark, and a change made in the editor
        bmrm one > /dev/null || exit 1
        _bm_exists one && exit 1
        bm undo > /dev/null || exit 1
        [[ \"\$(_bm_get one | cut -d'|' -f5)\" == a ]] || exit 1
        bm extra \"\$T/g2\" > /dev/null || exit 1
        bm undo > /dev/null || exit 1
        _bm_exists extra && exit 1
        print -r -- '#!/bin/sh' > \"\$T/bin/fakeed\"
        print -r -- 'echo \"viaedit|/tmp|0|0||any\" >> \"\$1\"' >> \"\$T/bin/fakeed\"
        chmod +x \"\$T/bin/fakeed\"
        EDITOR=\"\$T/bin/fakeed\" bm edit > /dev/null || exit 1
        _bm_exists viaedit || exit 1
        before=\$(cut -d'|' -f1,2,5- \"\$BOOKMARKS_FILE\" | grep -v '^viaedit|')
        bm undo > /dev/null || exit 1
        _bm_exists viaedit && exit 1
        ## and it is the edit that was undone, not the change before it:
        ## every other row is as it was (extra, undone above, stays away)
        [[ \"\$(cut -d'|' -f1,2,5- \"\$BOOKMARKS_FILE\")\" == \"\$before\" ]] || exit 1
        ## the list changes while the question waits: nothing is put back
        bm note one n1 > /dev/null || exit 1
        asked=0
        _bm_confirm() { if (( ! asked )); then asked=1; bm note two n2 > /dev/null; fi; return 0; }
        bm undo > /dev/null 2>&1 && exit 1
        [[ \"\$(_bm_get one | cut -d'|' -f7)\" == n1 && \"\$(_bm_get two | cut -d'|' -f7)\" == n2 ]] || exit 1
        ## a word after it is refused
        bm undo now > /dev/null 2>&1 && exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm rm/rename/code are refused, bm tabs takes one label, prune looks again after the yes; bm undo puts back the last change, keeps the use counts, and asks first"
    else
        fail_test "bm rm, rename or code was saved as a name, bm tabs took a second label, prune removed a repaired bookmark, or bm undo put back the wrong thing or did not ask"
    fi

    ## --- the trim of 2026-12-26: a short help, bm stats and four aliases gone ---
    ## Mark picked these from a list, after a look at what he types: of 134
    ## bm lines in his shell history none was stats or one of the four
    ## second spellings, and bm help was 113 lines.
    if zsh -c "$prelude
        ## bm help is the short one: the daily commands, 30 lines at most,
        ## no line over 70 wide, and it says where the rest is
        out=\$(bm help) || exit 1
        [[ \"\$(print -r -- \"\$out\" | grep -c '')\" -le 30 ]] || exit 1
        for word in 'bm <name>' 'bm ls' 'bm tab' 'bm waiting' 'bm next' 'bm undo' 'bm help all'; do
            [[ \"\$out\" == *\"\$word\"* ]] || exit 1
        done
        print -r -- \"\$out\" | LC_ALL=en_US.UTF-8 zsh -fc 'while IFS= read -r l; do (( \${#l} > 70 )) && exit 1; done; exit 0' || exit 1
        [[ \"\$(bm -h)\" == \"\$out\" ]] || exit 1
        ## bm help all is the whole of it: every command bm takes is in it
        all=\$(bm help all) || exit 1
        [[ \"\$(print -r -- \"\$all\" | grep -c '')\" -gt 60 ]] || exit 1
        for word in \$_BM_RESERVED; do
            [[ \"\$word\" == (tag|untag|tags|go|list|-h|rm|rename|code|stats) ]] && continue
            [[ \"\$all\" == *\"bm \$word\"* ]] || { echo \"not in bm help all: \$word\"; exit 1; }
        done
        ## bm stats is gone. It says so, and can never be a bookmark's name
        mkdir -p \"\$T/one\"; cd \"\$T/one\"
        out=\$(bm stats 2>&1) && exit 1
        [[ \"\$out\" == *'bm ls'* ]] || exit 1
        bm stats . > /dev/null 2>&1 && exit 1
        _bm_exists stats && exit 1
        (( \${+functions[bmstats]} )) && exit 1
        [[ \"\$all\" != *'bm stats'* ]] || exit 1
        ## the four second spellings are gone
        for word in bookmarks bookmark bmlist bmhelp; do
            (( \${+aliases[\$word]} )) && exit 1
        done
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "the trim: bm help is short and bm help all has every command, bm stats and the four second spellings are gone"
    else
        fail_test "the trim: bm help is long or misses a daily command, bm help all misses a command, or bm stats or an alias is still there"
    fi

    ## --- TAB: a command word completes (2026-12-26) ---
    ## Mark, 2026-12-26: \"bm wait<tab>\" did nothing. The completion offered
    ## \"waiting\" and then returned 1, because its LAST call (the bookmark
    ## names) found none. His TAB key (fzf-tab) goes by that return value and
    ## put nothing on the line. Names worked, command words did not.
    ## _describe and _files are zsh's own and only run inside the line
    ## editor, so two stand-ins are used here: each returns 0 when one of its
    ## rows starts with what was typed, as the real ones do. The real key
    ## press was checked by hand in a pseudo terminal with his own config.
    if zsh -c "$prelude
        mkdir -p \"\$T/one\"
        bm proj \"\$T/one\" --label wf > /dev/null || exit 1
        _describe() {
            local -a rows
            rows=(\"\${(@P)2}\")
            local row
            for row in \$rows; do [[ \"\${row%%:*}\" == \${PREFIX}* ]] && return 0; done
            return 1
        }
        _files() { return 1; }
        tab() { words=(\"\$@\"); CURRENT=\${#words}; PREFIX=\"\${words[-1]}\"; _bm_completion; }
        tab bm wait || exit 1
        tab bm ne || exit 1
        tab bm pee || exit 1
        ## every command word bm takes is offered. The old words that only
        ## print the new word, the two second spellings, the three words
        ## that are refused (rm, rename, code), and stats, which Mark had
        ## taken out on 2026-12-26, are left out.
        for word in \$_BM_RESERVED; do
            [[ \"\$word\" == (tag|untag|tags|go|list|-h|rm|rename|code|stats) ]] && continue
            tab bm \"\$word\" || { echo \"no TAB for \$word\"; exit 1; }
        done
        ## a bookmark name still completes, and nothing is not something
        tab bm pro || exit 1
        tab bm zzzz && exit 1
        ## the second word: a command of bm tabs / bm labels, a label, a Mac
        tab bm tabs sa || exit 1
        tab bm tabs wf || exit 1
        tab bm tabs zzzz && exit 1
        tab bm labels cl || exit 1
        tab bm labels wf || exit 1
        tab bm ls @ || exit 1
        tab bm ls wf || exit 1
        tab bm ls zzzz && exit 1
        tab bm note pro || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "TAB completes a command word (bm wait -> waiting), every command bm takes, a bookmark name, a label and a Mac, and finds nothing for nothing"
    else
        fail_test "TAB: bm's completion said it found nothing for a command word, a name, a label or a Mac, or said it found something for nothing"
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
