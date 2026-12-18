#!/bin/bash
# launchd starts a fresh one-minute sample each time this job finishes.

render_power() {
    LC_ALL=C /usr/bin/awk '
        function gauge(name, labels, value,    series) {
            name = "macos_" name
            series = name (labels == "" ? "" : "{" labels "}")
            # The GPU sampler can repeat the reading from the component group.
            if (seen[series]++) return
            if (!typed[name]++) print "# TYPE", name, "gauge"
            printf "%s %.12g\n", series, value
        }
        function ratio(name, labels, percent) {
            if (percent ~ /^([0-9]+|[0-9]*[.][0-9]+)%$/ && percent + 0 <= 100)
                gauge(name "_ratio", labels, (percent + 0) / 100)
        }
        function hardware(device, labels,    i, bin) {
            sub(/^HW active frequency:/, "frequency:")
            if ($1 == "frequency:" && $2 ~ /^[0-9]+$/ && $3 == "MHz") {
                gauge(device "_frequency_hertz", labels, $2 * 1000000)
            } else if ($1 == "Online:") {
                ratio(device "_online", labels, $2)
            } else if (/^(HW )?(active|idle|down) residency:/) {
                sub(/^HW /, "")
                gsub(/[()]/, "")
                ratio(device "_" $1, labels, $3)
                if ($1 != "active") return
                # Each clock bin is a triplet such as "3168 MHz: .58%".
                for (i = 4; i + 2 <= NF; i += 3) {
                    if ($i !~ /^[0-9]+$/ || $(i+1) != "MHz:") continue
                    bin = sprintf("hertz=\"%.0f\"", $i * 1000000)
                    if (labels != "") bin = labels "," bin
                    ratio(device "_frequency", bin, $(i+2))
                }
            }
        }
        /^(CPU|GPU|ANE) Power:/ && $3 ~ /^[0-9]+([.][0-9]+)?$/ && $4 == "mW" {
            gauge("power_watts", "component=\"" tolower($1) "\"", $3 / 1000)
            found = 1
            next
        }
        /^Combined Power \(CPU \+ GPU \+ ANE\):/ && $(NF-1) ~ /^[0-9]+$/ && $NF == "mW" {
            gauge("combined_power_watts", "", $(NF-1) / 1000)
        }
        /^Current pressure level: [A-Za-z]+$/ {
            gauge("thermal_pressure", "level=\"" tolower($4) "\"", 1)
        }
        /^[A-Za-z]+[0-9]*-Cluster / {
            split($1, cluster, "-")
            sub(/^[^ ]+ +/, "")
            hardware("cpu_cluster", "cluster=\"" cluster[1] "\"")
            next
        }
        /^CPU [0-9]+ / {
            cpu = $2
            sub(/^CPU [0-9]+ +/, "")
            hardware("cpu", "cpu=\"" cpu "\"")
            next
        }
        /^GPU SW requested state:/ {
            sub(/^GPU SW requested state: */, "")
            gsub(/[():]/, " ")
            for (i = 1; i < NF; i += 2)
                if ($i ~ /^P[0-9]+$/)
                    ratio("gpu_requested_state", "state=\"" $i "\"", $(i+1))
            next
        }
        /^GPU / {
            sub(/^GPU +/, "")
            hardware("gpu", "")
        }
        END { if (!found) exit 1 }
    '
}

# Read only named numeric fields. The registry also contains device identifiers.
render_battery() {
    local plist key metric divisor value
    plist="$(/bin/cat)"
    while read -r key metric divisor; do
        value="$(/usr/bin/plutil -extract "0.$key" raw -expect integer -o - - <<<"$plist" 2>/dev/null)" || continue
        [[ "$value" =~ ^[0-9]+$ ]] || continue
        LC_ALL=C /usr/bin/awk -v name="macos_$metric" -v value="$value" -v divisor="$divisor" '
            BEGIN {
                print "# TYPE", name, "gauge"
                printf "%s %.12g\n", name, value / divisor
            }
        '
    done <<'FIELDS'
CycleCount battery_cycles 1
Voltage battery_voltage_volts 1000
BatteryData.DesignCapacity battery_design_capacity_ampere_hours 1000
BatteryData.AppleRawMaxCapacity battery_full_capacity_ampere_hours 1000
AdapterDetails.Watts adapter_rated_watts 1
PowerTelemetryData.SystemLoad system_load_watts 1000
PowerTelemetryData.SystemPowerIn system_input_watts 1000
PowerTelemetryData.SystemCurrentIn system_input_amperes 1000
PowerTelemetryData.SystemVoltageIn system_input_volts 1000
FIELDS
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    set -euo pipefail
    # Only root writes here. Alloy follows a symlink from its textfile directory.
    output=/private/var/run/com.brianfoshee.power-stats.prom
    tmp="$(/usr/bin/mktemp "$output.XXXXXX")"
    trap '/bin/rm -f "$tmp"' EXIT
    if ! LC_ALL=C /usr/bin/powermetrics --samplers cpu_power,gpu_power,ane_power,thermal -i 60000 -n 1 |
        render_power >"$tmp"; then
        # Don't keep reporting the last reading when sampling fails.
        /bin/rm -f "$output"
        exit 1
    fi
    # A desktop Mac may have no battery service.
    /usr/sbin/ioreg -a -r -c AppleSmartBattery -d 1 | render_battery >>"$tmp" || true
    /bin/chmod 644 "$tmp"
    /bin/mv -f "$tmp" "$output"
fi
