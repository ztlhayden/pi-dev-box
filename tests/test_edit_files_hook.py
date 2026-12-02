"""Tests for home/dot_claude/hooks/executable_edit-files-with-tools.sh. Run: python3 -m unittest discover tests"""
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

HOOK = Path(__file__).resolve().parent.parent / "home/dot_claude/hooks/executable_edit-files-with-tools.sh"
REPO = str(Path(__file__).resolve().parent.parent)


def denied(command, cwd=REPO):
    out = subprocess.run(
        ["bash", str(HOOK)],
        input=json.dumps({"cwd": cwd, "tool_input": {"command": command}}),
        capture_output=True, text=True, check=True,
    ).stdout
    return bool(out.strip()) and json.loads(out)["hookSpecificOutput"]["permissionDecision"] == "deny"


class EditFilesHook(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.mkdtemp(dir="/tmp")

    def test_plain_commands_pass(self):
        self.assertFalse(denied(f"cd {REPO} && git status && sed -n 1,5p README.md"))

    def test_sed_in_place_on_a_repo_file_is_denied(self):
        self.assertTrue(denied(f"sed -i 's/a/b/' {REPO}/README.md"))

    def test_script_writing_under_tmp_passes(self):
        self.assertFalse(denied(f"python3 -c \"open('{self.scratch}/x','w').write('1')\""))

    def test_relative_path_after_cd_into_tmp_passes(self):
        cmd = f"cd {self.scratch}; python3 - <<'E'\np='./sf.sh'; s=open(p).read(); open(p,'w').write(s)\nE"
        self.assertFalse(denied(cmd))

    def test_page_routes_in_the_script_text_are_not_paths(self):
        cmd = (f"cd {self.scratch}; python3 - <<'E'\np='handover.md'\n"
               "s=open(p).read()+'''checked /students and /admin/audit, /teachers/[cid]'''\n"
               "open(p,'w').write(s)\nE")
        self.assertFalse(denied(cmd))

    def test_relative_path_after_cd_into_a_repo_is_denied(self):
        cmd = f"cd {REPO} && python3 -c \"open('./README.md','w').write('')\" # /tmp/x"
        self.assertTrue(denied(cmd))

    def test_relative_path_resolves_against_the_hook_cwd(self):
        cmd = "python3 -c \"open('./README.md','w').write('')\" # /tmp/x"
        self.assertTrue(denied(cmd, cwd=REPO))
        self.assertFalse(denied(cmd, cwd=self.scratch))

    def test_new_file_under_home_is_denied(self):
        cmd = f"python3 -c \"open('{REPO}/no-such-dir/f.txt','w').write('')\" # /tmp/x"
        self.assertTrue(denied(cmd))

    def test_tilde_path_is_denied(self):
        self.assertTrue(denied(f"cd {self.scratch} && sed -i 's/a/b/' ~/.bashrc"))


if __name__ == "__main__":
    unittest.main()
