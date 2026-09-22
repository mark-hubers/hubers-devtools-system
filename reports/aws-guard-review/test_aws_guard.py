#!/usr/bin/env python3
"""Tests for aws-guard.py (PreToolUse Bash). Run: python3 test_aws_guard.py

Every case runs the hook as Claude Code does: JSON on stdin, JSON deny on
stdout or nothing. The matrix is the contract: read verbs pass on any
profile, write verbs never pass, raw account numbers never pass.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import unittest

HOOK = os.environ.get(
    "AWS_GUARD",
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "aws-guard.py"),
)


def run(cmd: str) -> str | None:
    """Return the denial reason or None."""
    p = subprocess.run(
        [sys.executable, HOOK],
        input=json.dumps({"tool_name": "Bash", "tool_input": {"command": cmd}}),
        capture_output=True,
        text=True,
        check=False,
    )
    assert p.returncode == 0, p.stderr
    if not p.stdout.strip():
        return None
    return json.loads(p.stdout)["hookSpecificOutput"]["permissionDecisionReason"]


ALLOW = [
    "echo hi",
    "aws --version",
    "aws help",
    "aws s3 help",
    "aws sts get-caller-identity",
    "aws sts get-caller-identity --profile readonly-aws-scrm",
    "aws --profile readonly-aws-vox iam list-users",
    "aws --profile readonly-aws-vox --region us-east-1 --output json ec2 describe-instances",
    "aws s3 ls s3://bucket/",
    "aws s3 cp s3://bucket/key ./local",
    "aws s3 sync s3://bucket/prefix ./dir",
    "aws logs tail /aws/lambda/x --since 1h",
    "aws logs filter-log-events --log-group-name g",
    "aws configure list-profiles",
    "aws configure get region --profile x",
    "aws sso login --sso-session alvaria",
    "aws sso list-accounts --access-token x",
    "aws lambda get-function --function-name f",
    "aws cloudformation describe-stacks",
    "aws rds describe-db-instances | jq '.DBInstances[].DBInstanceIdentifier'",
    "awsid vox",
    "awsid list",
    "source ~/.zsh/aws-identity.zsh && awsid check",
    "aws ec2 describe-instances; aws ec2 describe-volumes",
    "for a in 1 2; do aws ec2 describe-instances --instance-ids $a; done",
    "aws iam simulate-principal-policy --policy-source-arn x --action-names s3:GetObject",
    "aws ec2 wait instance-running --instance-ids i-1",
    "aws --profile",
    "echo hi & echo there",
    "aws s3 cp s3://b/k -",
    "aws s3 cp --profile readonly-aws-scrm s3://b/k ./f",
    "aws s3 cp s3://b/k ./f --profile readonly-aws-scrm --region us-east-1",
    "aws ec2 --region us-east-1 describe-instances",
    "/opt/homebrew/bin/aws sts get-caller-identity",
    "echo 'the awsid tool' && ls",
    "git log --oneline | grep -i aws",
    "cat ~/.zsh/aws-identity.zsh | head",
    "aws configure get region --profile readonly-aws-scrm",
    "aws configure get sso_account_id --profile x",
    "aws ssm get-parameter --name /app/setting",
    "aws ssm describe-parameters",
    ## -- notes that mention a raw profile are not calls (Cursor: heredoc false positive)
    "cat >> notes.md <<'EOF'\nold way: AWS_PROFILE=444455556666_user aws s3 ls\nEOF",
    "echo 'profile 111122223333_profile_role assumes scrm_admin' >> SESSION-HISTORY.md",
    "grep -rn '444455556666_user' docs/",
    "awsid scrm",
    "awsid list; awsid check --strict",
    "source ~/.zsh/aws-identity.zsh && awsid vox",
]

DENY = [
    ("aws s3 rm s3://bucket/key", "write-shaped"),
    ("aws s3 cp ./local s3://bucket/key", "download"),
    ("aws s3 sync ./dir s3://bucket/prefix", "download"),
    ("aws s3 mv s3://a/k s3://b/k", "write-shaped"),
    ("aws ec2 run-instances --image-id ami-1", "write-shaped"),
    ("aws ec2 terminate-instances --instance-ids i-1", "write-shaped"),
    (
        "aws lambda update-function-code --function-name f --zip-file fileb://x",
        "write-shaped",
    ),
    ("aws iam create-user --user-name x", "write-shaped"),
    ("aws iam attach-role-policy --role-name r --policy-arn p", "write-shaped"),
    ("aws configure set region us-east-1 --profile x", "config write"),
    (
        "aws ssm send-command --instance-ids i-1 --document-name AWS-RunShellScript",
        "remote shell",
    ),
    ("aws ssm start-session --target i-1", "remote shell"),
    (
        "aws sts assume-role --role-arn arn:aws:iam::123456789012:role/x --role-session-name s",
        "credential",
    ),
    ## -- fake 12-digit numbers only: this file is in a public repo
    ("aws --profile 111122223333_profile_role iam list-users", "raw account-number"),
    ("aws iam list-users --profile 444455556666_user", "raw account-number"),
    ("AWS_PROFILE=444455556666_user aws s3 ls", "raw account-number"),
    ("export AWS_PROFILE=777788889999_admin; aws s3 ls", "raw account-number"),
    (
        "aws ec2 describe-instances; aws ec2 terminate-instances --instance-ids i-1",
        "write-shaped",
    ),
    (
        "aws ec2 describe-instances && aws ec2 stop-instances --instance-ids i-1",
        "write-shaped",
    ),
    ("ssh host 'aws s3 rm s3://bucket/key'", "write-shaped"),
    ("x=$(aws ec2 create-tags --resources i-1 --tags Key=a,Value=b)", "write-shaped"),
    ("aws ec2 run-instances --dry-run --image-id ami-1", "write-shaped"),
    ("aws --region us-east-1 s3api put-object --bucket b --key k", "write-shaped"),
    ("aws s3api delete-bucket --bucket b", "write-shaped"),
    ("aws eks update-kubeconfig --name c", "write-shaped"),
    ## -- bypasses named by the 2026-09-21 Rondo review, each reproduced first
    ("aws s3 ls & aws ec2 terminate-instances --instance-ids i-1", "write-shaped"),
    (
        "aws ec2 --region us-east-1 terminate-instances --instance-ids i-1",
        "write-shaped",
    ),
    ("aws s3 cp local-file --profile named-profile s3://bucket/key", "download"),
    ("aws s3 cp ./f arn:aws:s3:us-east-1:123456789012:accesspoint/ap/k", "download"),
    ("aws s3 cp s3://a/k s3://b/k", "download"),
    ("aws s3 sync ./dir s3://b/p --delete", "download"),
    ("/usr/bin/aws ec2 terminate-instances --instance-ids i-1", "write-shaped"),
    ("\\aws ec2 terminate-instances --instance-ids i-1", "write-shaped"),
    ("'aws' ec2 terminate-instances --instance-ids i-1", "write-shaped"),
    ("command aws ec2 terminate-instances --instance-ids i-1", "write-shaped"),
    ("sudo aws ec2 terminate-instances --instance-ids i-1", "write-shaped"),
    ("env AWS_REGION=x aws ec2 terminate-instances --instance-ids i-1", "write-shaped"),
    ("(aws ec2 terminate-instances --instance-ids i-1)", "write-shaped"),
    ("{ aws ec2 terminate-instances --instance-ids i-1; }", "write-shaped"),
    ("python3 -m awscli ec2 terminate-instances --instance-ids i-1", "SDK"),
    (
        'python3 -c \'import boto3; boto3.client("s3").delete_object(Bucket="b", Key="k")\'',
        "SDK",
    ),
    ("aws ecr get-authorization-token", "credential"),
    ("aws ecr get-login-password --region us-east-1", "credential"),
    ("aws eks get-token --cluster-name c", "credential"),
    ("aws codeartifact get-authorization-token --domain d", "credential"),
    (
        "aws redshift get-cluster-credentials --db-user u --cluster-identifier c",
        "credential",
    ),
    ("aws secretsmanager get-secret-value --secret-id s", "credential"),
    ("aws configure export-credentials", "credential export"),
    (
        "aws sso get-role-credentials --role-name r --account-id 1 --access-token t",
        "credential",
    ),
    ## -- Cursor review 2026-09-21: exfiltration through read verbs, and two more shapes
    ("aws configure get aws_secret_access_key --profile x", "credential"),
    ("aws configure get aws_session_token --profile x", "credential"),
    ("aws ssm get-parameter --name /db/pw --with-decryption", "secret"),
    ("aws ssm get-parameters-by-path --path / --recursive --with-decryption", "secret"),
    ("aws ec2 get-password-data --instance-id i-1", "credential"),
    ("aws s3 sync s3://bucket /Users/markhubers --delete", "download"),
    ("AWS_DEFAULT_PROFILE=123456789012_admin aws s3 ls", "raw account-number"),
    ("export AWS_DEFAULT_PROFILE=123456789012_admin", "raw account-number"),
    ("export AWS_PROFILE=444455556666_user", "raw account-number"),
    ## -- Copilot review 2026-09-21
    ("aws s3 presign s3://bucket/private-object", "credential"),
    ("awsid scrm rw", "WRITE profile"),
    ("awsid aip write", "WRITE profile"),
    ("source ~/.zsh/aws-identity.zsh && awsid vox rw && aws s3 ls", "WRITE profile"),
    ("awsid scrm rw; aws ec2 describe-instances", "WRITE profile"),
]


class Matrix(unittest.TestCase):
    def test_allow(self):
        for cmd in ALLOW:
            with self.subTest(cmd=cmd):
                self.assertIsNone(run(cmd), f"should ALLOW: {cmd}")

    def test_deny(self):
        for cmd, needle in DENY:
            with self.subTest(cmd=cmd):
                reason = run(cmd)
                self.assertIsNotNone(reason, f"should DENY: {cmd}")
                self.assertIn(needle, reason, f"wrong reason for: {cmd}")

    def test_bad_input_fails_closed(self):
        """Not JSON, or JSON of the wrong shape: deny with a reason, never crash, never allow."""
        for raw in (
            "not json",
            "[]",
            '"str"',
            '{"tool_input": []}',
            '{"tool_input": {"command": 5}}',
        ):
            with self.subTest(raw=raw):
                p = subprocess.run(
                    [sys.executable, HOOK],
                    input=raw,
                    capture_output=True,
                    text=True,
                    check=False,
                )
                self.assertEqual(p.returncode, 0, p.stderr)
                if (
                    raw == '{"tool_input": {"command": 5}}'
                    or raw == '{"tool_input": []}'
                ):
                    self.assertEqual(
                        p.stdout.strip(), "", "no command string -> nothing to judge"
                    )
                else:
                    self.assertIn(
                        "refusing",
                        json.loads(p.stdout)["hookSpecificOutput"][
                            "permissionDecisionReason"
                        ],
                    )

    def test_no_command_allows(self):
        p = subprocess.run(
            [sys.executable, HOOK],
            input='{"tool_input": {"command": ""}}',
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(p.stdout.strip(), "")


if __name__ == "__main__":
    unittest.main(verbosity=1)
