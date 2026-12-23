# Claude Code Guidelines for hubers-devtools-system

## Critical: Never Edit Installed Files Directly

**DO NOT edit these files directly:**
- `~/.zshrc`
- `~/.zsh/*.zsh`
- `~/.zsh/extensions.d/*.zsh`

**INSTEAD, edit the source files in the repo:**
- `terminal-config/home/.zshrc`
- `terminal-config/home/.zsh/*.zsh`

**Then run the installer to apply changes. One command, every repo, every time:**
```bash
cd ~/my-tools/hubers-devtools-system && ./setup.sh --yes
```

`--yes` (or `DEVTOOLS_YES=1`) takes every prompt's default and passes itself down to
`terminal-config/INSTALL.sh` and to each plugin's `setup.sh`. Fresh Mac or upgrade,
same command. `terminal-config/INSTALL.sh` is the inner step that copies the shell
files; you can run it alone, but you never have to remember it.

**Then test in a new terminal** (not just `source ~/.zshrc`).

## Why This Matters

1. Edits to `~/.zshrc` get overwritten when INSTALL.sh runs
2. Testing via INSTALL.sh ensures changes work on fresh install
3. Source files in repo are the single source of truth
4. Changes are tracked in git

## Project Structure

```
hubers-devtools-system/
├── terminal-config/
│   ├── INSTALL.sh          ← Run this to apply changes
│   └── home/
│       ├── .zshrc          ← Source file (edit this)
│       └── .zsh/
│           ├── favorites.zsh
│           ├── network-toolkit.zsh
│           └── ...
├── lib/
│   └── setup-utils.sh      ← Shared utilities for all repos
├── bin/
│   └── devsetup            ← Tool management CLI
└── setup.sh                ← Main setup (runs terminal-config + plugins)
```

## Extensions (Plugins)

Extensions like work-tunnel are installed to `~/.zsh/extensions.d/`.

**To update an extension:**
1. Edit the source in the plugin repo (e.g., `hubers-devtools-work-tunnel/extensions/work-tunnel.zsh`)
2. Run the plugin's setup.sh OR manually reinstall:
   ```bash
   sed "s|__WORK_SETUP_DIR__|/path/to/plugin|g" extensions/work-tunnel.zsh > ~/.zsh/extensions.d/work-tunnel.zsh
   ```

## ZSH Scripting Standards

All scripts use `#!/bin/zsh` (not bash). Key differences:
- `read "var?prompt"` instead of `read -p "prompt" var`
- `read -k 1` for single character input
- `${0:a:h}` for script directory (instead of `BASH_SOURCE`)
- Avoid reserved variable names: `status`, `path`, `prompt`

## Running Shells Reload Changed Files (2026-12-22)

`~/.zsh/functions.d/_devtools_autoreload.zsh` hooks `preexec` and `precmd` in every
interactive shell. When a file that shell loaded changes on disk, the next command
loads that one file again and prints one line:

```
-INFO- reloaded bookmarks.zsh (changed on disk)
```

So after `./setup.sh --yes`, or a copy into `~/.zsh`, open tabs get the new code at
their next command. No `source`, no new tab.

| Fact | Detail |
|---|---|
| Watched | What the shell loaded: top-level `~/.zsh/*.zsh` that own a function, and `aliases.d`, `functions.d`, `previews`, `extensions.d`, `github-toolkit.d` |
| Not watched | `~/.zshrc`, `~/.zshrc_local`, `local/`, data files. `path.d` gets a notice only |
| Same bytes, new mtime | Not a reload. The installer rewrites unchanged files |
| Does not parse | Not loaded. One `-WARNING-`, the tab keeps the old version |
| Off switch | `DEVTOOLS_NO_AUTORELOAD=1`, in the environment or set in the tab |
| Cost, measured | 16 ms once per new shell, 0.83 ms per check, two checks per command |

**It is not a new shell.** A function or alias removed from a file stays defined in
old tabs. `VAR="${VAR:-default}"` keeps the old value. `zsh -n` does not catch a file
that parses but calls something not written yet. For a `.zshrc` change, or to be
sure, type `reload` or open a new tab.

**A tab that started before the hook was installed has no hook.** Type `reload` in
it once.

**Rule for every file in `~/.zsh`:** sourcing it a second time, alone, prints nothing
and does not take over a name another file owns. A startup-only action tests
`$_DEVTOOLS_RELOADING`, which is set while the hook sources a file. No file needs
it today. `tests/test-runner.sh autoreload` runs the installed hook over every
installed file and fails on a file that breaks this.

## tmux Is Opt-In (2026-12-23)

A new iTerm2 tab is a plain shell. Nothing in `~/.zsh` starts tmux by itself.
The auto-attach from 2026-09-09 was removed on Mark's call after it failed on
11-02, 12-22 and 12-23. Do not put it back.

| Want | Command |
|---|---|
| A local session with native iTerm2 tabs | `tat <name>` |
| The same on the Studio, over ssh | `tstudio <name>` |
| List sessions here or on another Mac | `tls [host]` |
| **Join a Claude that already runs on the Studio** | **`rclaude studio -j`**: pick list, then Claude Code's own `claude attach`. No tmux |
| A new Claude on the Studio from the road | `rclaude studio DIR` (plain tmux over mosh) |
| Fallback: a Claude in tmux the other Mac can take over | `tclaude [name]`, then `rclaude studio -a NAME` |

**Reaching a running Claude session does not need tmux** (measured 2026-12-23,
v2.1.357). `/bg` or left arrow on an empty prompt moves a session to the
background with no restart. `claude attach ID` opens it from any terminal on
that Mac, also over ssh. A session still open in a tab comes through as a copy
(`claude --bg --resume`). `rclaude <host> -j` wraps it. Details and limits:
`hubers-devtools-remote/HANDOFF.md`.

**Never run Claude in a `tmux -CC` window** (`tat`, `tstudio`). Claude's
fullscreen display is not supported there; it broke scrollback about 500 lines
up for three months. Plain tmux is fine, and `.tmux.conf` has the three lines
the Claude Code docs ask for (`extended-keys`, `extkeys`, `allow-passthrough`).

Reaching a Claude session that runs in a plain tab on the other Mac does not need
tmux in the tabs: `remoteControlAtStartup` is `true` in `~/.claude/settings.json`
on both Macs (claude.ai/code or the phone app).

**A claude started in a plain ssh session cannot log in** (macOS will not let ssh
read the login keychain; measured 2026-12-23). It can inside a tmux server that
was born in the desktop session. `hubers-devtools-remote` keeps one such server
per Mac with a launchd job (`tmux-home`, session `home`, no window). That is
for starting a NEW claude from the road (`rclaude studio DIR`). To reach one
that already runs, use `rclaude studio -j`, which starts nothing in the ssh
shell. `tmux-home status` says whether the server is a good door.

`_devtools_tmux-persist.zsh` only defines functions. `tests/test-runner.sh tmux`
plants the old auto-attach line in a copy and checks that it gets caught.

## Testing Changes

After editing source files:
```bash
# 1. Run installer (unattended)
cd ~/my-tools/hubers-devtools-system && ./setup.sh --yes

# 2. Test in new terminal or:
zsh -c 'source ~/.zshrc' 2>&1 | grep -i "error\|parse"

# 3. If clean, open new terminal to verify
```

---

<!--
================================================================================
ADDITIONAL CLAUDE.MD FEATURES
================================================================================
The sections below show what else you can add to CLAUDE.md files.
Uncomment and customize any that are useful.
See ~/hubers-docs/tools/CLAUDE-MD-GUIDE.md for full documentation.
================================================================================
-->


<!--
## On Session Start

At the start of each session, check if `NEXT-SESSION-NOTES.md` exists.
If so, read it first for context from the last session.
-->


<!--
## On Session End

When Mark says "done for the day", "wrap up", "save this", or similar:
1. Update NEXT-SESSION-NOTES.md with what was done and what's next
2. Ask if Mark wants to commit changes
3. Keep it brief - bullet points and tables
-->


<!--
## Git Commits

- Use conventional commits (feat:, fix:, docs:, chore:)
- Always ask before committing
- Never push without asking
- Test with INSTALL.sh before committing zsh changes
-->


<!--
## Common Tasks

When Mark says "test it":
1. Run ./terminal-config/INSTALL.sh
2. Check for errors
3. Report results

When Mark says "add a new alias":
1. Ask what the alias should do
2. Add to appropriate .zsh file in terminal-config/home/.zsh/
3. Run INSTALL.sh
4. Test in new terminal
-->


<!--
## Do NOT Do

- Never edit ~/.zshrc directly (use source files)
- Never edit ~/.zsh/* directly (use source files)
- Don't commit without running INSTALL.sh first
- Don't add features without asking about location
-->


<!--
## Vocabulary

- "devtools" = this system (hubers-devtools-system)
- "extensions" = plugins that add functionality
- "favorites" = the favorites.zsh bookmark system
- "tunnel" = SSH tunnel to work Mac (separate repo)
-->
