"""Tests for home/dot_claude/hooks/executable_block-credential-reads.sh. Run: python3 -m unittest discover tests"""
import json
import os
import subprocess
import unittest
from pathlib import Path

HOOK = Path(__file__).resolve().parent.parent / "home/dot_claude/hooks/executable_block-credential-reads.sh"
HOME = os.environ["HOME"]


def denied(command):
    out = subprocess.run(
        ["bash", str(HOOK)],
        input=json.dumps({"tool_input": {"command": command}}),
        capture_output=True, text=True, check=True,
    ).stdout
    return bool(out.strip()) and json.loads(out)["hookSpecificOutput"]["permissionDecision"] == "deny"


class CredentialHook(unittest.TestCase):
    def test_credential_files_are_denied(self):
        for path in ["~/.ssh/id_ed25519", "~/.npmrc", "$HOME/.netrc", "~/.git-credentials",
                     "~/.config/gh/hosts.yml", "~/.claude/.credentials.json",
                     "${HOME}/.config/pi-dev-box/cloudflare-dns-token",
                     f"{HOME}/.claude/.credentials.json"]:
            with self.subTest(path=path):
                self.assertTrue(denied(f"cat {path}"))

    def test_the_message_names_claude_and_cloudflare(self):
        out = subprocess.run(["bash", str(HOOK)], capture_output=True, text=True, check=True,
                             input=json.dumps({"tool_input": {"command": "cat ~/.claude/.credentials.json"}})).stdout
        reason = json.loads(out)["hookSpecificOutput"]["permissionDecisionReason"]
        self.assertIn("Claude or Cloudflare tokens", reason)

    def test_other_files_pass(self):
        for command in ["dev-url 3100", "cat ~/.config/pi-dev-box/dev-domain",
                        "cat ~/.config/pi-dev-box/dev-allowed-clients", "ls ~/.claude/settings.json",
                        "cat ~/.claude/CLAUDE.md", "git status"]:
            with self.subTest(command=command):
                self.assertFalse(denied(command))


if __name__ == "__main__":
    unittest.main()
