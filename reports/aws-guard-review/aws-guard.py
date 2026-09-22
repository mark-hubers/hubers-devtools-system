#!/usr/bin/env python3
"""AWS Guard — PreToolUse(Bash).

Makes the CLAUDE.md rule mechanical:

    Claude uses read-only handles only. Any create/modify/delete: write the
    command, Mark runs it. Never type a raw account-number profile.

What it denies in a Bash tool call:
  1. Any `aws <service> <operation>` whose operation is write-shaped. Read
     operations (describe-*, get-*, list-*, ...) pass on ANY profile, because
     eight of Mark's SSO accounts offer no read-only permission set and reading
     them needs the only profile that exists.
  2. Operations that hand out credentials, tokens, passwords, secrets or
     presigned URLs, whatever their prefix (`sts assume-role`, `sso
     get-role-credentials`, `ecr get-login-password`, `eks get-token`,
     `secretsmanager get-secret-value`, `configure export-credentials`,
     `configure get aws_secret_access_key`, `ssm get-parameter
     --with-decryption`, `s3 presign`, ...). An AI context window is an
     exfiltration channel; a credential that lands in it does not expire when
     the session ends.
  3. `ssm start-session` / `ssm send-command`: a shell on someone else's box.
  4. `awsid <handle> rw` (or `write`): Claude never binds a write handle in its
     own shell. Reads on write-only SSO accounts go through the human.
  5. A raw 12-digit account-number profile (`--profile 111122223333_x`,
     `AWS_PROFILE=4444...`, `AWS_DEFAULT_PROFILE=...`) in a segment that runs
     `aws` or exports the variable. Notes that merely mention one, and
     here-document bodies, are left alone.
  6. `python -m awscli`, `boto3`, `botocore` in the command: SDK calls cannot
     be judged, so they are not allowed from here.
  7. `s3 cp`/`s3 sync` in any direction but remote -> local, and any download
     with `--delete` (that deletes LOCAL files).
  8. Input it cannot parse (not JSON, wrong shape, internal error): DENY, with
     the reason. A guard that fails open is not a guard.

SCOPE, honestly: this is a text scanner over the command string, not a shell
parser. It sees `aws` written plainly, after `command`/`sudo`/`env`/a path/a
backslash/quotes, in every `;`, `&`, `&&`, `||`, `|`, newline, `$(...)`,
backtick, `(...)` or `{...}` segment. It does NOT see a command name built
from variables (`x=aws; $x ...`), digits split across quotes, aliases or shell
functions, base64-to-bash, a wrapper written to disk, signed HTTP requests, or
another language's SDK beyond the names above. It also cannot tell a harmless
read from an exfiltrating one when the verb is plain (`s3 cp s3://x ./`).
The boundary that holds against a determined caller is IAM: the read-only
profiles, or better, an AI-scoped AWS_CONFIG_FILE that holds only those.
This hook stops the ordinary mistake, which is the common case, and is
defence in depth behind that.

WHY (2026-09-21): `awsid` gives the AI a small named vocabulary with read or
write in the name. The vocabulary is a rule; this hook is the wall behind it.
Written after the awsid survey showed 61 profiles, 30 with static keys, and no
read-only permission set in any SSO account. Reviewed the same day by Gemini,
GPT and Grok through Rondo, by Cursor (Opus) and by Copilot (GPT); every
bypass they named was reproduced first, then closed here, except the class
text scanning cannot close (documented above).

Tests: test_aws_guard.py next to this file.
"""

from __future__ import annotations

import json
import re
import shlex
import sys

# -- Operation prefixes that only read. Anything else on `aws` is denied.
_READ_PREFIX = re.compile(
    r"^(describe|get|list|search|lookup|query|scan|head|batch-get|check|estimate|"
    r"validate|simulate|test|preview|filter|tail|ls|wait|help|select|count|detect)(-|$)"
)

# -- Any operation whose name says it returns something usable as a credential
# -- or a secret is denied regardless of prefix.
_CREDENTIAL_OP = re.compile(
    r"(token|credential|password|assume-role|federation|secret|login|presign)"
)

# -- (service, operation) pairs allowed although the name is not read-shaped
# -- by prefix, or would trip the credential rule. `sso login` opens a browser
# -- for Mark and yields nothing to the command line.
_ALLOW_PAIRS = {
    ("sts", "get-caller-identity"),
    ("sso", "login"),
    ("sso", "logout"),
    ("configure", "list"),
    ("configure", "list-profiles"),
    ("logs", "tail"),
    ("s3", "ls"),
}

# -- Denied even when a prefix would let them through.
_DENY_PAIRS = {
    ("ssm", "start-session"),
    ("ssm", "send-command"),
    ("ssm", "start-automation-execution"),
    ("configure", "export-credentials"),
    ("configure", "set"),
    ("configure", "sso"),
    ("configure", "sso-session"),
    ("configure", "import"),
}

# -- `configure get KEY` is fine for region/output/sso_*; never for these.
_CONFIGURE_GET_SECRET = re.compile(r"(secret|token|password|key_id)", re.IGNORECASE)

# -- Global options that take a value. They may appear anywhere before the
# -- operation (`aws ec2 --region x terminate-instances` is valid CLI).
_GLOBAL_WITH_VALUE = {
    "--profile",
    "--region",
    "--output",
    "--query",
    "--endpoint-url",
    "--cli-read-timeout",
    "--cli-connect-timeout",
    "--ca-bundle",
    "--color",
    "--cli-binary-format",
}

# -- `aws s3 cp|sync` options that take a value; needed to find the two
# -- real path operands. Everything else starting with `-` is a flag.
_S3_WITH_VALUE = _GLOBAL_WITH_VALUE | {
    "--storage-class",
    "--sse",
    "--sse-c",
    "--sse-c-key",
    "--sse-kms-key-id",
    "--sse-c-copy-source",
    "--sse-c-copy-source-key",
    "--grants",
    "--acl",
    "--content-type",
    "--cache-control",
    "--content-disposition",
    "--content-encoding",
    "--content-language",
    "--expires",
    "--metadata",
    "--metadata-directive",
    "--expected-size",
    "--page-size",
    "--request-payer",
    "--source-region",
    "--exclude",
    "--include",
    "--website-redirect",
    "--checksum-mode",
    "--checksum-algorithm",
    "--copy-props",
}

_RAW_PROFILE = re.compile(
    r"(?<![\w-])(?:--profile[=\s]+|AWS_(?:DEFAULT_)?PROFILE=)['\"]?\d{12}(?!\d)"
)
_EXPORTS_PROFILE = re.compile(r"^\s*(?:export\s+)?AWS_(?:DEFAULT_)?PROFILE=")
_AWSID_WRITE = re.compile(r"(?:^|[\s;&|(])awsid\s+\S+\s+(?:rw|write)(?=\s|$|[;&|)])")
_SDK = re.compile(r"(?<![\w.])(?:awscli|boto3|botocore)(?![\w])")
# -- Here-document bodies are data, not commands: `cat >> notes.md <<'EOF'`
# -- followed by lines that mention an old profile is writing notes, not
# -- running aws. Strip each body (from the line after `<<WORD` up to the
# -- terminator line) before judging.
_HEREDOC = re.compile(
    r"<<-?\s*['\"]?(\w+)['\"]?[^\n]*\n(.*?)\n\s*\1\s*(?=\n|$)", re.DOTALL
)
# -- Segment boundaries: every place a new simple command can start.
_SEGMENT_SPLIT = re.compile(r"\s*(?:;|&&|\|\||\||&|\n|\$\(|`|\(|\)|\{|\})\s*")
# -- The `aws` command word, in the shapes a shell will run it:
# --   aws, command aws, exec aws, sudo aws, env X=y aws, nohup aws, time aws,
# --   /usr/local/bin/aws, ./aws, ~/bin/aws, \aws, 'aws', "aws"
_AWS_HEAD = re.compile(
    r"""(?:^|[\s'"])(?:(?:command|exec|sudo|nohup|time)\s+|env\s+(?:\S+=\S*\s+)*)?"""
    r"""\\?(?:[\w.~-]*/)*['"]?aws['"]?(?=\s|$)"""
)


def _split_words(rest: str) -> list[str]:
    """Tokenise the text after `aws`; fall back to whitespace when quoting is broken."""
    try:
        return shlex.split(rest)
    except ValueError:
        return rest.split()


def _service_and_op(words: list[str]) -> tuple[str, str, list[str]]:
    """Return (service, operation, remaining args); global options may sit anywhere before the op."""
    found: list[str] = []
    rest_from = len(words)
    i = 0
    while i < len(words) and len(found) < 2:
        w = words[i]
        if w.startswith("-"):
            i += 2 if (w in _GLOBAL_WITH_VALUE) else 1
            continue
        found.append(w)
        i += 1
        rest_from = i
    service = found[0] if found else ""
    op = found[1] if len(found) > 1 else ""
    return service, op, words[rest_from:]


def _s3_copy_is_download(args: list[str]) -> bool:
    """`s3 cp|sync SRC DST`: allowed only as remote -> local, two operands, no --delete."""
    positional: list[str] = []
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--delete":
            return False  # deletes LOCAL files absent from the source
        if a.startswith("-") and a != "-":
            i += 2 if (a in _S3_WITH_VALUE and "=" not in a) else 1
            continue
        positional.append(a)
        i += 1
    if len(positional) != 2:
        return False
    src, dst = positional
    remote = ("s3://", "arn:")
    return src.startswith(remote) and not dst.startswith(remote)


def _judge_call(rest: str) -> str | None:
    """Judge one `aws ...` invocation; return a denial reason or None."""
    words = _split_words(rest)
    service, op, args = _service_and_op(words)
    if not service or service == "help" or op in ("", "help"):
        return None  # `aws --version`, `aws help`, `aws s3 help`
    pair = (service, op)
    if pair in _DENY_PAIRS:
        return f"`aws {service} {op}` is a remote shell, a config write or a credential export. Mark runs those."
    if pair == ("configure", "get"):
        if any(_CONFIGURE_GET_SECRET.search(a) for a in args):
            return "`aws configure get` of a key, token or secret prints a credential. Mark runs those."
        return None
    if pair in _ALLOW_PAIRS:
        return None
    if _CREDENTIAL_OP.search(op):
        return f"`aws {service} {op}` hands out a credential, token or secret. Mark runs those."
    if any(a == "--with-decryption" for a in args):
        return (
            f"`aws {service} {op} --with-decryption` reveals a secret. Mark runs those."
        )
    if service == "s3" and op in ("cp", "sync"):
        if _s3_copy_is_download(args):
            return None
        return f"`aws s3 {op}` is only allowed as a download (s3:// -> local path, two operands, no --delete)."
    if _READ_PREFIX.match(op):
        return None
    return (
        f"`aws {service} {op}` is write-shaped. Claude reads only. "
        "Write the exact command for Mark and let him run it."
    )


def judge(cmd: str) -> str | None:
    """Return a denial reason for the whole command string, or None when it may run."""
    if _SDK.search(cmd):
        return "awscli/boto3/botocore in the command: SDK calls cannot be judged here. Use `aws` read verbs."
    cmd = _HEREDOC.sub(lambda m: m.group(0).split("\n", 1)[0], cmd)
    if _AWSID_WRITE.search(cmd):
        return "`awsid <handle> rw` binds a WRITE profile. Claude never does that; the human binds write handles."
    for segment in _SEGMENT_SPLIT.split(cmd):
        heads = list(_AWS_HEAD.finditer(segment))
        # -- raw account numbers matter where they would take effect: next to an
        # -- `aws` call or in an export. A note that mentions one is not a call.
        if (heads or _EXPORTS_PROFILE.match(segment)) and _RAW_PROFILE.search(segment):
            return (
                "raw account-number AWS profile in the command. Use the named "
                "handle: `awsid list` shows them; `awsid <handle>` binds read-only."
            )
        for m in heads:
            reason = _judge_call(segment[m.end() :])
            if reason:
                return reason
    return None


def _deny(reason: str) -> None:
    """Emit the PreToolUse deny decision."""
    json.dump(
        {
            "hookSpecificOutput": {
                "hookEventName": "PreToolUse",
                "permissionDecision": "deny",
                "permissionDecisionReason": "AWS GUARD: " + reason,
            }
        },
        sys.stdout,
    )


def main() -> int:
    """Deny write-shaped, credential-producing or raw-profile AWS commands. Fail closed."""
    try:
        data = json.load(sys.stdin)
        if not isinstance(data, dict):
            _deny("hook input is not an object; refusing rather than guessing.")
            return 0
        tool_input = data.get("tool_input", {})
        cmd = tool_input.get("command", "") if isinstance(tool_input, dict) else ""
        if not isinstance(cmd, str) or not cmd:
            return 0
        reason = judge(cmd)
    except (json.JSONDecodeError, ValueError):
        _deny("hook input is not JSON; refusing rather than guessing.")
        return 0
    except Exception as exc:  # noqa: BLE001 - a guard must not fail open on its own bug
        _deny(
            f"internal error ({type(exc).__name__}: {exc}); refusing rather than guessing."
        )
        return 0
    if reason:
        _deny(reason)
    return 0


if __name__ == "__main__":
    sys.exit(main())
