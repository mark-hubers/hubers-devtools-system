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
        autoload -Uz compinit; compinit -u -d \"\$T/zcompdump\" 2>/dev/null
        source \"$src\" > /dev/null
        _bm_host() { echo thishost; }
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

    ## --- bm tabs: one tab per LOCAL bookmark with the tag (2026-12-22) ---
    ## A fake osascript first on PATH writes down its arguments, so no tab is
    ## opened. It has to be on PATH: the code calls `command osascript`.
    if zsh -c "$prelude
        export OSA_LOG=\"\$T/osa.log\"
        mkdir -p \"\$T/bin\" \"\$T/one\" \"\$T/it's two\" \"\$T/untagged\"
        print -r -- '#!/bin/sh' > \"\$T/bin/osascript\"
        print -r -- 'printf \"%s\\n\" \"\$@\" >> \"\$OSA_LOG\"' >> \"\$T/bin/osascript\"
        chmod +x \"\$T/bin/osascript\"; PATH=\"\$T/bin:\$PATH\"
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
        ## outside iTerm2 it refuses and opens nothing
        TERM_PROGRAM=Apple_Terminal bm tabs grp > /dev/null 2>&1 && exit 1
        [[ ! -e \"\$OSA_LOG\" ]] || exit 1
        ## inside iTerm2: two tabs, each with its name and a cd to the quoted folder
        TERM_PROGRAM=iTerm.app bm tabs grp > /dev/null 2>&1 || exit 1
        [[ \"\$(grep -c '^on run argv\$' \"\$OSA_LOG\")\" == 2 ]] || exit 1
        grep -qxF 'one' \"\$OSA_LOG\" || exit 1
        grep -qxF \"cd '\$T/it'\\\\''s two' && clear\" \"\$OSA_LOG\" || exit 1
        ## --claude adds a claude start, named after the bookmark
        : > \"\$OSA_LOG\"
        TERM_PROGRAM=iTerm.app bm tabs grp --claude > /dev/null 2>&1 || exit 1
        grep -qF \"&& clear && claude --name 'one'\" \"\$OSA_LOG\" || exit 1
        cleanup; exit 0
    " > /dev/null 2>&1; then
        pass_test "bm tabs opens one tab per local tagged bookmark, quotes the folder, and --dry opens nothing"
    else
        fail_test "bm tabs opened the wrong tabs, or opened one when it should not"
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
