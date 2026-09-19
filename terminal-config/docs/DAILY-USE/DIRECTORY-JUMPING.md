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

## Per-machine scope

The bookmark file syncs between the Studio and the MacBook. A path that only
exists on one Mac should only show up there.

```bash
bm ace ~/.claude --here      # Visible only on THIS machine
bm scope ace any             # Visible everywhere
bm scope ace marks-macbook-pro
bm ls --all                  # Show other machines' entries too (marked @host)
```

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
