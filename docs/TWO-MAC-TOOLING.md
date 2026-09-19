# Two-Mac Tooling (Studio + MacBook over Tailscale)

Part of Mark's dev environment. Companion to `~/hubers-docs/TWO-MAC-SETUP.md`
(the architecture) — this file covers the **tools and helper commands** added
2026-07-12 to make two Macs work as one system.

Tailnet: `tail8d68ad.ts.net` · Studio = `marks-mac-studio` (always-on backend) ·
MacBook = `marks-macbook-pro` (travel).

---

## Tools added (both Macs, via Homebrew)

| Tool | What | Why for the two-Mac setup |
|------|------|---------------------------|
| **mosh** | Resilient remote shell (UDP) | Survives flaky travel wifi, roaming, laptop sleep — where SSH dies |
| **tmux** | Persistent terminal sessions | Long Studio jobs survive disconnects; reattach anytime |
| **btop** | System monitor | Watch the Studio's load remotely |
| **dust** | Visual `du` | Fast disk-usage checks |
| **yazi** | Terminal file manager | Great over SSH; high-contrast |
| **direnv** | Per-repo env vars | Scope things like `OLLAMA_HOST` per project |
| **atuin** | Searchable shell history | *Installed, not yet wired* — see note below |

Reproduce on a new Mac: `brew install mosh tmux btop dust yazi direnv atuin`

> **atuin note:** installed but NOT auto-enabled — it rebinds `Ctrl-R` and can
> clash with the existing `fzf` history search. To try it: add
> `eval "$(atuin init zsh --disable-up-arrow)"` to `~/.zshrc`, run
> `atuin import auto`. For shared history *across* both Macs, run `atuin server`
> on the Studio and point the MacBook at it over Tailscale.

---

## Helper commands (live in `~/bin`, synced to both Macs)

### `2mac` — mesh status at a glance
Read-only health board. Run from either Mac:
```
2mac
```
Shows: Tailscale state, both nodes (online / ping / SSH), Ollama model count on
the Studio, and exit-node status.

### `rclaude` — resilient remote Claude Code
Runs Claude Code on the *other* Mac inside a reattachable `tmux` session over
`mosh`, so a dropped connection never loses your work:
```
rclaude studio [dir]     # Claude Code on the Studio
rclaude mbp    [dir]     # Claude Code on the MacBook
```
Reconnect with the same command → you land back in the same session. This is the
"remote Claude Code both ways" workflow.

---

## Key config fix (why remote tools now work)

`/opt/homebrew/bin` is now in **`~/.zshenv`** on both Macs (not just `~/.zprofile`).
Non-interactive SSH shells only read `~/.zshenv`, so this is what lets `mosh-server`
and remote commands find Homebrew tools. Without it, `mosh` fails with
"Did not find mosh server startup message."

---

## Manual steps (one-time, need Mark)

1. **Approve the exit node** — Studio advertises `0.0.0.0/0`; approve
   `marks-mac-studio` at `login.tailscale.com/admin/machines`. Then, while
   traveling: `tailscale set --exit-node=marks-mac-studio` on the MacBook to route
   internet through home.
2. **`p10k configure`** — pick the Powerlevel10k prompt in a fresh terminal.

---

## Tests & AI review

- **Tests:** `bash ~/bin/tests/test-two-mac.sh` — 13 checks (essay-anchors logic +
  tool smoke tests). Passes on both Macs.
- **Reviewed 2026-07-12** by 3 providers (Gemini + Grok + Mistral via Rondo). Real
  issues fixed: a fence-state bug in `essay-anchors` (paragraphs after a code block
  silently got no anchor), an AppleScript-injection path in the Marked opener (now
  uses `open -a`, no shell), UTF-8 encoding on read/write, trailing-newline
  preservation, and a missing-`tailscale` guard in `2mac`.

## Ideas not yet built (good next projects)

- **Open WebUI** on the Studio (Docker) — ChatGPT-style UI for the 12 Ollama
  models, reachable from any device over Tailscale.
- **Metabase over Tailscale** — serve the existing USH Metabase from the Studio;
  view dashboards from the MacBook browser by name.
- **restic backups** — MacBook → Studio over Tailscale, automatic.
- **atuin sync server** — true shared shell history across both Macs.
