# GitHub CLI Toolkit — Command Reference

**Loader:** `terminal-config/home/.zsh/github-cli-toolkit.zsh` (sources every module in `github-toolkit.d/`)
**Modules:** `github-toolkit.d/00-ui.zsh` … `11-rulesets.zsh` (13 files; run `ghhelp` for the live command list)
**Dependencies:** `gh` (required), `jq` (required), `fzf` (optional). `yq` and brew `bash` only for `ghruleset reconcile` and `ghaudit access|keys|apps`, which run scripts from the GHE workspace.
**Token sources for profiles:** `gh-auth`, `file:PATH`, `env:VAR`, `keychain:ITEM` (macOS Keychain, `security find-generic-password`). `op:` is declared in `03-profiles.zsh` but not implemented.

---

## Architecture

```
                    User Commands
                         |
    +--------------------+--------------------+
    |                    |                    |
  ghvar              ghsecret             ghteam
  list/get/set       list/set             list/show
  delete/import      delete               add-member/remove-member
                                          set-repo/fix
    |                    |                    |
    +--------------------+--------------------+
                         |
               Shared Infrastructure
    +--------------------------------------------+
    | _gh_parse_target()  — org/repo detection   |
    | _gh_scoped()        — admin vs regular gh  |
    | _gh_admin()         — admin token wrapper  |
    | _gh_handle_error()  — 401/403/404/422/rate |
    | _gh_secrets_api_path() — secrets endpoint  |
    | _gh_check()         — gh + auth validation |
    | _gh_require_jq()    — jq dependency check  |
    +--------------------------------------------+
                         |
              GitHub REST API (via gh cli)
```

## Target Resolution

Commands accept a positional `target` argument. The presence of `/` determines scope:

```
"alvaria-bu"          -> org scope   -> /orgs/alvaria-bu/actions/...
"alvaria-bu/my-repo"  -> repo scope  -> /repos/alvaria-bu/my-repo/actions/...
(omitted, in git repo)-> repo scope  -> auto-detect from git remote
```

Guards:
- Rejects targets with 2+ slashes
- Trims whitespace
- Falls back to git remote when no target given
- Clear error when not in a git repo and no target specified

## Admin Token

Org-level write operations use a classic PAT stored at `~/.gh-admin-token`.

```
~/.gh-admin-token          <- chmod 600, contains ghp_xxx
     |
  _gh_admin()              <- reads file, sets GH_TOKEN= per command
     |
  _gh_scoped()             <- routes: org scope -> _gh_admin, repo -> gh
```

Required scope: `admin:org` (classic PAT only — fine-grained PATs do not support this).
Auto-fixes permissions if not 600.

---

## Commands

### ghvar — Actions Variables

| Command | Description | Admin Token |
|---------|-------------|-------------|
| `ghvar list [target] [--json]` | List all variables | Org: yes |
| `ghvar get <name> [target] [--json]` | Show variable details | Org: yes |
| `ghvar set <name> <value> [target] [--visibility ..] [--dry-run]` | Create or update | Org: yes |
| `ghvar delete <name> [target] [--dry-run]` | Delete variable | Org: yes |
| `ghvar import <file> <target> [--visibility ..] [--dry-run]` | Bulk set from file | Org: yes |

**Import file format:**
```
# Comments and blank lines are ignored
AWS_REGION=us-east-1
DEPLOY_ENV=staging
GH_ORG_NAME=alvaria-bu
```

**Idempotent:** `set` tries PATCH (update) first, falls back to POST (create) on 404.

### ghsecret — Actions Secrets

| Command | Description | Admin Token |
|---------|-------------|-------------|
| `ghsecret list [target] [--json]` | List secret names (values never shown) | Org: yes |
| `ghsecret set <name> [target] [--visibility ..] [--dry-run]` | Create or update (prompts for value) | Org: yes |
| `ghsecret delete <name> [target] [--dry-run]` | Delete with confirmation | Org: yes |

Secret values are never returned by the GitHub API.
`ghsecret set` wraps `gh secret set` which handles libsodium encryption.

### ghteam — Team Management

| Command | Description | Admin Token |
|---------|-------------|-------------|
| `ghteam list <org> [--json]` | List teams with member/repo counts | Yes |
| `ghteam show <org> <team> [--json] [--no-members] [--no-repos]` | Full team detail | Yes |
| `ghteam add-member <org> <team> <user> [--role ..] [--dry-run]` | Add or update member | Yes |
| `ghteam remove-member <org> <team> <user> [--dry-run]` | Remove with confirmation | Yes |
| `ghteam set-repo <org> <team> <repo> <perm> [--dry-run]` | Set repo access level | Yes |
| `ghteam fix <org> <team> [--parent ..] [--description ..] [--dry-run]` | Fix orphaned teams | Yes |

Permissions for `set-repo`: `pull`, `triage`, `push`, `maintain`, `admin`

### ghprop — Custom Properties (added 2026-09-19)

Adopted from `clauda-workspaces/ghe/buildout/lib/ghprop.sh`. Same subcommand names, rewired onto the toolkit: org-scope calls use the admin token and pass the `_gh_require_admin` guardrail; repo-scope calls (`repo-list`, `repo-set`) run as your own identity, like `ghvar`. Every write lands in the audit log. Values are never guessed to be arrays: pass `--multi` to split `a,b,c` for a multi_select property. Flags may appear anywhere on the line.

| Command | Purpose |
|---------|---------|
| `ghprop schema-list <org> [--json]` | Property definitions as a table |
| `ghprop schema-get <org> <name> [--json]` | One definition |
| `ghprop schema-set <org> <name> [--type T] [--description D] [--required true\|false] [--default V] [--allowed-values a,b] [--dry-run]` | Define or update. `--default` is only sent with `--required true` (GitHub returns 422 otherwise) |
| `ghprop schema-delete <org> <name> [--yes]` | Removes the definition and its value from every repo |
| `ghprop repo-list [owner/repo] [--json]` | Values on a repo; omit for the current repo |
| `ghprop repo-set <owner/repo> <name> <value> [--dry-run]` | One value. `a,b,c` becomes an array for multi_select |
| `ghprop bulk-set <org> <name> <value> --repos a,b [--dry-run]` | One API call across repos |
| `ghprop bulk-set <org> --payload FILE.json [--dry-run]` | Raw `{repository_names, properties}` body |

### ghruleset — Rulesets (added 2026-09-19)

Stock `gh ruleset` only has `list`, `view`, `check`. This module adds the writes through `gh api`, using the upsert-by-name logic from the GHE reconciler. Org targets use the admin token; repo targets use your identity.

| Command | Purpose |
|---------|---------|
| `ghruleset list [target] [--json]` | Id, name, target, enforcement, source |
| `ghruleset show <target> <name\|id> [--json]` | Rules and conditions |
| `ghruleset export <target> <name\|id>` | Clean JSON on stdout (server fields stripped), ready for `apply` |
| `ghruleset apply <target> <file.json> [--dry-run]` | Create or update; the file's `.name` decides which |
| `ghruleset delete <target> <name\|id> [--yes]` | Remove |
| `ghruleset enforce <target> <name\|id> active\|evaluate\|disabled [--dry-run]` | The safety dial |
| `ghruleset reconcile plan\|apply [--repo NAME]` | Runs the GHE 4-layer reconciler in place |

Copying a ruleset between repos:

```bash
ghruleset export alvaria-bu/scrm-core-actions scrm-baseline > baseline.json
ghruleset apply  alvaria-bu/other-repo baseline.json --dry-run
ghruleset apply  alvaria-bu/other-repo baseline.json
ghruleset enforce alvaria-bu/other-repo scrm-baseline evaluate
```

### ghaudit — Audit log and GHE audits

| Command | Purpose |
|---------|---------|
| `ghaudit log [--today \| --profile NAME]` | Local admin action log, `~/.gh-toolkit-audit.log` |
| `ghaudit access <login> --org O` | What that identity can actually see, and why (DIRECT / TEAM / INHERITED) |
| `ghaudit keys [--json] [--days N]` | Deploy keys past rotation, malformed, or write-capable |
| `ghaudit apps [--json] [--days N] [--new-only]` | Who installed or widened a GitHub App |
| `ghaudit history team\|repo\|actor\|user <name> [--action A] [--since YYYY-MM] [--json]` | What happened to it, who did it, when. Reads the GitHub audit log (180 days). Stops with an error if GitHub ignored the filter, and always says how many events it read |

`access`, `keys`, `apps`, `history` run the audit scripts in the GHE workspace. Default location is `~/clauda-workspaces/ghe/buildout`; override with `GH_GHE_BUILDOUT`. They are read-only and need brew `bash` (4+).

### Utilities

| Command | Description |
|---------|-------------|
| `ghdoctor` / `ghd` | Check dependencies + auth health |
| `ghhelp` | Full command reference |
| `ghconfig` | Show current GitHub configuration |
| `ghtoken-check` | Verify token validity + rate limit |

### Multi-Account (Pre-existing)

| Command | Description |
|---------|-------------|
| `ghlist` | List all configured gh accounts |
| `ghadd` | Add account (guided wizard) |
| `ghswitch` | Switch between accounts (fzf) |
| `ghauto` | Auto-switch based on repo owner |
| `ghwho` | Show current vs required account |
| `gh-as <acct> <cmd>` | Run command as specific account |

> **Heads-up:** `ghswitch` / `ghauto` / `gh-as` all mutate the **single global**
> `~/.config/gh/hosts.yml`. That is fine for "set my one active account," but it
> means **two terminals cannot hold two different accounts at the same time** —
> the last switch wins. For concurrent, per-session identities, use `ghid`.

### ghid — Per-Session Identity Isolation

Hold a **different GitHub login in each shell at the same time** (e.g. personal
in your project session, work in another) with **no clobbering**. Each identity
is an isolated `gh` config directory (its own `hosts.yml`) under
`$GH_ID_HOME` (default `~/.config/gh-identities`), selected per-shell via
`GH_CONFIG_DIR`.

**git push:** by default `gh`/the API is isolated per-shell, but `git push` over
HTTPS uses your **global** git credential helper (e.g. `osxkeychain`), which is
identity-blind. Two ways to make push follow the identity:

- **`ghid push on`** (recommended, per-shell, opt-in) — routes `github.com` push
  through `gh auth git-credential` for **this shell only**, via git's
  `GIT_CONFIG_*` environment variables. No `~/.gitconfig` change, no effect on
  other shells or your keychain. Push then follows whatever `ghid use` bound, and
  follows a later `ghid use` switch automatically. `ghid push off` or `ghid clear`
  reverts. It refuses to run if some other tool already owns `GIT_CONFIG_COUNT`.
- **`gh auth setup-git`** (global) — makes *all* HTTPS github push route through
  gh. Simpler but changes git for every repo/shell.

`ghid show` reports the current push state (routing on / global gh helper /
default helper). Don't assume push is isolated — check it.

```bash
ghid use work        # gh/API → work
ghid push on         # git push in THIS shell → work too (no global change)
ghid use personal    # gh/API AND git push → personal now (routing follows)
ghid push off        # back to your default git credential helper
```

| Command | Description |
|---------|-------------|
| `ghid use <name>` | Bind **this shell** to identity `<name>`. Binds only, never creates: an unknown name is refused and lists the ones you have |
| `ghid login <name>` | Browser-login, then bind. Staged: a cancelled login changes nothing |
| `ghid import <name> [account]` | Seed an identity from a token already in your global `gh` (no browser) |
| `ghid import <name> --token-file F --expect <login>` | Seed from a **PAT you hold** for an account NOT in global `gh` (service accounts). No browser |
| `ghid import <name> --stdin --expect <login>` | Same, token piped in. `--expect` is **required** on both PAT forms |
| `ghid add <name> --op "op://…" [--op-account <acct>] --expect <login>` | **A token kept only in 1Password** (added 2026-12-14). Reads it with `op read`, checks the token's login, and sets `GH_TOKEN` for that shell only. Nothing on disk, nothing in the keychain. `--op-account` names the 1Password account when you have more than one (an `op://` reference does not say which). On a name that already has a gh (SSO) login for the **same** account, the token becomes its second way in; another account is refused. For API calls that refuse the gh login (e.g. adding repos to a GitHub App install). Switching away or `ghid clear` drops the token |
| `ghid use <name> --token` / `--sso` | For a name with both ways in (`ghid list` shows `[SSO+token]`): plain `use` or `--sso` = the gh login (no Touch ID), `--token` = the 1Password token (Touch ID). A token-only name binds its token with plain `use` |
| `ghid show` | Show this shell's identity + resolved account (default subcommand) |
| `ghid list` | List all identities and their logged-in accounts |
| `ghid clear` | Unbind — revert this shell to global `~/.config/gh` (also turns push routing off) |
| `ghid which` | Print the bound identity name (for scripts/prompt) |
| `ghid push on\|off\|status` | Route `git push` through the bound identity, **this shell only** (opt-in) |
| `ghid auto on\|off` | Auto-bind from a `.gh-id` file on `cd` (opt-in `chpwd` hook) |

**Per-repo binding (works for fresh subshells / CI / agents):** put an identity
name in a `.gh-id` file at the repo root (gitignore it) and run `ghid auto on`.
`cd`-ing into the repo binds that identity. Because it resolves from the
filesystem (PWD), it survives subshells that don't inherit env vars.

> **Auto-bind trust (residual risk):** auto-bind only ever selects an identity
> you **already created** — it refuses to materialize a new one from a
> repo-supplied name, validates the name, and **echoes the rebind** so it is
> never silent. Residual risk: a *cloned hostile repo* whose `.gh-id` names an
> identity you own (e.g. `work`) will rebind your shell on `cd`. Enable
> `ghid auto on` only in trees you trust; the printed `🔐 ghid: bound to…`
> line is your signal to notice an unexpected rebind.

**Prompt tag:** `_gh_id_prompt_info` emits `[id:<name>]` — wire it into your
`PROMPT` to see which identity a shell is bound to.

**Powerlevel10k segment:** add `ghid` to `POWERLEVEL9K_LEFT_PROMPT_ELEMENTS` in
`~/.p10k.zsh` (next to `awsid`). It shows `gh:work` (SSO login, green),
`gh:work TOKEN` (1Password token, yellow), or red `gh:GH_TOKEN!` /
`gh:GITHUB_TOKEN!` (a token ghid did not set is in charge, so gh is not using
any identity). Nothing when unbound. Runs untraced, so `set -x` never prints
the token. The ownership check costs one fork and runs only when the token
changes; every other prompt is parameter tests. `ghid show` gives the same
override warning in words.

**Staged seeding (2026-12-22):** `ghid login` and `ghid import` log in inside a
private staging dir and move the result into place only on success. A
cancelled login, a failed import, or a token for the wrong `--expect` account
changes nothing: not the shell's binding or 1Password token, not an existing
identity, not one another shell made meanwhile. gh itself still writes the
system keychain (keyed by host + login); that is why `ghid add` exists.

```bash
# One-time: seed two identities from your existing global logins
ghid import personal mark-hubers
ghid import work     Mark-Hubers_alvaria

# Then, in any shell:
ghid use personal     # this terminal is now "personal"
gh repo create ...    # uses personal; git push uses personal too
# ...meanwhile another terminal can `ghid use work` with zero interference
```

---

## Global Flags

| Flag | Supported By | Description |
|------|-------------|-------------|
| `--json` | list, get, show | Machine-readable output |
| `--dry-run` | set, delete, import, add-member, remove-member, set-repo, fix | Show what would happen |
| `--visibility` | set, import (org scope) | all, private, or selected |
| `--repos` | set (with --visibility selected) | Comma-separated repo names |
| `--no-members` | ghteam show | Skip member listing |
| `--no-repos` | ghteam show | Skip repo listing |

---

## Error Handling

All commands use `_gh_handle_error()` which detects:

| HTTP Status | Message |
|-------------|---------|
| 401 | Authentication failed — token expired or invalid |
| 403 (rate limit) | Rate limited — wait and retry |
| 403 (other) | Permission denied — admin token scope |
| 404 | Not found — check target name |
| 422 | Validation error — shows API detail |

---

## Security Notes

1. Admin token is read via `$(<file)` (zsh built-in, no subprocess)
2. Token is scoped per-command via `GH_TOKEN=xxx gh ...` (not exported)
3. File permissions auto-fixed to 600 if wrong
4. Secret values never echoed to terminal (`read -s`)
5. Secret values piped to `gh secret set` (not passed as arguments)
6. Destructive operations require confirmation or `--dry-run`
7. `ghid` identity dirs are created `700`; identity names are validated to a
   safe charset (no `..`, `/`, or leading slash) to prevent path traversal
   outside `$GH_ID_HOME`
8. `ghid import` reads tokens via `gh auth token` (or `--token-file`/`--stdin`)
   and pipes them to `gh auth login --with-token` — tokens are never placed in
   argv or logged, and `no_xtrace` covers the whole token path
9. `--expect <login>` is **mandatory** when seeding from a PAT: a token for the
   wrong account still authenticates, so the account is asserted after login and
   the identity is deleted (and the previous binding restored) on a mismatch

---

## CI

GitHub Actions workflow at `.github/workflows/test.yml`:
- Runs on push to toolkit or test files
- Matrix: macOS + Ubuntu
- Checks: `zsh -n` syntax + `test-runner.sh github`

---

*Last updated: 2026-04-09*
