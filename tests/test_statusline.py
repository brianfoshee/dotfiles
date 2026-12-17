import json
import os
import pwd
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

PROVIDER = Path(__file__).resolve().parents[1] / "codex/statusline.py"


def footer(cwd, percentage=None, effort=None):
    thread = {
        "workspace": {"cwd": str(cwd)},
        "model": {"display_name": "GPT (1M context)", "reasoning_level": effort},
        "usage": {"context": {"used_percentage": percentage}},
    }
    request = {
        "jsonrpc": "2.0",
        "id": 1,
        "method": "resources/read",
        "params": {
            "uri": "ui://dotfiles-statusline/footer",
            "_meta": {"com.openai/codex-statusline-state": {"thread": thread}},
        },
    }
    response = subprocess.run(
        [sys.executable, PROVIDER],
        input=json.dumps(request) + "\n",
        capture_output=True,
        text=True,
        check=True,
    )
    if response.stderr:
        raise AssertionError(response.stderr)
    (resource,) = json.loads(response.stdout)["result"]["contents"]
    return json.loads(resource["text"])["children"]


def plain_text(children):
    return "".join(
        c if isinstance(c, str) else plain_text(c["children"]) for c in children
    )


class StatuslineTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.cwd = Path(directory.name) / "two  spaces"
        self.cwd.mkdir()

    def git(self, *args):
        return subprocess.check_output(
            ["git", *args],
            cwd=self.cwd,
            text=True,
            env={**os.environ, "GIT_CONFIG_GLOBAL": os.devnull},
        ).strip()

    def test_outside_git_without_usage_or_effort(self):
        user = pwd.getpwuid(os.geteuid()).pw_name
        self.assertEqual(
            plain_text(footer(self.cwd)), f"{user} ➜ [{self.cwd}] GPT (1M)·0%"
        )

    def test_branch_dirty_and_detached_head(self):
        self.git("init", "-q", "-b", "topic")
        self.assertIn(":topic]", plain_text(footer(self.cwd)))
        (self.cwd / "new").touch()
        children = footer(self.cwd, 27.5, "high")
        self.assertTrue(plain_text(children).endswith(":topic.] GPT (1M)·27%·high"))
        self.assertIn(
            {"type": "text", "props": {"color": "cyan"}, "children": ["."]}, children
        )
        self.git("add", "new")
        self.git(
            "-c",
            "user.name=Test",
            "-c",
            "user.email=test@example.org",
            "commit",
            "-qm",
            "Initial",
        )
        self.git("checkout", "-q", "--detach")
        self.assertIn(
            f":{self.git('rev-parse', '--short', 'HEAD')}]",
            plain_text(footer(self.cwd)),
        )

    def test_context_thresholds(self):
        for used, color in [
            (49.9, "green"),
            (50, "yellow"),
            (79.9, "yellow"),
            (80, "red"),
        ]:
            with self.subTest(used=used):
                self.assertIn(
                    {
                        "type": "text",
                        "props": {"color": color},
                        "children": [f"{int(used)}%"],
                    },
                    footer(self.cwd, used),
                )


class InstallTest(unittest.TestCase):
    def test_existing_settings_and_repeat_install(self):
        import shutil
        import tomllib

        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            repo = home / ".dotfiles"
            for file in (
                "agents/shared.md",
                "agents/roles/personal.md",
                "claude/settings.json.example",
                "codex/config.toml.example",
                "codex/statusline.py",
                "gitconfig",
                "gitconfig.local.example",
                "install.sh",
            ):
                (repo / file).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(PROVIDER.parents[1] / file, repo / file)

            config = repo / "codex/config.toml"
            config.write_text('[tui]\ntheme = "dark"\n')

            def install():
                subprocess.run(
                    [repo / "install.sh"],
                    env={**os.environ, "HOME": directory, "DOTFILES_ROLE": "personal"},
                    check=True,
                    stdout=subprocess.PIPE,
                )
                return config.read_text()

            first = install()
            settings = tomllib.loads(first)
            self.assertEqual(settings["tui"]["theme"], "dark")
            selection = settings["tui"]["status_line_provider"]
            self.assertEqual(
                selection, {"server": "dotfiles-statusline", "tool": "statusline"}
            )
            server = settings["mcp_servers"][selection["server"]]
            self.assertTrue(
                Path(server["args"][-1]).samefile(repo / "codex/statusline.py")
            )
            self.assertEqual(install(), first)
