import json
import re
import subprocess
import tempfile
import unittest
from pathlib import Path


class ClaudeStatuslineTest(unittest.TestCase):
    def test_missing_effort_is_successful(self):
        with tempfile.TemporaryDirectory() as cwd:
            result = subprocess.run(
                [Path(__file__).resolve().parents[1] / "claude/statusline.sh"],
                input=json.dumps(
                    {
                        "workspace": {"current_dir": cwd},
                        "model": {"display_name": "GPT"},
                        "context_window": {"used_percentage": 80},
                    }
                ),
                text=True,
                capture_output=True,
                check=False,
            )
            self.assertEqual(result.stderr, "")
            self.assertTrue(
                re.sub(r"\033\[[0-9;]*m", "", result.stdout).endswith("] GPT·80%")
            )
            self.assertEqual(result.returncode, 0)
