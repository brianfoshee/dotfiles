"""A Codex statusline provider using newline-delimited MCP over stdio."""

import json
import os
import pwd
import re
import subprocess
import sys

URI = "ui://dotfiles-statusline/footer"
TOOL = {
    "name": "statusline",
    "title": "Dotfiles statusline",
    "description": "Show the workspace, Git status, model, context usage and effort.",
    "inputSchema": {"type": "object", "properties": {}},
    "_meta": {
        "openai/ui": {"entrypoints": [{"type": "statusline", "resourceUri": URI}]}
    },
}


def git_status(cwd):
    def git(*args):
        return subprocess.check_output(
            ["git", "--no-optional-locks", *args],
            cwd=cwd,
            stderr=subprocess.DEVNULL,
            text=True,
            errors="replace",
            timeout=2,
        )

    try:
        lines = git("status", "--porcelain=v2", "--branch").splitlines()
        branch = ""
        for line in lines:
            if line.startswith("# branch.head "):
                branch = line.removeprefix("# branch.head ")
                if branch == "(detached)":
                    branch = git("rev-parse", "--short", "HEAD").strip()
            elif not line.startswith("# "):
                return branch, True
        return branch, False
    except (OSError, subprocess.SubprocessError):
        return "", False


def text(value, color, bold=False):
    props = {"color": color}
    if bold:
        props["weight"] = "bold"
    return {"type": "text", "props": props, "children": [value]}


def render(state):
    """Mirror claude/statusline.sh for the displayed thread."""
    thread = state.get("thread", {})
    cwd = thread.get("workspace", {}).get("cwd") or os.getcwd()
    home = os.path.expanduser("~")
    path = "~" + cwd[len(home) :] if cwd == home or cwd.startswith(home + "/") else cwd
    branch, dirty = git_status(cwd)
    model = thread.get("model", {})
    name = re.sub(r" context\)$", ")", model.get("display_name") or "Codex")
    context = thread.get("usage", {}).get("context", {})
    used = int(context.get("used_percentage") or 0)
    color = "red" if used >= 80 else "yellow" if used >= 50 else "green"

    children = [
        text(pwd.getpwuid(os.geteuid()).pw_name, "white"),
        " ➜ ",
        text("[" + path, "blue", bold=True),
    ]
    if branch:
        children.extend([text(":", "black", bold=True), text(branch, "red", bold=True)])
        if dirty:
            children.append(text(".", "cyan"))
    dot = text("·", "white", bold=True)
    children.extend(
        [text("]", "blue", bold=True), " ", name, dot, text(f"{used}%", color)]
    )
    if effort := model.get("reasoning_level"):
        children.extend([dot, effort])
    return {
        "type": "text",
        "props": {"preserveWhitespace": True},
        "children": children,
    }


def respond(method, params):
    if method == "initialize":
        return {
            "protocolVersion": "2025-06-18",
            "capabilities": {"tools": {}, "resources": {}},
            "serverInfo": {"name": "dotfiles-statusline", "version": "1.0"},
        }
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [TOOL]}
    if method == "tools/call":
        if params.get("name") != TOOL["name"]:
            raise ValueError("Unknown tool name")
        return {
            "content": [{"type": "text", "text": f"The statusline resource is {URI}."}]
        }
    if method == "resources/list":
        return {
            "resources": [
                {"name": "footer", "uri": URI, "mimeType": "application/json"}
            ]
        }
    if method == "resources/templates/list":
        return {"resourceTemplates": []}
    if method == "resources/read":
        if params.get("uri") != URI:
            raise ValueError("Unknown resource URI")
        state = params.get("_meta", {}).get("com.openai/codex-statusline-state", {})
        return {
            "contents": [
                {
                    "uri": URI,
                    "mimeType": "application/json",
                    "text": json.dumps(render(state), ensure_ascii=False),
                }
            ]
        }
    raise KeyError(method)


def main():
    for line in sys.stdin.buffer:
        reply = {"jsonrpc": "2.0", "id": None}
        try:
            request = json.loads(line)
            if not isinstance(request, dict) or not isinstance(
                request.get("method"), str
            ):
                reply["error"] = {"code": -32600, "message": "Invalid request"}
            elif "id" not in request:
                continue
            else:
                reply["id"] = request["id"]
                reply["result"] = respond(request["method"], request.get("params", {}))
        except json.JSONDecodeError:
            reply["error"] = {"code": -32700, "message": "Parse error"}
        except KeyError:
            reply["error"] = {"code": -32601, "message": "Method not found"}
        except (TypeError, ValueError, AttributeError):
            reply["error"] = {"code": -32602, "message": "Invalid parameters"}
        print(json.dumps(reply), flush=True)


if __name__ == "__main__":
    main()
