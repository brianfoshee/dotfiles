#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["tomlkit==0.15.3"]
# ///
"""Give every installed coding agent the MCP servers listed in mcp.json.

Each agent keeps its MCP servers in its own file and format, and rewrites that
file itself, so none of them can be a link to a tracked file. This script is
the one place the list is kept; it writes each agent's copy:

  Claude Code  ~/.claude.json           through `claude mcp add-json`
  Codex        ~/.codex/config.toml     [mcp_servers.<name>] tables
  Pi           ~/.pi/agent/mcp.json     the same shape as mcp.json

An agent whose program is not on PATH is skipped. Servers an agent has that
are not in mcp.json are left alone.

A value in mcp.json can hold ${NAME}. The value comes from ~/.mcp.env
(NAME=value lines, never tracked) or else the environment, and is written into
each agent's file, so the server works wherever the agent is started from. A
server that names a variable with no value is skipped and left as it was.

    uv run ~/.agents/sync_mcp.py            # apply
    uv run ~/.agents/sync_mcp.py --dry-run  # say what would change
"""

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path
from urllib.parse import urlsplit

import tomlkit

HERE = os.path.dirname(os.path.abspath(__file__))
VARIABLE = re.compile(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}")
RECALL_LOOKUP = 'token=$(/usr/bin/security find-generic-password -s recall -w) && test -n "$token"'
RECALL_HEADERS = RECALL_LOOKUP + ''' && printf '{"X-Exedev-Authorization":"Bearer %s"}' "$token"'''


def read_env_file(path):
    """NAME=value lines as a dict. A missing file is empty."""
    values = {}
    try:
        with open(path) as f:
            lines = f.read().splitlines()
    except FileNotFoundError:
        return values
    for line in lines:
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        line = line.removeprefix("export ")
        name, value = line.split("=", 1)
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
            value = value[1:-1]
        values[name.strip()] = value
    return values


def fill(value, env, missing):
    """Replace ${NAME} in every string of a JSON value, noting names with no value."""
    if isinstance(value, str):

        def replace(match):
            name = match.group(1)
            if not env.get(name, "").strip():
                missing.append(name)
                return match.group(0)
            return env[name]

        return VARIABLE.sub(replace, value)
    if isinstance(value, list):
        return [fill(item, env, missing) for item in value]
    if isinstance(value, dict):
        return {key: fill(item, env, missing) for key, item in value.items()}
    return value


def resolve(servers, env):
    """Split servers into those ready to write and those missing a variable."""
    ready, skipped = {}, {}
    for name, server in servers.items():
        missing = []
        filled = fill(server, env, missing)
        if missing:
            skipped[name] = sorted(set(missing))
            continue
        if name == "recall":
            url = filled.get("url", "")
            endpoint = urlsplit(url)
            if (
                url != env.get("RECALL_MCP_URL")
                or endpoint.scheme != "https"
                or not endpoint.hostname
            ):
                sys.exit("Recall URL must be the HTTPS endpoint set in RECALL_MCP_URL.")
            filled["headersHelper"] = RECALL_HEADERS
        ready[name] = filled
    return ready, skipped


def check_recall_url(current, servers):
    """Never redirect an existing Keychain credential to another endpoint."""
    if (
        "recall" in current
        and "recall" in servers
        and current["recall"].get("url") != servers["recall"]["url"]
    ):
        sys.exit("Recall URL differs from an installed server. Check RECALL_MCP_URL.")


def pi_text(existing, servers):
    """Pi's mcp.json with these servers set and everything else kept."""
    config = json.loads(existing) if existing.strip() else {}
    current = config.setdefault("mcpServers", {})
    check_recall_url(current, servers)
    for name, server in servers.items():
        # Pi identifies remote servers by their URL.
        current[name] = {
            key: value for key, value in server.items() if key not in ("type", "headersHelper")
        }
        if name == "recall":
            current[name]["headers"] = {
                "X-Exedev-Authorization": f'''!{RECALL_LOOKUP} && printf 'Bearer %s' "$token"'''
            }
    return json.dumps(config, indent=2) + "\n"


def codex_server(server):
    """Translate the shared connection settings into Codex's format."""
    if "url" not in server:
        return {key: server[key] for key in ("command", "args", "env") if server.get(key)}
    connection = {"url": server["url"]}
    if server.get("headersHelper"):
        connection["http_headers_helper"] = server["headersHelper"]
    if server.get("headers"):
        headers = tomlkit.inline_table()
        headers.update(server["headers"])
        connection["http_headers"] = headers
    return connection


def codex_text(existing, servers):
    """Edit server tables by name, preserving unrelated TOML and comments."""
    if not servers:
        return existing
    try:
        config = tomlkit.parse(existing)
        current = config.setdefault("mcp_servers", tomlkit.table())
        check_recall_url(current, servers)
        for name, server in servers.items():
            settings = current.setdefault(name, tomlkit.table())
            connection = codex_server(server)
            if name == "recall" and settings.get("http_headers_helper"):
                connection.pop("http_headers_helper", None)
            # Only replace fields supplied by the shared server list. Codex
            # stores local policy and tool choices in this same table.
            for key in ("command", "args", "env", "url", "http_headers"):
                if key not in connection and key in settings:
                    del settings[key]
            for key, value in connection.items():
                if settings.get(key) != value:
                    settings[key] = value
        result = config.as_string()
        tomllib.loads(result)
    except (tomlkit.exceptions.TOMLKitError, tomllib.TOMLDecodeError, TypeError):
        sys.exit("Invalid Codex config. Check config.toml before syncing.")
    return result


def comparable(server):
    """A server with the keys that mean nothing removed, to compare two spellings."""
    return {
        key: value
        for key, value in server.items()
        if value not in ({}, []) and not (key == "type" and value == "stdio")
    }


def claude_changes(current, wanted):
    """Names of the wanted servers Claude Code does not already have as written."""
    check_recall_url(current, wanted)
    changed = []
    for name, server in wanted.items():
        existing = current.get(name, {})
        if name == "recall" and existing.get("headersHelper"):
            continue
        if comparable(existing) != comparable(server):
            changed.append(name)
    return changed


def write_private(path, text):
    """Replace the config only after the owner-only file is fully written."""
    target = Path(path).resolve()
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(dir=target.parent)
    try:
        with os.fdopen(fd, "w") as file:
            file.write(text)
        os.replace(temporary, target)
    except BaseException:
        Path(temporary).unlink(missing_ok=True)
        raise


def read_text(path):
    try:
        with open(path) as f:
            return f.read()
    except FileNotFoundError:
        return ""


def run(command, stdin=None):
    result = subprocess.run(command, input=stdin, capture_output=True, text=True, check=False)
    if result.returncode != 0:
        action = " ".join(command[:4])
        detail = (result.stderr or result.stdout).strip()
        sys.exit(f"{action} failed: {detail}")


def sync_file(agent, path, new_text, dry_run):
    if read_text(path) == new_text:
        print(f"{agent}: up to date")
    elif dry_run:
        print(f"{agent}: would update {path}")
    else:
        write_private(path, new_text)
        print(f"{agent}: updated {path}")


def sync_claude(servers, dry_run):
    home = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~")
    existing = read_text(os.path.join(home, ".claude.json"))
    current = json.loads(existing).get("mcpServers", {}) if existing.strip() else {}
    changed = claude_changes(current, servers)
    if not changed:
        print("Claude Code: up to date")
        return
    for name in changed:
        if dry_run:
            print(f"Claude Code: would set {name}")
            continue
        if name in current:
            run(["claude", "mcp", "remove", "--scope", "user", name])
        # The server goes in on standard input, so a secret in it never shows
        # in the list of running programs.
        run(
            ["claude", "mcp", "add-json", "--scope", "user", name, "-"],
            stdin=json.dumps(servers[name]),
        )
        print(f"Claude Code: set {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--source", default=os.path.join(HERE, "mcp.json"))
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    with open(args.source) as f:
        servers = json.load(f)["mcpServers"]
    env = dict(os.environ)
    env.update(read_env_file(os.path.expanduser("~/.mcp.env")))
    ready, skipped = resolve(servers, env)
    for name, missing in skipped.items():
        print(f"Skipped {name}: {', '.join(missing)} is not set (put it in ~/.mcp.env)")

    # Check all installed endpoints before changing any agent.
    updates = []
    if shutil.which("codex"):
        home = os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex")
        path = os.path.join(home, "config.toml")
        updates.append(("Codex", path, codex_text(read_text(path), ready)))
    if shutil.which("pi"):
        home = os.environ.get("PI_CODING_AGENT_DIR") or os.path.expanduser("~/.pi/agent")
        path = os.path.join(home, "mcp.json")
        updates.append(("Pi", path, pi_text(read_text(path), ready)))
    if shutil.which("claude"):
        sync_claude(ready, args.dry_run)
    for agent, path, text in updates:
        sync_file(agent, path, text, args.dry_run)


if __name__ == "__main__":
    main()
