#!/bin/bash
# launchd starts a fresh one-minute sample each time this job finishes.

render_power() {
    LC_ALL=C /usr/bin/awk '
        BEGIN { print "# TYPE macos_power_watts gauge" }
        /^(CPU|GPU|ANE) Power:/ && $3 ~ /^[0-9]+([.][0-9]+)?$/ && $4 == "mW" {
            # The GPU sampler can repeat the reading from the component group.
            if (seen[$1]++) next
            printf "macos_power_watts{component=\"%s\"} %.9g\n", tolower($1), $3 / 1000
            found = 1
        }
        END { if (!found) exit 1 }
    '
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
    # Only root writes here. Alloy follows a symlink from its textfile directory.
    output=/private/var/run/com.brianfoshee.power-stats.prom
    tmp="$(/usr/bin/mktemp "$output.XXXXXX")"
    trap '/bin/rm -f "$tmp"' EXIT
    if ! LC_ALL=C /usr/bin/powermetrics --samplers cpu_power,gpu_power,ane_power -i 60000 -n 1 |
        render_power >"$tmp"; then
        # Don't keep reporting the last reading when sampling fails.
        /bin/rm -f "$output"
        exit 1
    fi
    /bin/chmod 644 "$tmp"
    /bin/mv -f "$tmp" "$output"
fi
