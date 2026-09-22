# ☁️ AWS SSO Toolkit

Complete AWS SSO toolkit with 10 commands.

## Quick Reference

```bash
awshelp         # Show all 10 commands
awslogin        # Login to AWS SSO
```

## See Complete Guide

For the complete 10-command AWS SSO toolkit, see the existing comprehensive documentation.

Run `awshelp` to see all commands.

## `awsid` — named handles, read-only by default

An account number says nothing about which account it is, or whether the
profile assumes a write role. `awsid` puts both in the name you type.

```bash
awsid              # what is active RIGHT NOW, verified with a live sts call
                   # (with nothing bound it checks the default credential chain)
awsid scrm         # handle scrm, READ-ONLY (the default)
awsid scrm rw      # handle scrm, WRITE — warns BEFORE binding
awsid list         # every handle -> access, account, profile
awsid check        # every handle: profile exists, live account and role match ro/rw
awsid check --strict   # a row that could not be verified is a failure (for gates)
awsid sso          # every account the SSO login grants; which have no profile / no handle
awsid off          # clear AWS_PROFILE AND the static-key env vars that outrank it
awsid reload       # re-read the handles file
```

**A bind verifies before it binds.** `awsid scrm` calls sts with the candidate
profile first. If the live account is not the one the table promises, or an
`ro` handle resolves to a role whose name does not say read-only, nothing is
bound and the previous profile stays. "Read-only" means the role NAME says so
(ReadOnly, ViewOnly, or a name ending in `-ro` / `_ro` such as
`scrm-aws-access-ro`); nothing here can prove what a role may do.

### `awsid sso` — find the accounts you forgot

After `aws sso login --sso-session NAME`, `awsid sso` asks the Identity Center
portal for every account and permission set you hold and lines them up against
`~/.aws/config` and the handle table. For each gap it prints the exact
`aws configure set` lines (you run them; nothing is written) and a suggested
`awsid_handle` line, `ro` when a ReadOnly permission set exists, `rw` otherwise.
The session name comes from `awsid_sso_session NAME` in the handles file or the
first argument. The token stays inside python and is sent as a header; it never
appears on a command line. `--from-json FILE` renders a saved listing offline.

### Prompt segment and raw-profile warning (zsh only)

`prompt_awsid` is a Powerlevel10k segment: `aws:scrm RO` in green, `aws:vox RW`
in red, `aws:<profile> ?` in yellow when `AWS_PROFILE` is a raw profile the
table does not know. Enable it in `~/.p10k.zsh`:

```zsh
POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS+=(awsid)
```

Independently, an `aws` command typed in the common shapes (`aws ...`,
`command aws`, `/path/aws`, `AWS_PROFILE=x aws`, after `;`, `|`, `&`) while the
profile that will apply is not an awsid handle prints one `-WARNING-` line
first. It is a nudge for interactive use, not enforcement: aliases, variables
and anything a shell parser would need to see pass it silently. No network
calls in either; the table is already in memory.

### Guard hook for Claude Code

`aws-guard.py` is a PreToolUse hook on Bash for `~/.claude/hooks/`. Until it is
installed and registered there (Caliber protects that directory; the copy under
`reports/aws-guard-review/` is for review), the only guard is the rule in prose.

Once installed it denies, from Claude only: write-shaped `aws` operations
(`create-*`, `put-*`, `delete-*`, `run-instances`, `s3 rm`, uploads, `s3 sync
--delete`), anything that returns a credential, token, password, secret or
presigned URL whatever its prefix (`sts assume-role`, `sso get-role-credentials`,
`ecr get-login-password`, `secretsmanager get-secret-value`, `ssm get-parameter
--with-decryption`, `configure export-credentials`, `configure get
aws_secret_access_key`), `ssm send-command` / `start-session`, `python -m
awscli` / `boto3`, `awsid <handle> rw`, and any raw 12-digit account-number
profile next to an `aws` call or in an export. Read operations pass on any
profile, because several SSO accounts have no read-only permission set.

What it cannot see: a command name built from variables or aliases, digits
split across quotes, base64-to-bash, a script written to disk, SDK calls in
other languages, or a plain `s3 cp` download of something sensitive. It is
defence in depth. The wall is IAM: read-only profiles, or an AI-scoped
`AWS_CONFIG_FILE` that holds only those. With no read-only permission set in
any SSO account today, the honest state for the AI there is read via the
guard, never write, and no credential ever printed.

**Two files.** The mechanism is `~/.zsh/aws-identity.zsh`, installed from this
repo. The handles, with real account numbers, are PRIVATE and never in git:

```
~/.zsh/local/aws-handles.zsh        (override: AWSID_HANDLES_FILE)
```

```zsh
awsid_handle  scrm  ro  readonly-aws-scrm    123456789012  scrm-it
awsid_handle  scrm  rw  123456789012_admin   123456789012  scrm-it
awsid_account 999999999999  "some-account-with-no-handle-yet"
awsid_note    "Read-only is the default. 'rw' is always explicit."
```

Labels with spaces or punctuation go in double quotes. Run `awsid check` after
editing the table; it is hand-written and this is what keeps it true. The file
is CODE (it is sourced): keep it `chmod 600`. A group- or world-writable file
is refused, and one bad line fails the whole load rather than leaving a hole.

**Works under bash 3.2 and zsh.** Claude Code's `!` prefix runs a snapshot of
the shell functions, sometimes under bash, and the table is re-read from disk
when the snapshot did not carry it. Tests: `tests/tests.d/14-aws-identity.sh`,
`./tests/test-runner.sh awsid`.
