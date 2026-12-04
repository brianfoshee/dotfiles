#!/usr/bin/env python3
"""PreToolUse hook for Bash: denies `rm` with both recursive and force flags
on any absolute or ~ path, except paths strictly inside /private/tmp/claude-<uid>/,
where Claude Code keeps its scratchpads. That directory itself stays protected
because other running sessions keep their scratchpads in it."""
import json
import os
import re
import shlex
import sys

ALLOWED_ROOT = f"/private/tmp/claude-{os.getuid()}"
WRAPPERS = {"sudo", "command", "exec", "nohup", "time", "env"}


def deny(reason):
    print(
        json.dumps(
            {
                "hookSpecificOutput": {
                    "hookEventName": "PreToolUse",
                    "permissionDecision": "deny",
                    "permissionDecisionReason": reason,
                }
            }
        )
    )
    sys.exit(0)


def rm_targets(segment):
    """Returns the path arguments of an `rm -rf` invocation, or [] when the
    segment is not one."""
    try:
        words = shlex.split(segment)
    except ValueError:
        words = segment.split()
    while words and (words[0] in WRAPPERS or re.match(r"^\w+=", words[0])):
        words = words[1:]
    if not words or os.path.basename(words[0]) != "rm":
        return []

    flags, paths, end_of_options = set(), [], False
    for word in words[1:]:
        if not end_of_options and word == "--":
            end_of_options = True
        elif not end_of_options and word == "--recursive":
            flags.add("r")
        elif not end_of_options and word == "--force":
            flags.add("f")
        elif not end_of_options and word.startswith("-") and len(word) > 1:
            flags.update(word[1:].lower())
        else:
            paths.append(word)
    return paths if {"r", "f"} <= flags else []


def allowed(path):
    resolved = os.path.realpath(path)
    return resolved.startswith(ALLOWED_ROOT + "/")


command = json.load(sys.stdin).get("tool_input", {}).get("command", "")
for segment in re.split(r"&&|\|\||[;|&\n]", command):
    for path in rm_targets(segment):
        if path.startswith(("/", "~")) and not allowed(path):
            deny(
                f"rm -rf on {path} is blocked; only paths inside "
                f"{ALLOWED_ROOT}/ are allowed."
            )
