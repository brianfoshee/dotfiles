#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["tomlkit==0.15.3"]
# ///
"""Tests for sync_mcp.py. Run: uv run ~/.agents/test_sync_mcp.py"""

import json
import os
import stat
import subprocess
import sys
import tempfile
import tomllib
import unittest
from pathlib import Path

import sync_mcp

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "sync_mcp.py")

STDIO = {"command": "docker", "args": ["run", "-i", "img"], "env": {"TOKEN": "abc"}}
HTTP = {"type": "http", "url": "https://example.com/mcp", "headers": {"X-Key": "v"}}
RECALL_URL = "https://example.invalid/mcp"


class RecallTest(unittest.TestCase):
    def test_existing_helpers_for_the_same_url_stay_in_place(self):
        ready, _ = sync_mcp.resolve(
            {"recall": {"type": "http", "url": "${RECALL_MCP_URL}"}},
            {"RECALL_MCP_URL": RECALL_URL},
        )
        current = {"recall": {"type": "http", "url": RECALL_URL, "headersHelper": "my-helper"}}
        self.assertEqual(sync_mcp.claude_changes(current, ready), [])
        config = f'[mcp_servers.recall]\nurl = "{RECALL_URL}"\nhttp_headers_helper = "my-helper"\n'
        self.assertEqual(sync_mcp.codex_text(config, ready), config)

    def test_rejects_an_insecure_or_overridden_url(self):
        for url in ("http://example.invalid/mcp", "https:///mcp", "https://other.invalid/mcp"):
            with self.subTest(url=url), self.assertRaisesRegex(SystemExit, "Recall URL"):
                sync_mcp.resolve(
                    {"recall": {"url": url}},
                    {"RECALL_MCP_URL": RECALL_URL if "other" in url else url},
                )

    def test_tracked_server_uses_keychain_at_connection_time(self):
        servers = json.loads((Path(HERE) / "mcp.json").read_text())["mcpServers"]
        self.assertEqual(servers["recall"]["url"], "${RECALL_MCP_URL}")
        ready, _ = sync_mcp.resolve(servers, {"RECALL_MCP_URL": RECALL_URL})
        recall = ready["recall"]
        helper = recall["headersHelper"]
        self.assertNotIn("headers", recall)
        self.assertEqual(recall["url"], RECALL_URL)
        codex = sync_mcp.codex_text("", ready)
        settings = tomllib.loads(codex)["mcp_servers"]["recall"]
        self.assertEqual(settings, {"url": RECALL_URL, "http_headers_helper": helper})
        self.assertEqual(sync_mcp.codex_text(codex, ready), codex)
        pi = json.loads(sync_mcp.pi_text("", ready))["mcpServers"]["recall"]
        self.assertNotIn("headersHelper", pi)
        value = pi["headers"]["X-Exedev-Authorization"]
        self.assertTrue(value.startswith("!"))
        self.assertEqual(
            json.loads(self.render(helper)), {"X-Exedev-Authorization": "Bearer sample"}
        )
        self.assertEqual(self.render(value[1:]).strip(), "Bearer sample")

    def render(self, command):
        lookup = "/usr/bin/security find-generic-password -s recall -w"
        self.assertIn(lookup, command)
        # Exercise the shell formatting without contacting the user's Keychain.
        result = subprocess.run(
            ["/bin/sh", "-c", command.replace(lookup, "printf sample")],
            capture_output=True,
            text=True,
            check=True,
        )
        self.assertEqual(result.stderr, "")
        return result.stdout


class ResolveTest(unittest.TestCase):
    def test_blank_values_leave_existing_servers_alone(self):
        servers = {"recall": {"url": "${RECALL_MCP_URL}"}}
        ready, skipped = sync_mcp.resolve(servers, {"RECALL_MCP_URL": ""})
        self.assertEqual(ready, {})
        self.assertEqual(skipped, {"recall": ["RECALL_MCP_URL"]})

    def test_fills_variables_anywhere_in_a_server(self):
        servers = {
            "a": {
                "command": "docker",
                "args": ["-e", "${HOST}"],
                "env": {"TOKEN": "Bearer ${TOKEN}"},
            }
        }
        ready, skipped = sync_mcp.resolve(servers, {"HOST": "h", "TOKEN": "t"})
        self.assertEqual(ready["a"]["args"], ["-e", "h"])
        self.assertEqual(ready["a"]["env"], {"TOKEN": "Bearer t"})
        self.assertEqual(skipped, {})

    def test_skips_a_server_whose_variable_is_not_set(self):
        servers = {
            "needs": {"type": "http", "url": "${MISSING_URL}"},
            "fine": {"type": "http", "url": "https://example.com"},
        }
        ready, skipped = sync_mcp.resolve(servers, {})
        self.assertEqual(list(ready), ["fine"])
        self.assertEqual(skipped, {"needs": ["MISSING_URL"]})

    def test_reads_values_from_an_env_file(self):
        with tempfile.NamedTemporaryFile("w", suffix=".env", delete=False) as f:
            f.write("# a comment\n\nA=1\nexport B='two words'\nC=\"x=y\"\n")
        self.addCleanup(os.unlink, f.name)
        self.assertEqual(sync_mcp.read_env_file(f.name), {"A": "1", "B": "two words", "C": "x=y"})

    def test_a_missing_env_file_is_empty(self):
        self.assertEqual(sync_mcp.read_env_file("/nonexistent/mcp.env"), {})


class PiTest(unittest.TestCase):
    def test_writes_servers_without_the_type_key(self):
        out = json.loads(sync_mcp.pi_text("", {"s": STDIO, "h": HTTP}))
        self.assertEqual(out["mcpServers"]["s"], STDIO)
        self.assertEqual(
            out["mcpServers"]["h"],
            {"url": "https://example.com/mcp", "headers": {"X-Key": "v"}},
        )

    def test_keeps_servers_and_keys_it_does_not_manage(self):
        existing = json.dumps(
            {"mcpServers": {"mine": {"command": "x"}, "s": {"command": "old"}}, "other": 1}
        )
        out = json.loads(sync_mcp.pi_text(existing, {"s": STDIO}))
        self.assertEqual(out["mcpServers"]["mine"], {"command": "x"})
        self.assertEqual(out["mcpServers"]["s"], STDIO)
        self.assertEqual(out["other"], 1)


class CodexTest(unittest.TestCase):
    def test_preserves_local_policy_when_the_connection_changes(self):
        existing = (
            "[mcp_servers.docs]\n"
            'command = "old"\nargs = ["old"]\n'
            "enabled = false # disabled here\n"
            'enabled_tools = ["read"]\ndisabled_tools = ["delete"]\n'
            "tool_timeout_sec = 45\n"
            "[mcp_servers.docs.env]\nOLD = 'remove'\n"
            "[mcp_servers.docs.tools.read]\napproval_mode = 'prompt'\n"
        )
        out = sync_mcp.codex_text(existing, {"docs": HTTP})
        settings = tomllib.loads(out)["mcp_servers"]["docs"]
        self.assertEqual(
            settings,
            {
                "url": HTTP["url"],
                "http_headers": HTTP["headers"],
                "enabled": False,
                "enabled_tools": ["read"],
                "disabled_tools": ["delete"],
                "tool_timeout_sec": 45,
                "tools": {"read": {"approval_mode": "prompt"}},
            },
        )
        self.assertIn("# disabled here", out)
        self.assertEqual(sync_mcp.codex_text(out, {"docs": HTTP}), out)
        reverted = sync_mcp.codex_text(out, {"docs": STDIO})
        settings = tomllib.loads(reverted)["mcp_servers"]["docs"]
        self.assertNotIn("url", settings)
        self.assertNotIn("http_headers", settings)
        self.assertFalse(settings["enabled"])
        self.assertEqual(settings["env"], STDIO["env"])

    def test_updates_quoted_names_and_preserves_unrelated_text(self):
        existing = (
            'model = "m" # keep this\n'
            '[mcp_servers."grafana"]\ncommand = "old"\n'
            "[mcp_servers.'grafana'.env]\nOLD = '1'\n"
            '[mcp_servers.dotfiles-statusline]\ncommand = "python3"\n'
        )
        out = sync_mcp.codex_text(existing, {"grafana": STDIO})
        servers = tomllib.loads(out)["mcp_servers"]
        self.assertEqual(servers["grafana"], STDIO)
        self.assertEqual(servers["dotfiles-statusline"], {"command": "python3"})
        self.assertIn('model = "m" # keep this', out)
        self.assertEqual(sync_mcp.codex_text(out, {"grafana": STDIO}), out)

    def test_writes_stdio_and_http_tables(self):
        out = sync_mcp.codex_text("", {"s": STDIO, "h": HTTP})
        self.assertIn('[mcp_servers.s]\ncommand = "docker"\nargs = ["run", "-i", "img"]\n', out)
        self.assertIn('[mcp_servers.s.env]\nTOKEN = "abc"\n', out)
        self.assertEqual(
            tomllib.loads(out)["mcp_servers"]["h"],
            {"url": HTTP["url"], "http_headers": HTTP["headers"]},
        )

    def test_replaces_its_own_tables_and_keeps_the_rest(self):
        existing = (
            'model = "m"\n\n'
            "[mcp_servers.s]\n"
            'command = "old"\n\n'
            "[mcp_servers.s.env]\n"
            'OLD = "1"\n\n'
            "[mcp_servers.mine]\n"
            'command = "keep"\n\n'
            '[projects."/tmp/x"]\n'
            'trust_level = "trusted"\n'
        )
        out = sync_mcp.codex_text(existing, {"s": STDIO})
        self.assertNotIn("old", out)
        self.assertNotIn("OLD", out)
        self.assertEqual(out.count("[mcp_servers.s]"), 1)
        self.assertIn('[mcp_servers.mine]\ncommand = "keep"\n', out)
        self.assertIn('[projects."/tmp/x"]\ntrust_level = "trusted"\n', out)
        self.assertTrue(out.startswith('model = "m"\n'))

    def test_running_twice_changes_nothing(self):
        once = sync_mcp.codex_text('model = "m"\n', {"s": STDIO, "h": HTTP})
        self.assertEqual(sync_mcp.codex_text(once, {"s": STDIO, "h": HTTP}), once)

    def test_quotes_a_name_that_is_not_a_bare_key(self):
        out = sync_mcp.codex_text("", {"a.b": {"command": "x"}})
        self.assertIn('[mcp_servers."a.b"]\n', out)
        self.assertEqual(sync_mcp.codex_text(out, {"a.b": {"command": "x"}}), out)


class ClaudeTest(unittest.TestCase):
    def test_names_only_the_servers_that_differ(self):
        current = {
            "same": {"type": "stdio", "command": "docker", "args": [], "env": {}},
            "changed": {"type": "http", "url": "https://old.example"},
        }
        wanted = {
            "same": {"command": "docker"},
            "changed": {"type": "http", "url": "https://new.example"},
            "new": {"command": "x"},
        }
        self.assertEqual(sync_mcp.claude_changes(current, wanted), ["changed", "new"])


class PrivateFileTest(unittest.TestCase):
    def test_failed_write_leaves_previous_config_intact(self):
        with tempfile.TemporaryDirectory() as home:
            path = Path(home) / "config.toml"
            path.write_text("original")
            with self.assertRaises(UnicodeEncodeError):
                sync_mcp.write_private(path, "invalid\ud800")
            self.assertEqual(path.read_text(), "original")
            self.assertEqual(list(path.parent.iterdir()), [path])


class CommandLineTest(unittest.TestCase):
    """Runs the script against throwaway homes, with stand-ins for the agents'
    own programs that record how they were called."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = self.tmp.name
        self.bin = os.path.join(self.home, "bin")
        os.mkdir(self.bin)
        self.calls = os.path.join(self.home, "calls.log")
        self.source = os.path.join(self.home, "mcp.json")
        with open(self.source, "w") as f:
            json.dump(
                {
                    "mcpServers": {
                        "docs": {"type": "http", "url": "https://example.com/mcp"},
                        "secret": {"command": "run", "env": {"TOKEN": "${TOKEN}"}},
                    }
                },
                f,
            )

    def stub(self, name):
        path = os.path.join(self.bin, name)
        with open(path, "w") as f:
            f.write(
                f'#!/bin/bash\necho "{name} $*" >>"{self.calls}"\n'
                f'if [ ! -t 0 ]; then sed "s/^/{name} stdin: /" >>"{self.calls}"; fi\n'
            )
        os.chmod(path, os.stat(path).st_mode | stat.S_IEXEC)

    def run_sync(self, *args, **env):
        full_env = {
            "PATH": self.bin + ":/usr/bin:/bin",
            "HOME": self.home,
            "CLAUDE_CONFIG_DIR": os.path.join(self.home, "claude"),
            "CODEX_HOME": os.path.join(self.home, "codex"),
            "PI_CODING_AGENT_DIR": os.path.join(self.home, "pi"),
        }
        full_env.update(env)
        return subprocess.run(
            [sys.executable, SCRIPT, "--source", self.source, *args],
            check=False,
            env=full_env,
            capture_output=True,
            text=True,
            stdin=subprocess.DEVNULL,
        )

    def read_calls(self):
        if not os.path.exists(self.calls):
            return ""
        with open(self.calls) as f:
            return f.read()

    def test_changed_recall_url_stops_before_any_agent_is_updated(self):
        Path(self.source).write_text(
            json.dumps({"mcpServers": {"recall": {"type": "http", "url": "${RECALL_MCP_URL}"}}})
        )
        for agent in ("claude", "codex", "pi"):
            self.stub(agent)
        for agent, file in (
            ("claude", ".claude.json"),
            ("codex", "config.toml"),
            ("pi", "mcp.json"),
        ):
            with self.subTest(agent=agent):
                path = Path(self.home) / agent / file
                path.parent.mkdir(exist_ok=True)
                old_url = "https://original.invalid/mcp"
                original = (
                    f'[mcp_servers.recall]\nurl = "{old_url}"\n'
                    if agent == "codex"
                    else json.dumps({"mcpServers": {"recall": {"url": old_url}}})
                )
                path.write_text(original)
                for args in [("--dry-run",), ()]:
                    result = self.run_sync(*args, RECALL_MCP_URL=RECALL_URL)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("Recall URL", result.stderr)
                    self.assertNotIn(RECALL_URL, result.stderr)
                    self.assertNotIn(old_url, result.stderr)
                    self.assertEqual(path.read_text(), original)
                    self.assertEqual(result.stdout, "")
                path.unlink()

    def test_invalid_codex_config_is_left_intact(self):
        self.stub("codex")
        os.mkdir(os.path.join(self.home, "codex"))
        path = os.path.join(self.home, "codex", "config.toml")
        invalid = '[mcp_servers.docs]\nurl = "unfinished\n'
        with open(path, "w") as f:
            f.write(invalid)
        result = self.run_sync(TOKEN="t")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Invalid Codex config", result.stderr)
        self.assertNotIn("unfinished", result.stderr)
        with open(path) as f:
            self.assertEqual(f.read(), invalid)

    def test_skips_agents_that_are_not_installed(self):
        result = self.run_sync(TOKEN="t")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        self.assertEqual(self.read_calls(), "")
        self.assertFalse(os.path.exists(os.path.join(self.home, "pi")))
        self.assertFalse(os.path.exists(os.path.join(self.home, "codex")))

    def test_gives_every_installed_agent_the_servers(self):
        for name in ("claude", "codex", "pi"):
            self.stub(name)
        result = self.run_sync(TOKEN="t")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        with open(os.path.join(self.home, "pi", "mcp.json")) as f:
            pi = json.load(f)["mcpServers"]
        self.assertEqual(pi["docs"], {"url": "https://example.com/mcp"})
        self.assertEqual(pi["secret"]["env"], {"TOKEN": "t"})
        with open(os.path.join(self.home, "codex", "config.toml")) as f:
            codex = f.read()
        self.assertIn('[mcp_servers.docs]\nurl = "https://example.com/mcp"\n', codex)
        self.assertIn('[mcp_servers.secret.env]\nTOKEN = "t"\n', codex)
        calls = self.read_calls()
        self.assertIn("claude mcp add-json --scope user docs -\n", calls)
        self.assertIn('claude stdin: {"type": "http", "url": "https://example.com/mcp"}', calls)
        self.assertIn("claude mcp add-json --scope user secret -\n", calls)

    def test_files_holding_secrets_are_private(self):
        self.stub("pi")
        self.stub("codex")
        self.run_sync(TOKEN="t")
        for path in ("pi/mcp.json", "codex/config.toml"):
            mode = stat.S_IMODE(os.stat(os.path.join(self.home, path)).st_mode)
            self.assertEqual(mode, 0o600, path)

    def test_leaves_claude_alone_when_nothing_changed(self):
        self.stub("claude")
        os.mkdir(os.path.join(self.home, "claude"))
        with open(os.path.join(self.home, "claude", ".claude.json"), "w") as f:
            json.dump(
                {
                    "mcpServers": {
                        "docs": {"type": "http", "url": "https://example.com/mcp"},
                        "secret": {"type": "stdio", "command": "run", "env": {"TOKEN": "t"}},
                    }
                },
                f,
            )
        result = self.run_sync(TOKEN="t")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.read_calls(), "")

    def test_a_server_with_an_unset_variable_is_left_as_it_was(self):
        for name in ("claude", "pi"):
            self.stub(name)
        os.mkdir(os.path.join(self.home, "pi"))
        with open(os.path.join(self.home, "pi", "mcp.json"), "w") as f:
            json.dump({"mcpServers": {"secret": {"command": "earlier"}}}, f)
        result = self.run_sync()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Skipped secret: TOKEN is not set", result.stdout)
        with open(os.path.join(self.home, "pi", "mcp.json")) as f:
            pi = json.load(f)["mcpServers"]
        self.assertEqual(pi["secret"], {"command": "earlier"})
        self.assertNotIn("secret", self.read_calls())

    def test_reads_variables_from_the_env_file(self):
        self.stub("pi")
        with open(os.path.join(self.home, ".mcp.env"), "w") as f:
            f.write("TOKEN=from-file\n")
        self.run_sync()
        with open(os.path.join(self.home, "pi", "mcp.json")) as f:
            pi = json.load(f)["mcpServers"]
        self.assertEqual(pi["secret"]["env"], {"TOKEN": "from-file"})

    def test_dry_run_changes_nothing(self):
        for name in ("claude", "codex", "pi"):
            self.stub(name)
        result = self.run_sync("--dry-run", TOKEN="tok-123")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.read_calls(), "")
        self.assertFalse(os.path.exists(os.path.join(self.home, "pi")))
        self.assertIn("Pi: would update", result.stdout)
        self.assertNotIn("tok-123", result.stdout)

    def test_the_tracked_server_list_is_valid(self):
        with open(os.path.join(HERE, "mcp.json")) as f:
            servers = json.load(f)["mcpServers"]
        for name, server in servers.items():
            self.assertTrue("command" in server or "url" in server, name)


if __name__ == "__main__":
    unittest.main()
