# 📂 Directory Jumping - Never Waste Time Finding Folders!

Two tools, two jobs. `z` (zoxide) learns where you go on its own. `bm` is for
the places you name on purpose. A bookmark can point at another machine, and
in iTerm2 it can take you to the tab that is already working there.

## Two words: tab and label

A **tab** is on your screen. A **label** is on a bookmark, to group bookmarks.

| Command | Does | Example |
|---|---|---|
| `bm tab` | Go to ONE bookmark's iTerm2 tab | `bm tab gh_runners` |
| `bm tabs` | Open a tab for each bookmark with a label | `bm tabs wf` |
| `bm label` | Show or change one bookmark's labels | `bm label gh_runners +now` |
| `bm labels` | See every label and what is under it | `bm labels` |
| `bm waiting` | Which AI sessions wait on you | `bm waiting` |
| `bm next` | Go to the one that waits on you | `bm next` |
| `bm peek` | Print a tab's last lines here | `bm peek gh_runners` |
| `bm note` | A short line on what a bookmark is for | `bm note gh_runners runner fleet` |
| `bm here` | Which bookmark is this folder? | `bm here` |

A label was called a tag until 2026-12-24. `tab`, `tabs`, `tag` and `tags`
were one letter apart, and two of them changed things. The old words (`bm tag`,
`bm untag`, `bm tags`, `--tag`) now print the new word and change nothing.

`bm tab` given a label, and `bm tabs` given a bookmark, say which is which.
`bm tabs` lists what it will open and asks before it opens more than one tab.

## Quick Reference

```bash
bm                           # Pick from a list (fzf)
bm proj                      # Jump. "pro" works when only one name holds it
bm proj ~/Projects/myapp     # Save a local directory
bm proj .                    # Save current directory
bm .                         # Quick save, named after the folder
bm wgit work-mac:/Users/mhubers/git   # Save a REMOTE dir (ssh Host alias)
bm wgit                      # ssh into work-mac, landing in that dir
bm back                      # Back to where this tab was before the jump
bm proj/docs                 # Jump to a folder UNDER a bookmark. <TAB> completes
bm here                      # Which bookmark is this folder?
z myapp                      # zoxide smart jump (partial match)
```

A name copied with a comma or a period after it still works: `bm proj,` is
read as `proj`, and it says so.

The list `bm` shows is one narrow column: mark, name, labels. The folder of
the row in focus is under the list, and its note when it has one. There is no
pane at the side.

## A bookmark is a path: `~name`

Every bookmark that is a folder on this Mac is also a zsh named directory.

```bash
cp notes.md ~proj/           # ~proj is the bookmark's folder, in ANY command
ls ~proj/docs                # <TAB> completes under it
code ~proj/README.md
```

The prompt shows such a folder as `~proj`, and `~proj/docs` under it.

| Not made into a `~name` | Why |
|---|---|
| A name with a space, or one that starts with a digit | zsh cannot take it after a `~` |
| A remote host, or a folder for the other Mac | There is no folder here |
| The home folder, and `/` | `~` stays `~` |
| A name that is a user of this Mac | `~root` stays root's home |
| A `~name` something else set first | It is not `bm`'s to take |

A bookmark saved in another tab is a `~name` here at the next prompt. A
renamed or removed bookmark takes its `~name` with it.

## Notes

```bash
bm note proj                 # Show proj's note. Changes nothing
bm note proj the billing API, staging and prod   # Set it
bm note proj clear           # Take it off
```

One short line, 60 characters at most. `bm ls` shows it under the folder:

```
  ✓ proj              [work]
      ~/Projects/myapp
      # the billing API, staging and prod
```

`bm here` answers "what is this folder?":

```
📂 proj   [work]
   ~/Projects/myapp
   # the billing API, staging and prod
```

In a folder that is no bookmark it names the nearest bookmark above it.

## A bookmark for every folder under one

```bash
bm tree ~/work/ghe +gh --dry # What it would add. Adds nothing
bm tree ~/work/ghe +gh       # Lists them, asks, then adds them with the label gh
bm tree                      # The folders under the one you are in, no label
```

Each bookmark takes its folder's own name, with `_` for a space or any other
character a name cannot hold (`My App` becomes `My_App`). One level only.
It leaves alone,
and says so: a folder that already has a bookmark, a name another bookmark
has, and hidden folders.

## Tabs (iTerm2 only)

`bm tab` takes you to the tab that already sits in a bookmark's folder, and
opens one only when there is none. When two tabs sit in one folder it goes to
the first, and every listing shows that same one.

```bash
bm tab                       # Pick from a list. No name to remember
bm tab proj                  # Go to proj's tab, or open one
bm tab proj --claude         # The same, and start claude there, named proj
bm tab ls                    # Every open tab (same as bm tabs ls)
```

The pick list has three columns: the bookmark, its tab, and what runs there.

```
 ▶ ai-aspect-tasks     tab 12  no AI
   copilot             tab 8   copilot idle
   gh_runners          tab 14  claude done
   gh_scrm             -
```

| Third column | Means |
|---|---|
| `claude waiting` | It is blocked until you do something: a yes, an answer |
| `claude done` | It finished and you have not looked at the result |
| `claude idle` | Nothing new for you there |
| `claude working` | At work |
| `claude`, `copilot` alone | That tool runs there and no state is known |
| `no AI` | A shell prompt. Something can be started |
| `runs vim` | Another program has the tab |
| `-` in the tab column | No tab is open for it |

The same words show for `copilot`. Claude Code and Copilot CLI report their
state to iTerm2 themselves, and `bm` reads it with `it2`, the command that
comes inside iTerm2. A key pressed in a `done` tab turns it to `idle`.

Without `it2` (an older iTerm2, or `BM_IT2=` in `~/.zshrc_local`) only Claude
has a state, in Claude's own words: `claude busy`, `claude idle`.

Type part of any column to narrow the list: `done`, `no AI`, `gh_`.

When iTerm2 does not answer, `bm tab` stops and opens nothing. It does not
guess that no tab is open.

### Which AI session waits on you

```bash
bm waiting                   # The ones that are not at work
bm next                      # Go to the first of them. Again: the one after
bm peek gh_runners           # That tab's last 15 lines, printed here
bm peek gh_runners 40        # Its last 40
```

```
📋 Waiting on you: 3 of 5 AI sessions
   tab 3   waiting  gh_wf_core
           wants a yes before it deletes the old branch
   tab 14  done     gh_runners
           tests pass; not yet committed
   tab 8   idle     copilot  (copilot)
```

What needs you most is first: `waiting`, then `error`, then `done`, then
`idle`. The line under a row is Claude's own sentence on where that session
stands. A session with no tab (one in the background) is not listed.

`bm next` goes to `waiting`, `error` and `done` tabs, never to an idle or
working one. Typed again it goes to the one after, and round again.

Without `it2` there is no `waiting` or `done`, only Claude's `idle`. Then
`bm next` goes to the idle ones.

`bm peek` does not switch tabs. It needs `it2`.

### What to start in a tab

Pick a row where nothing runs and a second short list comes up. Its first row
starts nothing, so Enter, Enter is a plain jump. Escape stops everything.

```
   Nothing runs in ai-aspect-tasks (tab 12). Start what?
 ▶ -        just go there
   claude   claude --name 'ai-aspect-tasks'
   copilot  copilot --name 'ai-aspect-tasks'
```

That list is your own file, `~/.zsh/bookmarks-start.txt`. `bm` writes it once
and never again.

```
claude  | claude --name {name}
copilot | copilot --name {name}
```

`word | command`. `{name}` becomes the bookmark's name, in quotes. Add a row
for anything you start often. The `claude` row is also what `--claude` runs.

A name you type yourself (`bm tab proj`) gets no list. It stays a plain jump.

### The tab's name follows a jump

A tab `bm` opened is named after its bookmark. When you jump somewhere else in
that tab with `bm <name>` or `bm back`, the name follows about half a second
later. A tab whose title you typed yourself is left alone. So is a tab whose
title iTerm2 would not give. A plain `cd` does not rename.

### A tab for each bookmark with a label

```bash
bm tabs wf --dry             # What would open. Opens nothing
bm tabs wf                   # One tab per bookmark with the label wf
bm tabs wf --claude          # The same, with a new claude in each
bm tabs wf --continue        # The same, each claude picks up its last chat
bm tabs ls                   # Every open tab: number, what runs, where
bm tabs save                 # Remember which Claude runs in which tab
bm tabs restore              # After a reboot: start each one again
```

A folder that already has a tab is skipped, so `bm tabs wf` can be run again.
Two bookmarks on one folder get one tab. It lists what it will open and asks
first when that is more than one.

`bm tabs save` keeps the save before it as `~/.zsh/bookmark_tabs.txt.prev`,
and says so when the new save holds fewer sessions than the old one.

`bm tab` and `bm tabs` only work inside iTerm2. Never run Claude in a
`tmux -CC` window; see the repo's `CLAUDE.md`.

## Labels

```bash
bm proj ~/Projects/myapp --label work,git   # Labels when you save
bm label proj                # Show proj's labels. Changes nothing
bm label proj +now           # Add one. The others stay
bm label proj -now           # Drop one. The others stay
bm label proj +a,b -c        # Several at once
bm label proj set work,git   # The list BECOMES work,git
bm label proj clear          # Drop all of proj's labels
```

Every word after the name has a `+` or a `-`, or is `set` or `clear`. A word
with no sign is refused and nothing is written, so a forgotten `+` cannot
replace the list.

A label is letters, digits, `_`, `.` and `-`.

```bash
bm labels                    # Every label and the names under it. Short
bm labels work               # One label: each bookmark's tab and its note
bm labels --all              # Every label that way. Long
bm labels clear now          # Take "now" off every bookmark. Asks first
bm ls work                   # Only bookmarks with "work", with folders
```

`bm labels` is the short list: the label, how many, the names.

```
admin  (4)
   gh_apps gh_backup gh_platform gh_scrm

mesh  (2)
   studio-claude studio-tools
```

`bm labels wf` is one label in full: the tab each bookmark has, what runs
in it, and the bookmark's note on the line under it, as in `bm ls`.

```
wf  (6)
   gh_wf_build         -
      # Docker build, tags, tests and ECR push in GitHub builds
   gh_wf_core          tab 2   claude done
      # shared GitHub Actions workflows and actions, new runners
```

A label never hides anything. `bm ls` with no label after it is the whole list
for this Mac.

## Which Mac a bookmark lives on

`bm ls` is this Mac's list: its folders, then the remote hosts.

```
THIS MAC (studio)   ✓ cd   ✗ missing here
REMOTE HOSTS        ⇄ ssh into host:/path
```

```bash
bm ls                        # This Mac
bm ls --all                  # Also the rows this file holds for the other Mac
bm ls @mbp                   # The MacBook's OWN list, read from it right now
bm ls @studio                # The same, asked from the MacBook
```

`bm ls @mbp` asks the other Mac over ssh and shows what it has. Nothing is
copied and nothing is kept. When that Mac does not answer in 5 seconds (asleep,
off the network, a key that is refused) it says so and shows nothing.

`bm` points at places. It does not copy or sync files, folders, or its own
list between Macs.

Each bookmark is two short lines: the name with its labels, then the folder.

```
  ✓ gh_wf_core        [gh,wf]
      ~/hubers_ai_tasks/alvaria/github/gh_wf_core
```

The rules that keep that honest:

```bash
bm ace ~/.claude             # a local path is for THIS Mac by default
bm ush ~/git/ush --any       # cloned on every Mac: mark it present everywhere
bm scope ace any             # change your mind later
```

The ssh alias used for each Mac comes from `BM_HOST_SSH` (`marks-mac-studio`
→ `studio`, `marks-macbook-pro` → `macbook`). Add a machine in `~/.zshrc_local`:
`BM_HOST_SSH[my-mini]=mini; BM_HOST_LABELS[my-mini]=mini`.

The file itself is per Mac. Each Mac has its own list, labels and notes.

A row in this Mac's file can be for the other Mac
(`bm scope proj marks-macbook-pro`). `bm proj` then takes you there by ssh. Such a row is counted in one line at
the end of `bm ls` and listed with `bm ls --all`.

## Remote bookmarks

A target of `host:/path` or `host:` (home) is remote. `host` is a `Host`
alias from `~/.ssh/config` (`work-mac`, `studio`, `macbook`).

```bash
bm wgit work-mac:/Users/mhubers/git --label work
bm wgit                      # ssh -t work-mac, cd there, login shell
bmcode wgit                  # VS Code via Remote-SSH
bm check                     # Remote entries are listed as ⇄, not checked
```

## Maintenance

```bash
bm check                     # ✓ here  ⇄ remote  ✗ missing
bm prune                     # Remove bookmarks whose folder is missing on THIS Mac.
                             # That includes ones marked for every Mac. Asks first
bm undo                      # Put the list back as it was before the last change
bmrename old new
bmrm name
bm edit                      # Raw file: name|target|count|timestamp|labels|scope|note
```

### Undo

```bash
bm undo
```

```
📋 Undo the last change to the list (made 2026-12-26 15:57):
   + gh_guide   comes back
   ~ gh_wf_core   labels back to:
       gh,wf

   Put the list back as it was before that change? (y/n)
```

One step back, for any change: a save, a removal, a rename, a label, a note,
a prune, a tree, an edit of the file. It shows what goes back and asks first.
`bm undo` typed again brings the change back.

A jump is not a change. It only counts a use, and the counts stay as they are
now through an undo. The copy is `~/.zsh/bookmarks.txt.undo`.

`bm prune` looks again after you say yes. A bookmark another tab pointed
somewhere else meanwhile stays, and so does one whose folder is back.

`bm rm`, `bm rename` and `bm code` are not commands. Each one says what the
command is (`bmrm`, `bmrename`, `bmcode`) and saves nothing. `bm tabs` takes
one label; two are refused.

A jump counts as a use only when it had somewhere to go. A jump to a folder
on this Mac that is gone is not counted. A jump to a remote host is counted
when ssh starts: `bm` cannot know before that whether the folder is there.
When it is not, you land in that host's home folder, under a line that
starts with `-ERROR- no such dir`.

## How It Works

- Every `cd` is tracked by zoxide; `z <partial>` jumps by frecency.
- `bm` stores named entries in `~/.zsh/bookmarks.txt`, one per line.
- Two shells can change the list at the same moment. Each change is read and
  written under one lock, so neither loses the other's.
- `~/.zsh/bookmarks-start.txt` is the list of things to start in a tab.
- `~/.zsh/bookmark_next.txt` holds the tab `bm next` went to last.
- Tabs and their states are read with `it2`, which comes inside iTerm2
  (measured 2026-12-26, 15 tabs: about 100 ms, against 700 ms for the
  AppleScript way). When `it2` gives no answer the AppleScript way is used.
- The AI tools `bm` knows by name are one line near the top of
  `bookmarks.zsh`: `BM_AI_TOOLS=(claude copilot opencode)`.
- The v1 colon-delimited file is migrated once on first load; the original is
  kept as `bookmarks.txt.v1-<date>`.

`bm help` is the short list: the commands for every day, on one screen.
`bm help all` is every command.
