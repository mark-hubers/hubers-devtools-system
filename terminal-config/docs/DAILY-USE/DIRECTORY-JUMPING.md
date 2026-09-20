# 📂 Directory Jumping - Never Waste Time Finding Folders!

Two tools, two jobs. `z` (zoxide) learns where you go on its own. `bm` is for
the places you name on purpose, and it can point at another machine.

## Quick Reference

```bash
bm                           # fzf menu with preview (files + git status)
bm proj                      # Jump (fuzzy: "pro" works if unique)
bm proj ~/Projects/myapp     # Save a local directory
bm proj .                    # Save current directory
bm .                         # Quick save, named after the folder
bm wgit work-mac:/Users/mhubers/git   # Save a REMOTE dir (ssh Host alias)
bm wgit                      # ssh into work-mac, landing in that dir
z myapp                      # zoxide smart jump (partial match)
```

## Tags

```bash
bm proj ~/Projects/myapp --tag work,git
bm tag proj work,git         # Set tags later
bm untag proj                # Clear tags
bm tags                      # Every tag with a count
bm ls work                   # Only bookmarks tagged "work"
```

## Which Mac a bookmark lives on

The bookmark file syncs between the Studio and the MacBook, so one list holds
both machines' bookmarks. `bm ls` groups them so you always know how a jump
will happen:

```
THIS MAC (studio)   ✓ cd   ✗ missing here
OTHER MACS          ⇄ bm <name> ssh's you there, into that directory
REMOTE HOSTS        ⇄ host:/path bookmarks (the work Mac)
```

The rules that keep that honest:

```bash
bm ace ~/.claude             # a local path is scoped to THIS Mac by default
bm ush ~/git/ush --any       # cloned on every Mac: mark it present everywhere
bm scope ace any             # change your mind later
bm ace                       # from the other Mac this ssh's to the Studio and lands in ~/.claude
```

The ssh alias used for each Mac comes from `BM_HOST_SSH` (`marks-mac-studio`
→ `studio`, `marks-macbook-pro` → `macbook`). Add a machine in `~/.zshrc_local`:
`BM_HOST_SSH[my-mini]=mini; BM_HOST_LABELS[my-mini]=mini`.

## Remote bookmarks

A target of `host:/path` or `host:` (home) is remote. `host` is a `Host`
alias from `~/.ssh/config` (`work-mac`, `studio`, `macbook`).

```bash
bm wgit work-mac:/Users/mhubers/git --tag work
bm wgit                      # ssh -t work-mac, cd there, login shell
bmcode wgit                  # VS Code via Remote-SSH
bm check                     # Remote entries are listed as ⇄, not probed
```

## Maintenance

```bash
bm stats                     # Counts, most used, recently added
bm check                     # ✓ local  ⇄ remote  ✗ missing
bm prune                     # Remove missing LOCAL entries scoped to this machine
bm back                      # Return to where you were before the last jump
bmrename old new
bmrm name
bm edit                      # Raw file: name|target|count|timestamp|tags|scope
```

## How It Works

- Every `cd` is tracked by zoxide; `z <partial>` jumps by frecency.
- `bm` stores named entries in `~/.zsh/bookmarks.txt`, one per line.
- The fzf menu previews local dirs with `eza` (or `ls`) plus `git status -sb`.
- The v1 colon-delimited file is migrated once on first load; the original is
  kept as `bookmarks.txt.v1-<date>`.

See `bm help` for the full command list.
