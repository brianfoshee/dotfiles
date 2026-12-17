#!/usr/bin/env python3
"""Writes oMLX's numbers to a file in the format Prometheus reads.

oMLX has no metrics page of its own. This reads the two places that need no
sign-in: the server's health page, and the totals it saves to
~/.omlx/stats.json about every five minutes while it is in use. Where
~/.omlx-api-token holds an oMLX API key, it also reads the status page for
the live numbers: requests running and waiting, the models loaded and
loading, uptime and version. A sub key is enough for that page. Alloy picks
the file up with the machine's other stats (alloy/machine.alloy). The job in
launchd/omlx-stats.plist runs this once a minute.

    OMLX_URL         the server's address (default http://127.0.0.1:8000)
    OMLX_HOME        oMLX's folder (default ~/.omlx)
    OMLX_KEY_FILE    the file holding the API key (default ~/.omlx-api-token)
    OMLX_STATS_FILE  the file to write
                     (default ~/.local/state/omlx-stats/omlx.prom)
"""

import json
import os
import tempfile
import urllib.error
import urllib.request

# What oMLX saves for each model, and the name and help line it is sent under.
TOTALS = [
    ("requests", "omlx_requests_total", "Requests answered."),
    ("prompt_tokens", "omlx_prompt_tokens_total", "Tokens read from prompts."),
    ("completion_tokens", "omlx_completion_tokens_total", "Tokens written."),
    ("cached_tokens", "omlx_cached_tokens_total", "Prompt tokens served from cache."),
    ("prefill_duration", "omlx_prefill_seconds_total", "Seconds spent reading prompts."),
    ("generation_duration", "omlx_generation_seconds_total", "Seconds spent writing."),
]

# The same for the health page's "engine_pool" numbers.
POOL = [
    ("model_count", "omlx_models", "Models on disk."),
    ("loaded_count", "omlx_models_loaded", "Models loaded in memory."),
    ("current_model_memory", "omlx_model_memory_bytes", "Memory the loaded models use."),
    ("final_ceiling", "omlx_memory_ceiling_bytes", "Most memory oMLX lets models use."),
]


# The same for the status page's live numbers.
LIVE = [
    ("uptime_seconds", "omlx_uptime_seconds", "Seconds since the server started."),
    ("models_loading", "omlx_models_loading", "Models being loaded now."),
    ("active_requests", "omlx_requests_active", "Requests being answered now."),
    ("waiting_requests", "omlx_requests_waiting", "Requests waiting their turn."),
]


def read_key(path):
    """The API key in the file, or None when there is no such file."""
    try:
        with open(path) as handle:
            return handle.read().strip() or None
    except OSError:
        return None


def read_page(request):
    try:
        with urllib.request.urlopen(request, timeout=5) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        error.close()
        return None
    except (OSError, ValueError):
        return None


def read_status(url, key):
    """The status page as a dict, or None without a key the server accepts."""
    if not key:
        return None
    request = urllib.request.Request(
        url + "/api/status", headers={"Authorization": "Bearer " + key}
    )
    return read_page(request)


def read_health(url):
    """The health page as a dict, or None when the server gives no good answer."""
    return read_page(url + "/health")


def read_stats(path):
    """The saved totals as a dict, or None when there is no readable file."""
    try:
        with open(path) as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return None


def label(value):
    return value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def gauges(source, table):
    lines = []
    for key, name, help_text in table:
        if key in source:
            lines += [
                "# HELP %s %s" % (name, help_text),
                "# TYPE %s gauge" % name,
                "%s %s" % (name, source[key]),
            ]
    return lines


def render(health, status, stats):
    lines = [
        "# HELP omlx_up 1 when the oMLX server answers as healthy.",
        "# TYPE omlx_up gauge",
        "omlx_up %d" % (bool(health) and health.get("status") == "healthy"),
    ]
    lines += gauges((health or {}).get("engine_pool") or {}, POOL)
    status = status or {}
    if "version" in status:
        lines += [
            "# HELP omlx_info The oMLX version running.",
            "# TYPE omlx_info gauge",
            'omlx_info{version="%s"} 1' % label(str(status["version"])),
        ]
    lines += gauges(status, LIVE)
    loaded = status.get("loaded_models") or []
    if loaded:
        lines += [
            "# HELP omlx_model_loaded 1 for each model loaded in memory.",
            "# TYPE omlx_model_loaded gauge",
        ]
        lines += ['omlx_model_loaded{model="%s"} 1' % label(m) for m in sorted(loaded)]
    models = (stats or {}).get("per_model") or {}
    for key, name, help_text in TOTALS:
        rows = [
            '%s{model="%s"} %s' % (name, label(model), totals[key])
            for model, totals in sorted(models.items())
            if key in totals
        ]
        if rows:
            lines += ["# HELP %s %s" % (name, help_text), "# TYPE %s counter" % name] + rows
    return "\n".join(lines) + "\n"


def write(path, text):
    """Replace the file in one step, so Alloy never reads half of it."""
    folder = os.path.dirname(path)
    os.makedirs(folder, exist_ok=True)
    handle, temporary = tempfile.mkstemp(dir=folder, prefix=".omlx-")
    with os.fdopen(handle, "w") as out:
        out.write(text)
    os.chmod(temporary, 0o644)
    os.replace(temporary, path)


def main():
    home = os.path.expanduser("~")
    url = os.environ.get("OMLX_URL", "http://127.0.0.1:8000")
    omlx_home = os.environ.get("OMLX_HOME", os.path.join(home, ".omlx"))
    target = os.environ.get(
        "OMLX_STATS_FILE", os.path.join(home, ".local/state/omlx-stats/omlx.prom")
    )
    key = read_key(os.environ.get("OMLX_KEY_FILE", os.path.join(home, ".omlx-api-token")))
    stats = read_stats(os.path.join(omlx_home, "stats.json"))
    write(target, render(read_health(url), read_status(url, key), stats))


if __name__ == "__main__":
    main()
