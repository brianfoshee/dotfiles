#!/bin/bash
# Exercise the machine scrape with a temporary home and local output only.
set -eu
cd "$(dirname "$0")"
work="$(mktemp -d)"
cleanup() {
    if [[ -n "${pid:-}" ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT

folder="$work/.local/state/omlx-stats"
mkdir -p "$folder"
cat >"$folder/test.prom" <<'METRICS'
omlx_up 1
macos_power_watts{component="cpu"} 2.5
test_volume{mountpoint="/System/Volumes/Data"} 1
test_volume{mountpoint="/Volumes/External SSD"} 1
test_volume{mountpoint="/Volumes/Recovery"} 1
test_volume{mountpoint="/Volumes/External SSD/submount"} 1
test_volume{mountpoint="/"} 1
test_volume{mountpoint="/System/Volumes/DataOther"} 1
test_volume{mountpoint="/private/var/folders/example"} 1
test_volume{mountpoint="/Library/Developer/CoreSimulator/Volumes/watchOS"} 1
METRICS

sed -e 's/prometheus.remote_write.grafana.receiver/prometheus.echo.test.receiver/' \
    -e '/scrape_interval/c\
    scrape_interval = "2s"\
    scrape_timeout = "1s"
' alloy/machine.alloy >"$work/test.alloy"
cat >>"$work/test.alloy" <<'CONFIG'
logging {
    format = "json"
}
prometheus.echo "test" {}
CONFIG

port="$(python3 -c 'import socket
with socket.socket() as sock:
    sock.bind(("127.0.0.1", 0))
    print(sock.getsockname()[1])')"
HOME="$work" alloy run --disable-reporting --server.http.listen-addr="127.0.0.1:$port" \
    --storage.path="$work/store" "$work/test.alloy" >"$work/log" 2>&1 &
pid=$!
for ((i = 0; i < 100; i++)); do
    grep -q 'test_volume{' "$work/log" && break
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
done
jq -Rr 'fromjson? | .metrics // empty' "$work/log" >"$work/out"
if ! grep -q '^test_volume{' "$work/out"; then
    echo "No test volumes received" >&2
    exit 1
fi
grep '^test_volume{' "$work/out" | cut -d '}' -f 1 | sort -u >"$work/volumes"
grep -q 'mountpoint="/System/Volumes/Data"' "$work/volumes"
grep -q 'mountpoint="/Volumes/External SSD"' "$work/volumes"
if [[ "$(wc -l <"$work/volumes")" -ne 2 ]]; then
    echo "Unexpected mount points reached the receiver" >&2
    exit 1
fi
grep -q '^node_filesystem_size_bytes{.*mountpoint="/System/Volumes/Data"' "$work/out"
if grep -Eq '^node_filesystem_.*mountpoint="(/|/private/[^"]*|/Volumes/Recovery|/System/Volumes/Preboot)"' "$work/out"; then
    echo "System mounts reached the receiver" >&2
    exit 1
fi
grep -q '^node_cpu_seconds_total{' "$work/out"
grep -q '^omlx_up{' "$work/out"
grep -q '^macos_power_watts{' "$work/out"
echo "Alloy keeps the Data volume, external drives and metrics without mount points."
