# Session History - hubers-devtools-system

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

### Still Open
- Live `~/.zshrc` PRESERVE section still exports an Anthropic API key in plaintext (outside this repo; Mark's call).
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
