# Session History - hubers-devtools-system

---

## 2026-12-23 - `bm` belongs to this project now

Mark, 11:57: "bm is yours now". Until then the `gh_wf_core` session (GHE) wrote
`bm tabs`, `bm tab` and the tab save and restore, because it needed tabs for the
GitHub work. Two sessions on one file lost him. From here on this project is the
only one that edits `terminal-config/home/.zsh/bookmarks.zsh` and
`tests/tests.d/13-bookmarks.sh`. GHE uses `bm` and reports what it sees.

Start state: `e904b1c`, pushed, the same file on the Studio and the MacBook.

### bm: open items

FIRST REAL TAB, 2026-12-23 16:40, run from this session on Mark's "do what u
need now": `bm tab gh_runners --claude`. Tab 14 opened in the folder, Claude
runs in it, `bm tabs ls` shows "14 claude idle gh_runners". The session is
named `gh_runners`, nameSource `user`, before its first prompt. The tab that
was in front was selected again by its tty (a real `_bm_select_tab`), 1.1 s
away in all. So the plain `create tab`, Claude starting in a new tab, and a
real select are proven. Still not proven: typing into a tab that is already
open, `bm tabs TAG` on many folders, save and restore, and whether the "this is
a NEW tab" line can be seen once Claude takes the screen.

Same day, 17:05: his first own try was `bm tab gh_runners,` and it said "not
found". The comma came from my reply, where it followed the command in a
sentence. Lesson for whoever writes to him: a command goes alone in a code
block, with nothing after it. And `bm tab` and a plain `bm <name>` now read a
name with a trailing , . ; or : as the bookmark when the name as typed does not
exist, and say so ("'gh_runners,' read as 'gh_runners'"). Installed on the
Studio. Not committed, not on the MacBook.

Same day, 17:50: he typed `bm tab`, `bm tab list`, `bm tab ls` and got a usage
line and two errors. His words: "what hard is i am force to remember all my
names!" Built on that:
- `bm tab` with no name shows a menu of the bookmarks that are folders on this
  Mac, each with its tab number or "-". Enter goes there. `--claude` goes with
  the pick. Two columns, no preview pane.
- `bm tab ls` and `bm tab list` show the open tabs, as `bm tabs ls` does. They
  used to only point to it. `bm tabs list` works too. `save` and `restore`
  still only point: those act.
The menu was drawn for real on a throwaway tmux screen (31 rows, `gh_runners`
shown with "tab 14", typing narrowed it, Escape did nothing). Nobody has
pressed Enter in the real menu yet. Installed on the Studio. Not committed.

Same day, 18:47: the pick list is committed (`c28c6d5`) and on the MacBook. He
pressed Enter in the real menu and it worked ("that bm tab listoing works!").
Then he asked for two more things, built the same hour:
- The menu has a third column for a bookmark that has a tab: `claude idle`,
  `claude busy`, `claude` (runs, gave no word, as a session moved to the
  background does), `no claude` (a shell prompt), `runs vim`.
- After a pick, where no Claude runs and one could start (a shell prompt, or no
  tab yet), it asks y/n, here, before it switches tabs. Yes starts Claude named
  after the bookmark. No question when `--claude` was given, when Claude or
  another program has the tab, or when the name was typed by hand.
The first real menu had the Claude word at column 52. Too far sideways for a
narrow field. The columns are now packed to the longest name (column 28 on the
Studio) and a test holds that. Typing `no claude` or `idle` in the menu narrows
to those rows. The menu and both questions were drawn for real on a throwaway
tmux screen and cancelled with Ctrl-C. Nobody has answered y in the real one
yet. Installed on the Studio. Not committed, not on the MacBook.

Same day, about 19:40: he started Copilot in tab 8 and asked for two things.
Both built, and they replace the y/n above.
- DETECT. `BM_AI_TOOLS=(claude copilot opencode)` near the top of
  `bookmarks.zsh`. iTerm2 already gave the job name `copilot`; `bm` now knows
  it is an AI tool. The menu says `copilot`, a shell prompt says `no AI`,
  `bm tabs ls` ends "5 with a Claude session, 1 with copilot", and
  `bm tab NAME --claude` on a Copilot tab says so and does not fail. Only
  Claude reports idle and busy. opencode is installed on neither Mac, so that
  word has never met a real tab.
- A LIST OF THINGS TO START. After a pick where nothing runs, a second short
  list: first row "just go there", then the rows of HIS file,
  `~/.zsh/bookmarks-start.txt` (`label | command`, `{name}` = the bookmark's
  name, quoted). Written once with a claude and a copilot row, never written
  again. Its claude row is also what `--claude` runs, here and in
  `bm tabs TAG --claude`. Escape in the list stops everything, the switch too.
  `copilot --name` is from Copilot CLI's own `--help` (1.0.129); nobody has
  started one that way yet.
The file is not in the repo and the installer does not ship it: each Mac writes
its own on first use. Both lists were drawn for real on a throwaway tmux screen
and closed with Escape. Nobody has picked a start row in the real one yet.
Installed on the Studio. Not committed, not on the MacBook.

2026-12-24, early: "most works good so far", after his own run of the pick
list and the start list. Then: a tab opened for gh_platform, `bm melanoma` typed
in it, and the tab bar still said gh_platform. Built: a jump made with `bm`
(and `bm back`) names the tab this shell sits in after the bookmark it landed
on. A folder that is no bookmark gives its own last part.
- A tab with a title typed by hand is never touched. 13 of his 17 tabs have one.
- The lookup by tty took 517 ms with 17 tabs, so it runs behind the jump. The
  jump itself came back in 2 ms.
- The title escape codes were tried again and still move nothing.
- A plain `cd` does not rename. Only a jump made with `bm`.
- The tests stub `_bm_this_tty` to nothing in the shared prelude. Without that,
  a test run inside an iTerm2 tab would rename that tab after test bookmarks.
Run for real through the installed function: tab 17 took a throwaway name, then
`melanoma`; tab 4 (typed title `nexus`) did not change. My first real check
passed an empty tty and so proved nothing; the second one is the real one.
Nobody has typed a jump by hand with it yet. Installed on the Studio. Not
committed, not on the MacBook.

2026-12-24, later: he mixed up tab and tag ("the -now +now are tabs
nameing?"), then asked "how i see right now each of the tags to tabs?" and
"this need to be a lot more option to list what tags and what they point to
and how to reset them all that right?  i hope this nis not overkill". Built,
and kept to three forms on purpose:
- `bm tags`: every tag with its count, the bookmarks that carry it, and for
  each one its tab and what runs there. Untagged last. It gave counts only.
- `bm tags TAG`: one tag.
- `bm tags clear TAG`: lists who has it, asks, then takes that one tag off all
  of them. The bookmarks and their other tags stay.
A bookmark that is not a folder on this Mac is listed with where it is ("on
studio"); `mesh` said 2 in the old count and listed nothing. Outside iTerm2 the
list has no tab column. `_bm_tab_states` is new and shared: the pick list and
`bm tags` read what runs in a tab from the same place.
Real run: 73 lines, widest 45 columns, 1118 ms (the iTerm2 lookup is most of
it). `clear` was run for real only against a copy, with nobody to answer: it
cancelled and wrote nothing. Nobody has answered yes to a real one.
OPEN RISK, told to Mark, not fixed: `bm tags wf` lists, `bm tabs wf` opens five
tabs with no question. One letter apart.
Installed on the Studio. Not committed (nor is `+tag`/`-tag`), not on the
MacBook.

REVIEW, 2026-12-24, on his "ok this all clera and worded right and featues
rights and doc good?  i woukld think we list tags and tabs and bm all the same
right ?". Measured, nothing changed. The answer was no on two counts:
- The listings do not match. `bm tab` (pick list) and `bm tags` share one row
  shape and one helper: name, tab N, what runs; 45 columns. `bm tabs ls` says
  `zsh  -` where those say `no AI`, and splits `claude` and `idle` over two
  columns; 74 columns. `bm ls` is 111 characters wide (I first said 168: awk
  counted the bytes of the 56-character divider line): full `/Users/markhubers/`
  paths on the name's line, and no tab at all.
- The docs are behind. `bm help` is current. `terminal-config/docs/DAILY-USE/
  DIRECTORY-JUMPING.md` (what `th dirs` shows) was last changed 2026-09-20 and
  has nothing on `bm tab`, `bm tabs`, `--claude`, the start list, the tab name
  that follows a jump, or `+tag`. The startup favorites have four `bm` lines,
  none of them about tabs or tags. `TROUBLESHOOTING.md` still shows `bm go` in
  a dated example.
Also said: tab, tabs, tag, tags are four words one letter apart, and that is
the weakest part of the wording. Proposed, waiting on his word: one row shape
in all four listings, `bm ls` made narrow, the y/n before `bm tabs` opens
several tabs, then the doc and the favorites.

BUILT, 2026-12-24, on his "fix this up the command names if need and teh docs
and then have copilot review this with few AI". Not committed (no commit word).
- `bm tabs ls` uses the shared words now: one `runs` column that says
  `claude idle`, `copilot`, `no AI`, `runs vim`. New helper `_bm_runs_word`;
  `_bm_tab_states` calls it too, so the pick list, `bm tags` and `bm tabs ls`
  cannot drift apart.
- `bm ls` is two short lines a bookmark: the name with tags and use count,
  then the folder with `~` for home. The hint line is four short lines. Real
  list: 111 characters wide before, 58 after. `bm ls` still has no tab column:
  it stays a file read, and `bm tags` is the listing with tabs.
- `bm tabs TAG` lists what it will open and asks y/n when that is more than
  one tab. One tab, or `--dry`, is not asked. Answered no: nothing opens, rc 1.
- Names NOT changed. The guard makes the tab/tag slip harmless. The reviewers
  were asked about the names.
- Docs: `DIRECTORY-JUMPING.md` rewritten for tab, tabs, tag, tags, the start
  list and its file, the tab name that follows a jump. `TROUBLESHOOTING.md`
  names `bm tab` next to the old `bm go` example, and its clean-install steps
  now copy `~/.zsh/bookmarks.txt` (they named `~/.zsh-bookmarks`, a file that
  does not exist). Two `bm` lines added to the default favorites.
- FOUND: his banner reads his own `~/.zsh/my-favorites.txt` (2026-09-20), not
  the default in `favorites.zsh`, so the two new lines do not show for him.
  That file is his. Not touched.
- FOUND: the doc said the bookmark file "syncs between the Studio and the
  MacBook". Nothing in the three devtools repos copies it. The doc now says
  the file is per Mac.
- Still over 72 wide: `bm tabs ls` (75) and the `bm tabs TAG` list (77), both
  from long folder paths on the row.
- Checks: the three changed tests failed first (21/3), then 24/0. Five planted
  faults, each caught. Full suite 301 passed, 0 failed, 2 skipped. Installed
  on the Studio, 0 errors, shell loads clean.

COPILOT REVIEW, 2026-12-24. Two runs, mid tier. `copilot-ask -n 3` (names,
wording, listings, where it breaks, what is missing) and `copilot-review
--diff -n 2` (the uncommitted change; both quoted the receipt). Answers:
`~/.claude/data/tool-outputs/copilot/2026-12/20261224-115602-*`. Each finding
below was reproduced here against the repo copy in a scratch folder with a
fake iTerm2. NOTHING in the code is fixed yet: his word was review.
Reproduced, real:
1. `bm tag NAME` with nothing after it clears every tag, no question. One
   letter from `bm tab NAME`. Older than today's change.
2. `bm tag NAME now` (a forgotten `+`) replaces the whole list, no question.
   `bm tag NAME a b` keeps `a` and drops `b` with no word.
3. The pick list shows the LAST tab in a folder, `bm tags` shows the FIRST,
   `bm tab` goes to the first. Two tabs in one folder: pick list said
   `tab 2 runs vim`, `bm tags` said `tab 1 claude idle`. Cause: `(Ie)` in
   `_bm_tab_pick` is the last match.
4. Two shells on one bookmark lose a change. Forced overlap: start `grp`, B
   wrote `grp,b`, A then wrote `grp,a`. The lock covers the write, not the
   read before it. A jump rewrites the row too (the use count).
5. A tag holding `* ? [ \ #` can be added with `+` and not dropped with `-`.
   `bm tags clear 'a*b'` said it was off 1 bookmark and the file kept it.
6. `bm tags clear --all` lists every bookmark and reports the tag off all of
   them. The file did not change. False success.
7. `bm tags` inside iTerm2, when the tab query fails: no tab column, no
   error, rc 0.
8. `bm tag NAME gh,gh` stores the tag twice; `bm tags` lists the row twice.
9. `bm ls` prints `~-other/proj` for a folder next to home whose name starts
   with home's name.
10. Two bookmarks on one folder with one tag: `bm tabs TAG` opens two tabs
    in that folder.
11. iTerm2 answers with an empty list and no error: `bm tab NAME` opens a
    second tab. `bm tabs save` on a partial list replaces the saved file.
12. `bm tabs TAG` with one tab to open still opens it with no question (my
    guard is for more than one). `bm tabs save` asks nothing either.
13. A jump to a missing folder still adds one to the use count. Prune says
    "Removed N" without checking each delete.
14. Doc line 17 "Each command names the other": `bm tags <bookmark>` and
    `bm tag <tag>` do not. Doc line 39 "One folder, one tab" and line 97
    "never renamed" say more than the code holds to (the title check lets a
    rename through when its own lookup fails).
15. My new one-tab assertion checks only "no question". A planted opener
    that opens nothing was caught, but by the older skip test, not by it.
Fixed today (doc text only): "recently added" is "recently used"; prune's
line; "`bm ls` is always the full list".
Dropped, with reason: grok's "`bm tag NAME` only prints usage" (wrong, see
1); renaming to `bm label` / `bm group` / `bm open` (two of three said
rename, one said keep; his call); a name holding `$(...)` in a printed hint
(he names his own bookmarks); tty reuse renaming the wrong tab (a guess, not
measured by anyone).
Their ideas, none built: Copilot in save/restore; show a saved session that
is not running in the pick list; close the tabs of a tag; a list of sessions
waiting on him; copy the bookmark file to the other Mac; window number next
to the tab number; drop the right-hand preview pane in the `bm` menu.

FIXED AND RENAMED, 2026-12-24, later the same day. His words: "yes fix them
all up and do what right now as i not use most of the commands yet so i not
focre to relearn anyhting new yet so let do what righbt now for long term."
Asked two questions first. His answers: rename tag to label; build "sessions
waiting on me" and "no side preview pane"; about syncing the file he doubted
it can work because not every folder is on both Macs (answered, not built).
NOT committed: no commit word yet.
- NAMES. A tag is now a label. `bm label NAME` shows, `+a -b` adds and
  drops, `set a,b` replaces, `clear` drops all. `bm labels` lists,
  `bm labels clear L` takes one off all. `--label` on save. `bm tab` and
  `bm tabs` keep their names. The old words (`bm tag`, `bm untag`, `bm tags`,
  `--tag`) print the new word and write nothing. The file format did not
  change: field 5 is the same list.
- THE 15 FINDINGS. 1, 2: a bare name shows, a word with no sign is refused.
  3: first tab in a folder, in every listing. 4: read and write under one
  re-entrant lock (`_bm_locked`); a jump only adds to the count in place
  (`_bm_touch`), it no longer writes its old copy of the row. 5, 8: a label
  is letters, digits, `_ . -`; duplicates dropped; a label with a star put in
  by hand can be dropped. 6: a word starting with a dash is not a label; the
  clear is one write of the file and is checked. 7, 11: an empty answer from
  iTerm2 is no answer; `bm labels` says so; `bm tab` opens nothing;
  `bm tabs save` keeps the save before it as `.prev` and says when sessions
  dropped. 9: `~` only for the home folder itself. 10: two bookmarks on one
  folder, one tab. 12: left as is (one tab opens with no question; the
  rename took away the one-letter slip). 13: a jump counts only when it had
  somewhere to go; prune is one checked write. 14: doc lines corrected. 15:
  the assertion now checks that exactly one tab opened.
- ALSO: the tab rename after a jump does not happen when the typed title
  cannot be read, and a second jump stops the first jump's rename.
  `bm tabs restore --dr` and `bm tabs save --dry` are refused.
  `bm tab a b` is refused.
- NEW: `bm waiting` lists the tabs whose Claude session is not busy.
- MENU: plain `bm` is one narrow column, the folder on two lines under the
  list. The right-hand pane (files and git state) is gone.
- TESTS CHANGED BECAUSE THE REQUIREMENT CHANGED, not to make them pass: every
  tag word became a label word; the menu row format; the `bm tabs L --dry`
  row is two lines.
- NOT TESTABLE HERE, said plainly: the AppleScript inside the tab rename (the
  fake osascript runs no AppleScript), and a real race between two shells on
  the lock (the test forces the overlap at one point, the read before the
  write).
- FAVORITES. The startup list is called Favorites (`fav`, `favedit`). It reads
  `~/.zsh/my-favorites.txt`, not the template. Both now have a section
  `BOOKMARKS & TABS` (`fav bookmarks`). His file was backed up next to it as
  `my-favorites.txt.before-labels-2026-12-24`.
- NOT BUILT: sync of the file to the other Mac, Copilot in save/restore,
  close a label's tabs, saved sessions in the pick list, window number next
  to the tab number (only `bm waiting` says the window, when there are two).

STUDY, 2026-12-26. NOTHING BUILT. His ask: can an other-Mac bookmark be
jumped to and used, should other Macs be in the default list, how does `bm`
compare to tools on GitHub, what do our chats say is missing. Two research
agents read about 90 repos (clones in the job's tmp folder,
`gh-study/bookmarks` and `gh-study/sessions`; they go when the job is
deleted). I read 6 of their citations and measured 4 things myself.
- TODAY: `bm NAME` for an other-Mac row already ssh's there. `bm tab NAME`
  does not ("not a folder on this Mac"). No switch hides other Macs. The
  Studio file has 0 rows under OTHER MACS, because nothing shares the file.
- ALONE: no tool read keeps per-Mac bookmarks; one (gogo, 2015) jumps to
  another host. None found does "go to this project's existing tab, with AI
  state in the pick list" without tmux (closest: claudectl, iTerm2 Cockpit,
  cctabs).
- BEHIND, the ones that matter: (1) iTerm2 3.7 has Session Status: the AI
  CLIs report working / waiting / done themselves (OSC 7501) and `it2` can
  list it; `it2` is on the Studio, NOT run against the live iTerm2 (may raise
  a dialog). (2) jump to the next session that waits. (3) a bookmark as a
  path in any command (`~name`, zsh named directories; measured: works, 36
  of 36 of his names qualify, and the prompt then shows `~name/...`).
  (4) `bm NAME/sub`. (5) a note per bookmark. (6) sync: RULED OUT by Mark
  the same day ("bm should never be tasks to sync"). Not a gap. Not built.
- MEASURED: `claude agents --json` gives `state` (blocked / done / working)
  only for background sessions; the 4 tab sessions had only idle / busy. One
  background session was `blocked` and `bm waiting` does not list it (no
  tab). A save through `bm` replaces a symlinked bookmark file with a plain
  file (the link is gone, the link's target stays empty), so sync by symlink
  breaks. `bm` rewrites the file on every jump (use count), so any file sync
  conflicts daily: the count has to leave the file before any sync.
- FROM HIS CHATS: "what session is this?" (12-23), "what is this session and
  folder we in" (12-08), a description per bookmark (12-24, GHE), "make our
  bm tool bookmark all those new folder" (12-22), bookmarks do not follow a
  renamed folder (12-22).
- STALE, to fix at the next build: the comment at the remote jump says the
  file is "synced"; the comment and help line that give Claude's words as
  busy / idle leave out "waiting".
- MY ORDER, not yet his: other-Mac list (this Mac only by default, one count
  line, `bm ls @mbp` read live over ssh, `bm tab` and `--claude` to the other
  Mac); blocked background sessions in `bm waiting` plus `bm next`; note per
  bookmark plus `bm here`; `~name` and `bm NAME/sub`; test `it2`;
  `bm tabs close LABEL`.

IT2 MEASURED, 2026-12-26, read-only, on the Studio (iTerm2 3.7.10). His word:
"see what it2 can do for us in bm", then options to pick from. NOTHING BUILT.
His rule the same day: "bm should never be tasks to sync folders aor files as
that not what a bookmark thing is!" (saved to memory; no `bm sync`, ever).
- `it2 session list --format '\(session.tty)|\(session.jobName)|\(session.status)|\(session.path)'`
  plus `it2 tab list --json`: 93 ms for 15 tabs, rc 0, no error, run from a
  shell that is not in iTerm2. `bm`'s AppleScript tab walk: 700 ms. Folders
  agreed on 15 of 15 tabs.
- Status words seen: Claude tabs `done`, `working`, `idle`; the Copilot tab
  `idle`; shell tabs empty. Claude's own list calls `idle` what it2 calls
  `done`. it2 had a status for 6 Claude tabs, `bm` matched 4 by process (the
  other two are tabs attached to a background session).
- `it2 session get-status --session ID` gives a `detail` line per Claude tab:
  one sentence, written by Claude, on where that session stands (53 to 59
  characters on the 5 that had one). iTerm2's own Claude hook is NOT
  installed (0 lines in settings.json), so this comes from Claude itself.
- `it2 session read --session ID` returned a tab's screen (50 lines) without
  going to it. `it2 tab list` has each tab's position (index) and window.
- NOT tested: `it2 session focus` (it would move his view), the MacBook
  (ssh timed out), a tab inside tmux (the docs say Claude sends no status
  there).

BUILT, 2026-12-26, the 9 things Mark checked off. INSTALLED on the Studio.
NOT committed (no commit word). NOT on the MacBook (it did not answer ssh).
- His picks: it2 to read tabs; Claude's one-line note; `bm next`; `bm peek`;
  this Mac only by default; `bm ls @mbp` read live; note per bookmark and
  `bm here`; `~name` and `bm NAME/sub`; bookmark a folder tree.
  NOT picked, not built: `bm tab NAME` to the other Mac, start Claude over
  there, `bm tabs close LABEL`.
- it2: `_bm_it2_read` asks `it2 tab list --json` and `it2 session list
  --json --format ...`, jq joins them. `BM_IT2=` (empty) turns it off; the
  AppleScript walk is the fallback. The test prelude sets it empty so no
  test ever asks the real iTerm2. Measured, best of 3, 15 tabs:
  `bm tabs ls` 890 -> 367 ms, `bm waiting` 833 -> 297, `bm labels` 910 -> 387.
- States are iTerm2's words now (working, waiting, done, idle, error), for
  Claude and Copilot. Without it2: Claude's own busy / idle, as before.
  `bm waiting` lists waiting, error, done, idle in that order, with Claude's
  line under the row, wrapped at 60. `bm next` goes to waiting / error /
  done only, and round on a second call (`~/.zsh/bookmark_next.txt`).
- The note is a SEVENTH field of the row, written only when there is one.
  Every whole-row write goes through `_bm_row` / `_bm_row_with`. 60
  characters at most, no bar, no control character.
- `bm ls` hides rows for another Mac (one count line, `--all` lists them).
  The `bm` menu still lists them: not asked, left as it was. `bm ls @mbp`
  runs `ssh -o BatchMode=yes -o ConnectTimeout=5 macbook 'cat
  ~/.zsh/bookmarks.txt'` and only shows it. Nothing is kept.
- `~name`: 31 names made on the Studio, from 36 rows (the rest are remote
  hosts). Check before each
  prompt 0.03 ms; a re-read of the names 4.5 ms. The prompt shows `~name`.
- Tests changed because the requirement changed: the list test (other Macs
  now need `--all`), two more that looked for OTHER MACS or saved a bookmark
  called "here" (`bm here` is a command now), and "No Claude session" is
  "No AI session". 8 new test blocks. Bookmark tests 34 of 34, whole suite
  311 passed, 0 failed, 2 skipped. Planted faults: 42 of 42 caught.
- REAL RUNS (read-only): `bm tabs ls`, `bm waiting`, `bm labels`, `bm ls`,
  `bm here`, `bm peek`, `bm ls @mbp` (the MacBook did not answer: it said so
  after 5 s, rc 1). His bookmark file checksum did not change.
- NOT RUN FOR REAL: `bm next` (it moves his view), `bm tree` and `bm note`
  (they write his file), `bm ls @mbp` with an answer, it2 on the MacBook, a
  tab inside tmux, two windows. it2 has no timeout of its own.
- `~/.zsh/my-favorites.txt` got the new rows; the copy before is
  `my-favorites.txt.before-it2-2026-12-26`.
- TAB FIX, same day. Mark: "it be nice to make like bm wait<tab> to work".
  It did not: `_bm_completion` returned what its LAST list returned, so a
  command word was offered and then reported as "nothing found" (no
  bookmark starts with `wait`). fzf-tab goes by the return value. Names
  completed, command words did not, and no test pressed TAB on a command
  word. Now it returns 0 when any list had a match. Checked in a pseudo
  terminal with his own config: `bm wait` -> `bm waiting`, `bm ne` ->
  `bm next`, `bm pee` -> `bm peek`, `bm tabs sa` -> `bm tabs save`. New
  test (it failed before the fix): 35 of 35, whole suite 312 / 0 / 2.
  Installed on the Studio.
- NOTES, same day, on his word ("do those notes for the main gh things"):
  16 `gh_*` bookmarks on the Studio got a note, set with `bm note`, words
  from the title line of each folder's CLAUDE.md (4 shortened to fit 60).
  Backup: `~/.zsh/bookmarks.txt.before-notes-2026-12-26`. Fields 1-6 of all
  36 rows checked the same after. `gh-broker` and `ghe-runners` got none
  (their title is the repo name). The MacBook has none of them.
- `bm labels` shows the note under its row, as `bm ls` does (his word: "do
  the labels if that right thing to do"). Test extended, red first.
- AI REVIEW, same day. His ask: "what doea otehrs AI bodies think of all
  this now the good the bad new ideas". Copilot, mid tier, 2 models (GPT
  and Grok), two runs: `copilot-review --diff` on the uncommitted change
  (2 of 2 quoted the read receipt) and `copilot-ask` for an opinion.
  Every finding below was checked against the code before it was used.
  FIXED, in today's new code, each with a check that failed first, and 10
  of 10 caught when the fix was undone in a scratch copy:
  a tab character in Claude's note moved the folder field (bm tab then
  opened a second tab); a control character in a folder name from it2 was
  kept (a line break made a row of its own); an it2 that failed after it
  printed was believed (pipe); `bm note X 'clear '` stored the note
  "clear"; `bm next --dry` switched tabs; a failed write of the next-file
  printed a raw error and said nothing; a folder named like the next-file
  was read as one; two saves of the same size in one second left a stale
  `~name` in other tabs (time and size only); a `~name` another tool had
  re-pointed was taken away; `bm tree` could bookmark a folder another
  shell bookmarked while the question waited.
  DOC FIXED: `bm next` and idle without it2, "sleeps" -> "does not
  answer", the REMOTE HOSTS sample line, `bm tree` and `_`, the `bm ace`
  example, a remote jump is counted when ssh starts.
  OLDER CODE, FIXED on his word ("yes fix those and test it"): `bm rm`,
  `bm rename`, `bm code` are refused with the real command and can never
  be a bookmark's name (`bm rm .` had saved one called `rm`); `bm tabs`
  refuses a second label (it took the last); `bm prune` looks again after
  the yes and removes a row only when name AND folder are still the ones
  listed, and counts what it removed in the file.
  BUILT on the same word: `bm undo`. Every write goes through
  `_bm_rewrite_now`; before one that changes more than a use count and its
  time, the list is copied to `~/.zsh/bookmarks.txt.undo`
  (`_bm_keep_for_undo`, 0.47 ms a write, measured, 36 rows). `bm undo`
  shows what goes back, asks, checks under the lock that the copy is still
  the one shown, restores it with the use counts of now, and the list as
  it was becomes the copy (so a second `bm undo` is a redo). `bm edit`
  keeps a copy too. One step, no history.
  New test block, red first; 12 of 12 planted faults caught (one needed a
  tighter check: an undone edit must leave every other row as it was).
  Bookmark tests 36 of 36, whole suite 313 / 0 / 2. Installed on the
  Studio. Real `bm undo` there: "Nothing to undo" (no change kept yet).
  STILL NOT FIXED: `bm edit` is outside the lock (bm undo now covers a
  bad edit); with it2 off, a Copilot-only setup makes `bm waiting` say
  "No AI session"; `bm peek` lines are not cut to 70 (129 measured).
  DROPPED: "the lock is skipped when zsystem is missing" (line 129 loads
  it, checked: there); `bm a/Users/x` with bookmarks `a` and `a/Users`
  (needs a bookmark on `/` and a name with a slash; his 36 have neither);
  `bm ls @mbp <TAB>` (no list to offer: the other Mac's labels are not
  known here).
  THEIR IDEAS, none built: `bm undo` (both models), `bm find WORD`,
  `bm tab NAME --dry`, a pick list when several tabs sit in one folder,
  unknown state shown as unknown, `bm back` twice. Both would cut
  `bm stats` and `bm tabs save/restore`, and fold `bmrm`, `bmrename`,
  `bmcode` under `bm`.
  After the fixes: bookmark tests 35 of 35, whole suite 312 / 0 / 2,
  installed on the Studio, real `bm tabs ls` / `bm waiting` / `bm labels`
  rc 0, his bookmark file unchanged.
- TRIM STUDY, same day. His ask: "see what can be trim if needed and
  tighting if anything". MEASURED on the Studio:
  bookmarks.zsh 3,517 lines, 105 functions, none unused (each is named
  somewhere else). His shell history (2,885 lines): 134 bm lines. 54 the
  menu, 51 a jump or a save, 12 `bm tab`, 7 `bm list`, 6 `bm go` (the old
  word), 2 bmrename, 1 each bmrm, `bm waiting`, `bm tabs ls`, `bm tabs`,
  `bm help`. NEVER typed: stats, check, prune, edit, scope, back, label,
  labels, tabs save, tabs restore, bmcode, bml, and the aliases
  bookmarks, bookmark, bmlist, bmhelp.
  Output lengths: `bm ls` 113 lines (24 of them the tips and a block of
  10 zoxide folders at the end), `bm labels` 105 (37 rows for 21
  labelled bookmarks: one with two labels is listed twice, note and all),
  `bm help` 113, `bm check` 41, `bm stats` 20.
  TIGHTENED, no command removed: the 37-line command list in the file's
  top comment is gone (it was missing six commands; the help text is the
  one list now) and its format and list notes are right again; the help
  line for REMOTE HOSTS says what the list says; `bm waiting` no longer
  says "No AI session runs in a tab" when a tool runs with no state
  known (it counts them and points at `bm tabs ls`). For that one an
  OLDER TEST'S SETUP CHANGED: its "no AI session" case had three tabs
  running `claude` with Claude's list emptied; the tabs are at a shell
  prompt now and the check is the same. Bookmark tests 36 of 36, suite
  313 / 0 / 2, the fix caught when undone. Installed on the Studio.
  PUT TO MARK as a check list. HE PICKED: short `bm help`, compact
  `bm labels`, cut the four aliases, cut `bm stats`. NOT picked, so
  left alone: the zoxide block under `bm ls`, `bm tabs save/restore`.
  BUILT: `bm help` is 24 lines (the daily commands) and `bm help all`
  is the 113-line one. `bm labels` with no label is each label, a
  count and the names: 36 lines on his list, was 105, and it does not
  ask iTerm2. `bm labels <label>` is as before; `bm labels --all` is
  the old full list. `bm stats` says it is gone and points at `bm ls`;
  the word stays reserved. The aliases bookmarks, bookmark, bmlist,
  bmhelp and the function bmstats are gone, and a tab that reloads the
  file drops them (an alias of the same name with another value is
  left alone). TESTS CHANGED because the requirement changed: the
  label-listing checks now ask for `--all`, new checks for the short
  list, one new block for the help sizes, stats and the aliases. One
  check of mine was too weak (an unknown option passed as "no such
  label") and was tightened after a planted fault slipped. The edit
  tool also joined two completion words into one when I removed the
  stats entry; the TAB test caught it. Planted faults: 9 of 9 caught
  after that. Bookmark tests 37 of 37, suite 314 / 0 / 2. Installed on
  the Studio. The FILE DID NOT GET SMALLER: 3,566 lines, up from
  3,517. The trim is in what he reads on screen, not in the code.
- DRY STUDY, 2026-12-27. His ask: "can we make this code more DRY or
  cleanup? should we as 3,550+ is a lot of code for something like this?"
  MEASURED: of 3,566 lines, 834 are comments, 210 blank, 125 help text,
  2,397 code (272 of those print a message). Lines that are an exact
  second copy of a run of 3 or more lines elsewhere: 51. So the size is
  not copy and paste. It is what the tool does, plus comments.
  CHANGED, two places where a copy had a cost: (1) `_bm_tab_facts`, one
  function that says what is in each tab (window, tab, tty, tool,
  state, the words shown, note, folder). `bm tabs ls`, `bm waiting`,
  `bm next`, `bm labels` and the pick list read it. Before, three
  functions walked the tabs with their own rule; that is how
  `bm waiting` came to say "No AI session" on 12-26. `_bm_tab_states`
  is gone. (2) `_bm_print_row`, one printer for a row of `bm ls` and of
  `bm ls @mac`.
  HOW IT WAS CHECKED: a fixed snapshot of the 16 live tabs plus a
  made-up set (two windows, a bar in a folder name, a state left on a
  shell tab, a tool with no state), 43 outputs recorded before, the
  same bytes after. Planted faults: 15 of 22 caught at first. The 7
  slips were gaps in the tests from before the change (two windows, a
  folder with a bar, a note with no state, a Claude session in a tab
  whose job is not called claude, "(all Macs)" in the other Mac's
  list). Checks added for them; they pass on the old code too; then
  22 of 22. Suite 314 / 0 / 2. Installed on the Studio.
  WHAT IT BOUGHT: 18 code lines (2,522 to 2,504 with help text), the
  file 3,566 to 3,560. `bm tabs ls` 345 to 266 ms on 16 tabs.
  NOT TOUCHED: the five AppleScript blocks (two share a shape, but a
  change there can only be checked by switching his real tabs).
  PUT TO MARK, not done: split the file into parts, trim the comments,
  cut more commands.
- 2026-12-28, Mark: "get all that done and commited and sync to my
  macbook". The MacBook answered ssh again. Its 10 bookmark names were
  checked against bm's command words: none clashes. `CLAUDE.md` named a
  guide at `~/hubers-docs/tools/CLAUDE-MD-GUIDE.md` that is not on disk;
  it is at `~/hubers-docs/ai/claude-md-guide.md`, and the line says so
  now. Left out of the commit, not bm work: `bin/aws-hubers`, three
  `bin/whisper-*`, `reports/cursor-reviews/`, `reports/history/`.
  NOT RUN FOR REAL YET, his to try: `bm next`, `bm tree`, `bm prune`,
  `bm undo` with something to undo, two iTerm2 windows.
- BANNER, same day, found while installing on the MacBook: (1) the row
  `bm help | All of it, with examples` was no longer true after the help
  split. It is now `bm help | The everyday ones, one screen` and
  `bm help all | Every command, examples`, in the template and in the
  Studio's `my-favorites.txt` (copy kept as
  `my-favorites.txt.before-help-2026-12-28`). `bmcode` left the banner
  to make room; the command is still there. (2) The installer adds a
  section the banner file lacks, by its heading, at the END. On the
  MacBook that put BOOKMARKS & TABS last and left five older bm rows in
  NAVIGATION (the word "tag"). Its two sections were set to the
  Studio's, in the Studio's place, with a one-time script; a copy of
  its file from before is next to it (`.before-bm-2026-12-28`).
  KNOWN LIMIT of the installer, not changed: it never updates a section
  that is already in a banner file, so a changed row in the template
  does not reach a Mac that has that section.
- DONE 2026-12-28: the MacBook's names were checked against the new command words
  (next, peek, note, here, tree); the Studio's 36 have none of them.

Same day, about 20:10: GHE sent two asks for `bm`. NOT built. Mark's yes was
said in the GHE session, to GHE's three-part proposal, and he has not said it
here. His words there, read from that transcript: "can we somehow make some
decs for each of the main GH things and session and grouping what goes in what
that i can someow ref easy in many of the sessions or we add that to bm?"
- ASK 1: a one-line description per bookmark, shown in a listing. The gh text
  lives in `~/hubers_ai_tasks/alvaria/github/GH-AREAS.md`. My view: `bm` keeps
  its own short label (a seventh field) and never reads a work page; show it
  in the `bm tab` pick list and in `bm ls TAG`, under or in place of the path,
  not as more width on one line. A label can drift from the page. That is the
  price, and it should be said.
- ASK 2: add or drop ONE tag: `bm tag NAME +now`, `bm tag NAME -now`. Today
  `bm tag` replaces the whole list. Small, and no change to the file format.
  BUILT 2026-12-24 on Mark's "yes commit and then build the tag change", after
  the work above was committed as `2750e6e` (pushed, on the MacBook). Several
  signs on one line work, and a comma list after one sign (`+a,b -c`). A line
  that mixes a sign with a plain list is refused and nothing is written. A tag
  it already has, or does not have, is said and is not a failure. The old form
  still replaces the list and now says what was there ("was: gh,runners"):
  one forgotten + would otherwise lose the old tags unseen. Run for real
  against a copy of his file; his own file was not touched. Installed on the
  Studio. Not committed, not on the MacBook. ASK 1 is still not built.
GHE also retagged the 16 gh bookmarks with `bm tag` (gh plus one of wf,
runners, admin, people). Checked from here: 36 lines, all six fields, `bm ls
gh` 16 rows, `bmcheck` 0 broken, 0 malformed. The MacBook's file does not have
these tags; the two files are not synced by anything.

Ideas he asked for, none built: sessions that wait on him first in the menu;
background sessions with no tab shown and joined from the menu; the Studio's
sessions in the MacBook's menu.

Mark runs these. Nobody else can. They open and select real iTerm2 tabs.
- [ ] MARK: one tab the new way: `bm tab gh_runners --claude` (or without
      `--claude` for a tab with no Claude in it). Proves the plain
      `create tab`, the "this is a NEW tab" line, and Claude starting. (The first line
      given to him was `bm tag gh_runners gh,now && bm tabs now --claude`. His
      answer, 11:57: "how in world i know to do all that?" He is right.)
- [ ] MARK: the rest: `bm tabs gh --claude`. It skips a folder that has a tab.
      This is also the first proof of Claude starting in a tab.
- [ ] MARK: `bm tab gh_broker` as a jump to a tab that is already open.
- [ ] MARK: `bm tabs save` with the sessions up, then `bm tabs restore` on one tab
      after he exits Claude in it.

Mine.
- [ ] The name `bm` gives a new tab does not show. Read 2026-12-23 12:05, no tab
      opened: iTerm2 has two different things. The tab bar shows the TAB title
      ("nexus", "jenks", "dev-tools", set by Mark by hand). `bm` sets the SESSION
      name. Every one of the 13 open tabs reports session name "Shell", also the
      ones with a title, so "Shell" was never proof the name failed. In iTerm2's
      scripting dictionary (3.7.10) the tab `title` is read-only, so AppleScript
      cannot set it. Not known yet: what the tab bar showed on his 08:13 tab, and
      whether a title escape code typed into the tab sets it. Needs one real tab.
      MEASURED on the real tab of 16:40 (tab 14, ttys001): the bar says "Shell".
      `bm`'s name DID land: iTerm2's variable `session.autoName` is
      `gh_runners`. The bar shows `tab.title`, which is `tab.titleOverride`
      when Mark typed a title (his gh_wf_core tab has it) and else
      `session.name`, and `session.name` is "Shell" on every tab because both
      profiles have "Title Components" 0, nothing ticked. Tried on that tab and
      none moved the bar: title codes OSC 0, 1 and 2 written to its tty,
      AppleScript `set name` again, and `set variable named
      "tab.titleOverride"` (refused: "Only user variables may be set").
      So `bm` cannot fix this. The likely fix is one iTerm2 setting, Mark's to
      make: Settings, Profiles, General, Title, tick "Session Name". NOT tried:
      it changes his profile. If it works, a tab with no hand-typed title shows
      its name, and a hand-typed title still wins.
- [ ] `bm tabs ls` can miss a Claude session. Seen once: tab 15 runs `claude`
      and `claude agents --json` has no row for its pid, because the chat moved
      to the background (`/bg` or left arrow on an empty prompt). The tab's record
      `~/.claude/sessions/<pid>.json` then has `parkedJobId`, the `id` of the
      background row, and that row has a NEW session id. So `bm tabs save` keeps
      the old id and `restore` would bring back the chat from before the move.
      One sighting, on a file layout that is in no doc. Needs a second before
      any code is built on it.
- [ ] `bm` saves the wrong folder when CDPATH is set (GHE ran it in a scratch
      folder). Mark's shells set no CDPATH. Fixed in the working copy
      2026-12-23 with a test that failed first. Installed on the Studio with
      `bm tab NAME --claude` the same day. Not committed, not on the MacBook.
      Trap for the next person: the one-line fix `${target:a}` is wrong. It
      stores the path with symlinks resolved (`/private/var/...` when the user
      is in `/var/...`). The fix puts `$PWD` in front by hand, then `:a`. The
      test pins it, and catches the bare `:a` when it is planted in a copy.
- [ ] `bm tab` takes about 0.8 s with 13 tabs open (GHE's number; it was 1.9 s).
- [ ] A timer for `bm tabs save`. Not built. By Mark's rule it is a job under
      `~/.claude/scheduled/`.
- [ ] GHE's planted-break list for the bookmark tests lives in a temp folder a
      reboot clears. A copy is in this session's temp folder. Decide with Mark
      whether it gets a home in `tests/`.

Mark decides.
- [x] (2026-12-23) `bm tab NAME --claude`: one folder, one tab, with Claude.
      Built on his "yes build bm tab NAME --claude". No tab in the folder: a
      new tab with Claude. A tab at a shell prompt: go there and type the
      start. Claude already runs there: go there, type nothing. Anything else
      runs there: go there, type nothing, say so. Installed on the Studio.
      Not committed, not on the MacBook. Not run against a real tab.
- [ ] The Claude session does not keep the bookmark's name. `bm` passes
      `claude --name <bookmark>` and Claude takes it. Then the Caliber brief
      hook (`~/.claude/hooks/caliber-brief.py`, "Session title = project")
      renames the session to the project on its first prompt. Measured
      2026-12-23 with one throwaway session: `zz-bm-nametest` before the first
      prompt, `DEVTOOLS` after, `nameSource` peer then hook. From the hook's
      own map, a Claude in every one of the 16 `gh` bookmark folders is named
      `GHE`. The fix is in the hook, which is the ACE project's, not this
      one: keep a name that was given, set the project only when none was.
      Mark, same day: yes, change it, work with the main Claude session, and
      "all the gh things are GH and the sub-subject too". Read the same day:
      only that hook writes a session title and nothing reads one; the chat DB
      labels a session by the folder it started in, and the rules load by the
      project key from the folder. So the title looks like display only.
      Asked CLAUDE-HOME (owns the hook) and GHE (knows the gh layout). The hook
      file is `~/git/mhubers/ace2/caliber/spikes/hooks/caliber-brief.py`. Not
      edited from here.
      Both answered the same day. They agree: the title is display and the
      address for messages between sessions, nothing else reads it; name a
      session after its bookmark, which is its folder; the project key stays
      `GHE` so the work rules keep loading by folder. CLAUDE-HOME will make the
      hook change in its own session on Mark's word (he may have to type
      `caliber self caliber` there first). Nothing for `bm` to change unless he
      picks the env-var route.
      BUILT the same day by CLAUDE-HOME on Mark's word to it ("yes build the
      session-name rule first"): a given name stays; with none, the project key
      at a listed folder and the start folder's own name below one. Not
      committed in ace2 yet. Live check run from here with throwaway `--bg`
      sessions: `--name zz-bm-nametest` in the top folder stayed (it became
      DEVTOOLS before the change), a name in a sub-folder stayed, and no name in
      `tests/` became `tests`. NOT measured: an interactive `claude --name`,
      which is what `bm` types into a tab. His first `bm tab NAME --claude` is
      that proof: read `~/.claude/sessions/<pid>.json` for the tab's pid after
      its first prompt and tell CLAUDE-HOME.
      Still open, Mark's call, CLAUDE-HOME's fix: group GH in the chat DB at
      search time (8 folder labels hold GH work today).
- [x] (2026-12-23, fixed in `hubers-devtools-remote/bin/rclaude`: a background
      row with no chat file is left out. From the MacBook: 8 rows with the check
      disabled, 7 with it, the spare still alive.)
      `rclaude <host> -j` listed a background row that never got a prompt as
      a session to join. Seen 2026-12-23: two `claude bg-spare` rows made by the
      background supervisor (state blocked, job file intent empty, detail
      "(idle — send a prompt to start)"), both with folder `gh_wf_core` though
      nothing was started there. One carried the name of a test session of
      mine. So `cwd` on a background row does not say where the work is. Fix in
      `hubers-devtools-remote/bin/rclaude`: leave such a row out. Not built.
      A guess of mine that did not hold: that a message sent to the session in
      that folder makes the job record. Two jobs sat next to two sends, but a
      third send made none, and over a dozen other sends that day made none.
      GHE's lead is better and unchecked: a spare is replaced the moment one is
      used up (shown for 15:23), so look for what used a spare at 11:09:40.
- [ ] Two bookmarks start with gh and point at CODE repos, not task folders:
      `gh-broker` (scrm-core-gh-broker) and `ghe-runners` (scrm-core-gh-runners).
      `bm tab gh-broker --claude` would start a session in a code repo, one
      character off `gh_broker`. GHE says Mark has an open item to rename them.
- [ ] The `Co-Authored-By` line. The six commits of 2026-12-23 have it, the
      ones before that day have none. Keep, or stop adding it.
- [ ] Split `bookmarks.zsh` into a store-and-jump file and a tabs file.
- [ ] `bm` opening into tmux, if he still wants it. tmux is opt-in since
      2026-12-23, so this is a new question and not the old plan.

Closed, so nobody reopens them: one function for `_bm_f` and `_bm_tab_f` (no;
`_bm_tab_f` keeps a `|` that is inside a folder name), and a cached host name
(no; after the one-pass list a command asks 3 times, and a cache can go stale).

---

## 2026-09-21/22 - awsid design review (5 reviewers), and the SCRM access-roles plan

Session c978c73d, 2h 56m, save point #1. Ran alongside the session that wrote the 09-22 entry below; that one committed the awsid `-ro` fix and installed on the work Mac.

### Design review: "world-class? rewrite in Go? or keep?"
Same files to Rondo (Gemini, GPT, Grok), Cursor (Opus) and Copilot (GPT), design questions only. Reports: `reports/cursor-reviews/review-20260921-144746.md`, `~/.claude/data/tool-outputs/copilot/2026-09/20260921-144746-hubers-devtools-system-.md`, Rondo inline.

| Reviewer | Rewrite? | Score | Gap they put first |
|---|---|---|---|
| GPT | Go core + shim, 1,200-1,700 lines, 8-12 days | 6.5 | credential isolation; a rewrite is for maintainability, "not stronger enforcement" |
| Gemini | Go core, ~600 lines, 2-3 days | 7 | AI-scoped `AWS_CONFIG_FILE`; static keys to Keychain |
| Grok | keep shell | 8 | per-call temp creds, audit log (shallow: called aws-vault irrelevant with 30 static keys stated) |
| Cursor | **Python core** + 8-line shim, 500-700 lines, 1.5-3 days | 7 | isolation = two env vars: `AWS_CONFIG_FILE` to an ro-only file AND `AWS_SHARED_CREDENTIALS_FILE=/dev/null`; corrected my premise: the core should print the resolved profile, the shim assigns after a `case` glob, no `export` text, no eval |
| Copilot | Go core + shim | 6 | two competing binders (`awsuse` still exports before verifying); role verified by name category, not exact role |

All five put **credential isolation** first and the language question second. Claude's recommendation, recorded here and owed to Mark: do not rewrite now. Build the isolation (`awsid mint` + AI-only config/credentials files + the guard installed) first; that is what changes the security story. If a refactor comes, Cursor's C (Python core, since the guard and the SSO client are already Python) is the one that pays; Go buys startup time nobody can perceive here.

### SCRM access roles (the isolation, started)
- Mark's idea: mint one-hour read-only credentials for the AI from his admin access, like the GitHub broker's scoped tokens. In AWS that is a session policy or, cleaner, roles assumed from one hub key. Static-key accounts can do `get-federation-token --policy` with no new role; SSO accounts cannot (their roles trust only Identity Center), so roles it is.
- Inventory (read-only, all recorded with output): 4 static-key profiles were 2 keys (`0188_hubers` = `work-aws-scrm`; `606721501982_hubers` = `work-aws-vox`), scrm-it key Aug 2026, vox key May 2025. `scrm-readonly-ops` exists in both, trusts Mark only. `scrm_admin` trusts the account root. Hub user carries AdministratorAccess directly.
- Task record created: `~/hubers_ai_tasks/alvaria/aws/aws_access_roles/` (CLAUDE.md, SESSION-LOG.md with real output, findings.md, `iam/trust-scrm-it.json`, `iam/trust-vox.json`, `iam/commands.md`). Three rows in `alvaria/TODO.md`.
- Decisions, Mark's: names `scrm-aws-access-ro` / `-rw`, presented as the SCRM team's roles (`team=scrm` tags, no person, no `ai-`); **plain `aws iam` commands, not CloudFormation and not Terraform** (a template was drafted, validated, then deleted the same day); `rw` = AdministratorAccess; 1 hour max; vox trusts the scrm-it hub user cross-account so the vox key can retire; old roles and keys stay until the new ones have been used; the AI never assumes `rw`.
- Trust policies: JSON checked, IAM Access Analyzer 0 findings. Per the parallel session's record (not re-verified here): roles now exist in both accounts, profiles set, `awsid check` green on all four rows on both Macs.

### What's Next
- [x] (built in 6f6007b; ticked 2026-12-21) `awsid mint <handle>`: assume `scrm-aws-access-ro` for 1 h, write to an AI-only credentials file; Claude Code gets `AWS_CONFIG_FILE` + `AWS_SHARED_CREDENTIALS_FILE=/dev/null`.
- [ ] Install the guard hook (needs Mark's Caliber unlock of `~/.claude/hooks/`).
- [ ] Names for the 8 unnamed SSO accounts (`awsid sso` prints the lines).
- [ ] Later, one-way: strip AdministratorAccess off the hub user, retire the vox key.
- [ ] Reviewers' smaller points still open: `awsuse` as a second binder (deprecate or route through awsid), exact-role verification per handle, `--json` output, audit line per bind.

---

## 2026-09-22 - awsid reads `-ro` role names; installer ships the private handles dir

### What We Did
- Mark's new roles are `scrm-aws-access-ro` / `-rw` in scrm-it and vox, assumed from the one hub user through profiles `scrm-ro`, `scrm-rw`, `vox-ro`, `vox-rw` (record: `~/hubers_ai_tasks/alvaria/aws/aws_access_roles/`). The first `awsid check` on the new handles FAILED both `ro` rows: `_awsid_role_is_ro` knew ReadOnly and ViewOnly, not a `-ro` suffix. Now a trailing `-ro` / `_ro` counts; `-rw`, `-role`, `-pro` do not. Five new assertions in `14-aws-identity.sh`, both shells.
- `INSTALL.sh` now creates `~/.zsh/local/` and, only when no handles file exists, copies `home/.zsh/local/aws-handles.zsh.template` (comments and one commented example, no real numbers). Existing handles files are never touched; the manifest never lists them. "Next steps" item 6 says where the handles go. Two tests cover the template and the guard.
- Installer rerun here with `--yes`: backup taken, live `aws-identity.zsh` matches the repo, handles file untouched, `awsid` sourced once, `devsetup verify` 51 unchanged / 0 changed / 0 missing.
- Live: `awsid check --strict` -PASS- on all four scrm/vox rows; the two -WARNING- rows are aip and omni-dev SSO tokens expired (`aws sso login --sso-session alvaria`), which is why `--strict` still exits 1.
- Suite 180 pass, 0 fail, 2 skipped (live GitHub tests, opt-in).
- Doc: `AWS-TOOLKIT.md` says what counts as a read-only name.

### Why
The work Mac already runs this repo (January commit) but never had `awsid`, because `aws-identity.zsh` was untracked. After this commit, `git pull` + `./setup.sh` on that Mac installs the mechanism and leaves a handles template to fill; the four `aws configure set` profiles and the hub key stay per machine.

### Work Mac install, same day (over ssh from the Studio)
- The clone there had no merge base with origin: it was the original ten-commit repo from before this one was rebuilt, so `pull` could never work. Kept as `hubers-devtools-system.fossil-jan2026`, fresh clone, `INSTALL.sh --yes`. awsid and ghid defined once in a fresh shell; handles template created.
- Its old `~/.zshrc` was monolithic with no preserve marker, so the installer's "N lines will NOT survive" warning was real: ~40 work-only functions and aliases went undefined. Carried over by name into `~/.zsh/local/work-mac-legacy.zsh`, sourced from `~/.zshrc_local`. Two things for the repo to learn from: (1) the old `ssh()` wrapper carried a guard so non-interactive shells emit no iTerm escape codes, and the current toolkits do not have that guard; (2) an install over a monolithic `.zshrc` should offer to carry unknown definitions into `~/.zshrc_local` instead of only warning.
- Installer trap, mine: `git pull | tail && ./INSTALL.sh` runs the installer even when the pull fails, because the pipe's exit is tail's. Restored `.zshrc` from the installer's own backup before the real run.

## 2026-09-20 - awsid moves into the repo, bash-safe, split from the private handles

### What We Did
- `! awsid vox rw` in a Claude Code session died with `bad substitution` / `print: command not found` and then reported "no handle". Cause: `~/.zsh/aws-identity.zsh` (Aug 13, in no repo, sourced from `~/.zshrc_local` on the Studio only) was zsh-only, and Claude Code's `!` and tool shells run function bodies from a snapshot, sometimes under bash 3.2. A snapshot carries functions but not variables, so the old associative array of account names was empty there too (`unmapped-account`).
- Split it. **Mechanism** `terminal-config/home/.zsh/aws-identity.zsh` is public and installed by `setup.sh`; sourced from `.zshrc` next to `aws-sso-toolkit.zsh`. **Handles** with real account numbers live in `~/.zsh/local/aws-handles.zsh`, PRIVATE (this repo is public), registered with `awsid_handle NAME ro|rw PROFILE ACCOUNT LABEL`, `awsid_account`, `awsid_note`. Copied to the MacBook by hand once; Unison carries `~/.zsh` from here.
- Portable on purpose: no `${(P)}`, `${!}`, `eval`, `print`, `typeset -A`, `${x:u}`. Table is a newline string, re-read from disk when empty (the snapshot case). Caliber rejected the eval version.
- New `awsid check`: every handle's profile exists in config, live sts account matches, live role matches the ro/rw claim. Read-only calls. Live run: 5 -PASS-, 2 -WARNING- (SSO login expired), 0 -FAIL-.
- `awsid list` is generated from the table, shows accounts with no handle yet, and the notes. `magpie` renamed `omni-dev` to match the gh-broker repo (one name per account). Three accounts recorded with no handle yet (numbers stay in the private file; this repo is public).
- Tests `tests/tests.d/14-aws-identity.sh`: 17 cases, each under zsh AND bash 3.2, `aws` stubbed. Suite 166 pass. `awshelp` and `docs/TOOLKITS/AWS-TOOLKIT.md` updated; ACE `on-demand/local-tools.md` table and file paths updated.
- `~/.zshrc_local` line that sourced the old file replaced with a note. Backup of the old file: `~/.zsh/aws-identity.zsh.bak-2026-09-20`.

### 2026-09-21 follow-up: three features from what the survey taught
- **`awsid sso [SESSION]`**: reads the SSO token from `~/.aws/sso/cache` inside python (never on a command line), calls the Identity Center portal API (`assignment/accounts`, `assignment/roles`), and lines every account up against config profiles and handles. Prints `aws configure set` lines for missing profiles and `awsid_handle` suggestions (`ro` when a ReadOnly set exists). `--from-json FILE` renders offline; that path is under test. Live run against the real portal: SSO token had expired by the time it was wired in; NOT yet verified live. `awsid_sso_session alvaria` added to the handles file.
- **Prompt segment `prompt_awsid`** (p10k, green RO / red RW / yellow raw) and a **preexec `-WARNING-`** when `aws` runs with a non-handle `AWS_PROFILE`. zsh-only block, guarded; bash sources the file without it. Not enabled in `~/.p10k.zsh`; one line to enable, Mark's call.
- **AWS guard hook** `aws-guard.py` (PreToolUse Bash): denies write-shaped `aws` operations, `ssm send-command`/`start-session`, `sts assume-role*`, and raw 12-digit profiles; read verbs pass on any profile; `s3 cp/sync` pass only as downloads. Built and tested in the session scratchpad (allow 28 / deny 25 matrix). `~/.claude/hooks/` is Caliber-protected, so it is not installed until Mark unlocks; registration goes next to `caliber-claudecode-guard.py` under PreToolUse Bash.
- Tests 14-aws-identity.sh: 21 cases (zsh + bash). Docs: AWS-TOOLKIT.md, `awshelp`, ACE local-tools.md.

### 2026-09-21 review round: Rondo (Gemini, GPT, Grok), Cursor (Opus), Copilot (GPT)
Every finding was reproduced before it was acted on; the guard bypasses were run through the hook as inert strings. Closed:
- **Bind verified nothing.** `awsid X` exported first and displayed after; wrong-account or wrong-mode profiles stayed bound. Now: sts with `--profile` first, live account must equal the table's, an `ro` handle on a role whose name is not read-only is refused, nothing bound on any failure, previous profile kept.
- **Guard bypasses, all reproduced then closed:** single `&`, global option between service and operation, `/path/aws`, `\aws`, `'aws'`, `sudo`/`env` prefixes, `(...)`/`{...}` groups, `python -m awscli`/`boto3`, `s3 cp` with an option value read as the destination, `s3 cp` to an access-point ARN, `s3 sync --delete` on a download, `AWS_DEFAULT_PROFILE=`, `awsid X rw`, and every credential-returning read (`sso get-role-credentials`, `ecr get-login-password`, `eks get-token`, `secretsmanager get-secret-value`, `ssm ... --with-decryption`, `configure export-credentials`, `configure get aws_secret_access_key`, `s3 presign`). Malformed hook input now DENIES (was a crash = fail-open). Here-doc bodies are stripped so notes that mention a profile are not "calls". Not closable by text and documented as such: variable-built command names, digits split across quotes, aliases, base64-to-bash, SDKs. The wall is IAM, or an AI-scoped `AWS_CONFIG_FILE` (Cursor's idea 2, not built).
- **Snapshot case was under-tested:** the handles-file path lived in a top-level variable a snapshot drops. Now recomputed inside a function; the test unsets every variable, not just the rows.
- **Load strictness:** one bad row fails the whole load (was: partial table, rc 0); a group/world-writable handles file is refused (was: warning). `chmod 600` on both Macs.
- **`awsid off`** clears `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` / `AWS_SESSION_TOKEN` / `AWS_DEFAULT_PROFILE` too (static keys outrank the profile); a bind warns when they are set. **`awsid check --strict`** makes an unverifiable row a failure. **ViewOnly** counts as read-only everywhere (sso and check disagreed). Reserved words refused as handle names. STS stderr no longer parsed as an account. `awsid` with nothing bound checks the default chain live (it resolves to a static-key IAM user in scrm-it, write-capable: worth knowing).
- **Old toolkit:** `_aws_sso_profiles` only saw legacy `sso_start_url` profiles, so `awslogin`/`awsstatus` missed every modern `sso_session` profile (0 -> 6 visible now). `awsuse`/`awslogin` returned 0 after failure; fixed, and `awsuse` warns when the profile is not an awsid handle.
- **Accessibility:** `awsid list` and `awsid sso` reformatted to narrow blocks; `aws configure set` suggestions one per line.
- **Leak:** real account numbers had landed in this public repo through the guard's test file and this tracker; replaced with fakes / removed.
- Rejected with reason: zsh arrays and a separate `.py` (breaks the one-file, two-shell design); replacing the portal client with aws-sso-util (a dependency for 40 lines that are now paginated and encoded); "no timeout on urlopen" (false, `timeout=20`).
- Suite: 29 cases in 14-aws-identity.sh (zsh + bash); guard matrix 47 allow / 63 deny. `awsid sso` verified live against the portal (10 accounts; it also found a PowerUser set on aip-infrastructure with no profile).

### What's Next
- [ ] Handles for the 8 unnamed SSO accounts: names from Mark, profiles via the printed `aws configure set` lines, then `awsid check`.
- [ ] omni-event-bridge-prod: not in Mark's Identity Center access; an access request, not config.
- [ ] Unlock `~/.claude/hooks/`, install `aws-guard.py` + its test, register in settings.json.
- [ ] Verify `awsid sso` live after the next `aws sso login`.
- [ ] Enable `prompt_awsid` in `~/.p10k.zsh` if Mark wants it in the prompt.

---

## 2026-09-19 - cd wrapper, drift cleanup, GH toolkit Wave 4 by adoption

### What We Did
- `cd ...` / `cd ....` / `cd .....` now work like the bare `...` aliases (`functions.d/_devtools_navigation.zsh`, a `cd()` wrapper that only intercepts all-dot args).
- Removed five duplicate function definitions (`ff`, `port`, `killport`, `tunnels`, `_gh_handle_error`). The fzf file-opener that lost the `ff` name is now `fe`. `tunnels` no longer prints full `ps aux` lines (only the command column).
- `project-status.zsh` banner now fires only for an interactive tty; scripts and `zsh -ic` calls no longer get it. Dead `_cd_with_status` removed.
- `hubers-devtools-remote` got its missing `.devtools-plugin` marker; `setup.sh` now discovers it.
- `hubers-devtools-work-tunnel`: installed extension was the committed version; the June fuse-t/mount-timing edits were in the working tree only. Ran its `setup.sh` so installed = working tree. Repo still needs a commit.
- **GH toolkit Wave 4:** `10-properties.zsh` (`ghprop`) and `11-rulesets.zsh` (`ghruleset`) adopted from the GHE workspace; `ghaudit access|keys|apps` front the three GHE audit scripts via `_gh_ghe_script` (`GH_GHE_BUILDOUT`). Tests in `tests/tests.d/12-github-properties-rulesets.sh`, all offline.
- Docs: `docs/GITHUB-TOOLKIT.md` header fixed (was describing the pre-modular single file) and three sections added; `th github` topic line no longer says "42 commands".
- **`bm` v2** (`bookmarks.zsh` rewritten): tags (`--tag`, `bm tag/untag/tags`, `bm ls <tag>`), per-machine scope (`--here`, `bm scope`, hidden unless `--all`), remote bookmarks (`host:/path`, jump = ssh into the dir; `bmcode` uses Remote-SSH), fzf preview (eza + git status). File format is now `name|target|count|ts|tags|scope`; the v1 colon file migrates once, backup kept as `bookmarks.txt.v1-<date>`. **The MacBook must pull + INSTALL before its next `mesh-sync`, or its old bookmarks.zsh will misread the synced v2 file.**
- `ghtoken` / `ghsetup` option 2 now stores the token in macOS Keychain (item `github-token`, service `gh-toolkit`, same slot as the `keychain:` profile source) and writes only a lookup line to `~/.zshrc`. Helpers `_gh_keychain_store` / `_gh_keychain_zshrc_loader` in `01-core.zsh`. Option 3 (`~/.github_config`, chmod 600, plaintext) left as is.

- Shell policy written into `~/my-tools/CLAUDE.md`: zsh for everything sourced into the shell, bash (`set -euo pipefail`) for scripts that must run on Linux/CI/work Mac. Caliber's fast gate now runs `zsh -n` on zsh files instead of shellcheck (ace2 repo); the live hook has the same change pending Mark's unlock. Three `local x=$(...)` lines in `09-setup.zsh` split per SC2155.

- **`--yes` on every installer** (`setup.sh`, `terminal-config/INSTALL.sh`, `lib/setup-utils.sh`, and each plugin's `setup.sh`): take every prompt's default, passed down from the master. Rehearsed on the Studio, then pulled + installed on the MacBook Pro over ssh (exit 0, 125/130 tests; the 5 failures are terraform/kubectl not installed there). Bookmark files copied so both Macs are identical.
- **Favorites refreshed** (default in `favorites.zsh` + live `~/.zsh/my-favorites.txt`, copied to the MacBook): GitHub section now the `ghid` model plus ghvar/ghsecret/ghteam/ghprop/ghruleset/ghaudit; NAVIGATION covers `cd ...` and bm v2; duplicate SEARCH & FIND and SSH-transfer sections merged; dead `tree` and `vimode` entries removed; `fe`, `say`, `awsid`, `copilot-*`, `tls`/`tstudio`, `claude --remote-control` added. Every listed command verified to exist.
- Tailscale `ExitNodeAllowLANAccess` set to true on the Studio (exit-node approval in the admin console is still pending, Mark's login).
- Stream Deck: `buttons/two-mac.md` added to the streamdeck repo (rclaude, 2mac, viahome, tls). The buttons themselves are created in the Stream Deck app by hand, as with work-tunnel.md.
- Shared shell history (atuin) NOT built: Homebrew's atuin 18.17 ships without the `server` subcommand; a separate `atuin-server` binary would be needed on the Studio.

- **Review round (Rondo: Gemini/OpenAI/Grok; Cursor on Opus; Copilot on gpt-5.6-sol) and the 32 verified fixes, same day:**
  - bookmarks.zsh: remote host validated (`[A-Za-z0-9][A-Za-z0-9._-]*`, refused at save AND jump), remote path `'\''`-quoted, `ssh --`; every field validated for `|`/newline/tab in save, tag, scope, rename; awk reads user data via ENVIRON (`-v` ate backslashes); locked (`zsystem flock`, lock file pre-created) same-dir temp + mode 644 rewrites; scope honoured on exact and fuzzy jumps; fuzzy is literal, name-field only; tags normalized on save; re-save keeps scope; `bmedit` word-splits EDITOR; compdef guarded. New `tests/tests.d/13-bookmarks.sh` (9 cases, temp file, stubbed ssh).
  - 10-properties / 11-rulesets: printf never echo for JSON; stderr kept out of the JSON; `repo-set` uses `_gh_flags_parse` (a `--dry-run` in the value slot used to PATCH the literal string); `--multi` replaces comma-guessing; `--payload` shape-checked; rulesets paginate with `--paginate --slurp`, repo listings use `includes_parents=false`, duplicate names refused, allow-list clean, export propagates API status, reconcile audit records the result.
  - 02-infra `_gh_parse_target`: empty target = git remote first, profile org only outside a repo (Mark's default shell carries `org=alvaria-bu`, so `ghruleset list` with no target silently meant the org).
  - 01-core: Keychain secret via stdin, not argv; `.zshrc` loader is a lazy `gh` wrapper, no Keychain read at shell start. 04-accounts: `ghlist`/`_gh_current_account` parse any host (GHES).
  - setup.sh: bash-only `${!arr[@]}` crash at the end removed; `--yes` skips sudo/chsh/Homebrew-without-cached-sudo into manual actions (`NONINTERACTIVE=1` passed to the bootstrap); plugin scan prefers `~/my-tools`; `.devtools-plugin` NAME/VERSION/PLATFORMS/SETUP_SCRIPT honoured; `--help` stops at a sentinel. INSTALL.sh: `cd "$SCRIPT_DIR"` guard, keeps 5 backups, PRESERVE extractor checks the block shape, writes `~/.zsh/.devtools-manifest`. `devsetup verify` compares against it. devsetup: failed installs return 1, `add`/`search`/`list` no-arg usage under `set -u`, unknown command exit 2, `check` exit 1 with required missing, `outdated` read-only, `ensure_yq` installs only from install commands, interactive `install-all` dispatch fixed, `exit $?`.
  - Test 11 push-routing case made hermetic (clears inherited `GIT_CONFIG_*`). READMEs: stale counts replaced with measured ones. EXTENSION-TEMPLATE points at root `setup.sh` + marker. `~/.unison/zsh.prf` ignores `bookmark_stack.txt`, lock/temp files, `*.bak-*`, `*.v1-*`, `.devtools-manifest`.
  - Suite: 148 pass (was 136). Design change NOT made: splitting bookmarks per machine (an entry scoped to the other Mac lives in a file that machine never sees). Kept one shared file; scope is enforced on every read path instead.

- **2026-09-20, bm "where does this work" rework** (Mark: one merged list of every Mac's bookmarks was hard to read): local saves default to THIS Mac (`--any` for repos cloned everywhere), remote saves are `any`; `bm ls` groups THIS MAC / OTHER MACS / REMOTE HOSTS with @studio/@mbp labels; `bm <name>` for a path on the other Mac ssh's there via `BM_HOST_SSH` (marks-mac-studio→studio, marks-macbook-pro→macbook; override in `~/.zshrc_local`); fzf menu shows a where column. Existing entries re-scoped from what actually exists on each Mac: ush and melanoma `any`, gh-broker/copilot-report/nxrm-xfer Studio-only. Test added for the routing and defaults. Favorites and DIRECTORY-JUMPING.md updated.

### Still Open
- Live `~/.zshrc` PRESERVE section still exports an Anthropic API key in plaintext (outside this repo; Mark's call).
- `ghruleset enforce` is still a read-modify-write PUT (the API has no partial update); window is one GET→PUT.
- `ghorgaudit` search paths are empty; the PowerShell module is at `clauda-workspaces/ghe/code/powershell/SCRM.GitHubOrg/`.
- `op:` token source declared, not implemented.
- Two divergent `how` scripts (`~/bin/how` vs `hubers-devtools-mesh/bin/how`).
- Uncommitted for months: `bin/whisper-*`, `docs/TWO-MAC-TOOLING.md`, `reports/`, this file.

---

## 2026-06-25 → 07-07 - ghid: Per-Session GitHub Identity Isolation

### What We Did
- Built **`ghid`** — per-session GitHub identity isolation (`github-toolkit.d/04-identity.zsh`). Each identity is an isolated `gh` config dir under `~/.config/gh-identities/<name>`, selected per-shell via `GH_CONFIG_DIR`. Lets different terminals hold different logins simultaneously with no clobbering (unlike `gh auth switch`/`ghauto`/`gh-as`, which mutate the global `hosts.yml`).
- Subcommands: `use / login [--scopes] / import / show / list / clear / which / push / auto`, plus per-repo `.gh-id` markers.
- **Option C — `ghid push on`**: routes `git push` through `gh auth git-credential` for THIS shell only (via git `GIT_CONFIG_*` env vars) — no `~/.gitconfig`/keychain change. Proven necessary because Mark's global helper is `osxkeychain` (identity-blind).
- Ran a **cursor-review** (10 findings); fixed 8, mitigated 1, flagged 1 pre-existing (`ghtoken` writes plaintext token to `~/.zshrc` — NOT yet fixed).
- Set up both identities permanently: `personal` = mark-hubers (browser login, added `workflow` scope) and `work` = Mark-Hubers_alvaria (imported, no browser).
- Added a `gh:` identity resolver `~/bin/gh-id-detect` (fast, no network) — used as the cheap "what id am I?" check.
- Statusline (`~/.claude/statuslines/max-plan-usage-v2.sh`): trimmed to `project | Opus <ctx>%` (removed AI-time + duplicate token count, stripped model version, context as color-coded % gauge).
- **Made it permanent for every session**: `~/.claude/CLAUDE.md` quick-ref + `~/.claude/on-demand/gh-identity.md` full guide, so no session needs to be told how to use ghid.

### Key Decisions
- **New `ghid` module, not extending `ghprofile`**: identity (which `hosts.yml`) is a different axis than profile (which org/mode). Kept orthogonal + existing tests untouched.
- **`ghid push on` is opt-in per shell**, never global — won't surprise anyone, keychain untouched, refuses to clobber a foreign `GIT_CONFIG_COUNT`.
- **`ghid login --scopes`, not `gh auth refresh`**: refresh fails on `import`-seeded (token-auth) identities; a fresh web login replaces the token with the needed scope. Must run in a REAL terminal (interactive browser flow).
- Bundled bind+verify+work into ONE command for Claude sessions (fresh shell per Bash call); always guard pushes with `[ "$(gh api user --jq .login)" = "<expected>" ]`.

### Files Changed (committed)
- devtools `b406be5` (ghid feature + docs + tests), `5d7b22f` (`ghid use` rc=1 fix + `ghid login --scopes`)
- `~/.claude` `cd3a785` (CLAUDE.md + gh-identity.md), `01ee8b7` (statusline trim)
- `~/bin` `bfbb20d` (gh-id-detect)
- Tests: 19 identity unit tests; full suite 112/112. Live 2-account E2E (API + git push) passed.

### What's Next
- **rondo publish**: `mark-hubers/rondo` created public but empty — rondo session needs to run the guarded `git push -u origin main` now that `personal` has `workflow` scope.
- Pre-existing security fix (deferred, Mark's call): `ghtoken` plaintext token in `~/.zshrc` (`09-setup.zsh:80`).
- GH toolkit Wave 4 (ghprop, ghruleset, ghaudit) — done 2026-09-19, see entry above.

---

## 2026-01-23 - Node.js Install + asdf Command Syntax Fix

### What We Did
- Discussed Node.js installation for browser automation project (fetch-claude-usage)
- Reviewed devsetup architecture - decided to keep command-driven approach
- Ran `devsetup add nodejs` - installed Node.js v22.22.0 LTS via asdf
- Fixed bug: asdf 0.18.0+ changed command syntax
  - `asdf global` → `asdf set --home`
  - `asdf local` → `asdf set`
  - `asdf shell` → removed
- Updated all code and docs to use new syntax
- Committed and pushed 11 commits to origin

### Key Decisions
- **Command-driven over config-driven**: For sharing devtools with others, keep manifest as catalog, let users `devsetup add` what they want rather than forcing defaults
- **Minimal required tools**: Future consideration - reduce `required: true` flags to only truly essential tools (homebrew, git, zsh, asdf)

### Files Changed
- Modified: `bin/devsetup` (6 places - code + help text)
- Modified: `config/tools.yaml` (2 places)
- Modified: `docs/ASDF-GUIDE.md`, `docs/GIT-WORKFLOW.md`, `docs/QUICK-REFERENCE.md`, `docs/RECOVERY.md`, `docs/SONNET-GUIDE.md`
- Modified: `terminal-config/docs/DEV-TOOLS/PYTHON-ASDF.md` (8 places)

### What's Next
- [ ] Build fetch-claude-usage.sh (Puppeteer browser automation)
- [ ] Consider refactoring `required` flags for shareability
- [ ] Profile system for devsetup (minimal/web-dev/devops/mark)

---
