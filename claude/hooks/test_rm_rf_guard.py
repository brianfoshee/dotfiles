#!/usr/bin/env python3
"""Tests for rm_rf_guard.py. Run: python3 ~/.claude/hooks/test_rm_rf_guard.py"""
import json
import os
import subprocess
import sys
import unittest

UID = os.getuid()
HOOK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "rm_rf_guard.py")


def decision(command):
    payload = json.dumps({"tool_name": "Bash", "tool_input": {"command": command}})
    result = subprocess.run(
        [sys.executable, HOOK], input=payload, capture_output=True, text=True
    )
    assert result.returncode == 0, result.stderr
    assert result.stderr == "", result.stderr
    if not result.stdout.strip():
        return None
    return json.loads(result.stdout)["hookSpecificOutput"]["permissionDecision"]


class RmRfGuardTest(unittest.TestCase):
    def test_denies_rm_rf_on_absolute_paths(self):
        for cmd in [
            "rm -rf /",
            "rm -rf /Users/brian/Code",
            "rm -fr /usr/local",
            "rm -r -f /etc",
            "rm -Rf /opt",
            "rm --recursive --force /var",
            "sudo rm -rf /Library",
            "/bin/rm -rf /Applications",
            "rm -rf ~/Code",
            "rm -rf ~",
            "cd /tmp && rm -rf /Users/brian",
            "echo hi; rm -rf /private/var",
        ]:
            with self.subTest(cmd=cmd):
                self.assertEqual(decision(cmd), "deny")

    def test_denies_tmp_outside_claude_501(self):
        for cmd in [
            "rm -rf /private/tmp",
            "rm -rf /tmp",
            "rm -rf /private/tmp/other",
            f"rm -rf /private/tmp/claude-{UID + 1}/x",
            f"rm -rf /private/tmp/claude-{UID}",
            f"rm -rf /private/tmp/claude-{UID}/",
            f"rm -rf /tmp/claude-{UID}",
            f"rm -rf /private/tmp/claude-{UID}/../../etc",
            f"rm -rf /private/tmp/claude-{UID}/x /Users/brian",
        ]:
            with self.subTest(cmd=cmd):
                self.assertEqual(decision(cmd), "deny")

    def test_allows_paths_inside_claude_501(self):
        for cmd in [
            f"rm -rf /private/tmp/claude-{UID}/scratch",
            f"rm -rf /tmp/claude-{UID}/scratch",
            f"rm -rf /private/tmp/claude-{UID}/a/b /private/tmp/claude-{UID}/c",
            f"rm -rf /private/tmp/claude-{UID}/*",
            f'rm -rf "/private/tmp/claude-{UID}/with space"',
        ]:
            with self.subTest(cmd=cmd):
                self.assertIsNone(decision(cmd))

    def test_ignores_other_commands(self):
        for cmd in [
            "ls -la /",
            "rm /tmp/file",
            "rm -r /tmp/dir",
            "rm -f /tmp/file",
            "rm -rf tmp/build",
            "git rm -rf --cached /x",
            "echo 'rm -rf /'",
        ]:
            with self.subTest(cmd=cmd):
                self.assertIsNone(decision(cmd))


if __name__ == "__main__":
    unittest.main()
