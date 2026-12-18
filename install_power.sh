#!/bin/bash
# Add the power sampler to an existing factory Alloy setup.
set -eu

if [[ "$(cat "$HOME/.machine_role" 2>/dev/null)" != factory ]]; then
    echo "Power sampling requires the factory role." >&2
    exit 1
fi

dir="$(cd "$(dirname "$0")" && pwd)"
label=com.brianfoshee.power-stats
job="/Library/LaunchDaemons/$label.plist"
sample="/private/var/run/$label.prom"
link="$HOME/.local/state/omlx-stats/power.prom"

mkdir -p "$(dirname "$link")"
if [[ (-e "$link" || -L "$link") && "$(readlink "$link")" != "$sample" ]]; then
    echo "Refusing to replace $link" >&2
    exit 1
fi

# Never run a file from the user's checkout as a system job.
echo "Installing the system power sampler"
sudo /bin/mkdir -p /Library/PrivilegedHelperTools
sudo /usr/bin/install -o root -g wheel -m 755 "$dir/power_stats.sh" "/Library/PrivilegedHelperTools/$label"
sudo /usr/bin/install -o root -g wheel -m 644 "$dir/launchd/power-stats.plist" "$job"
sudo /bin/launchctl bootout "system/$label" 2>/dev/null || true
sudo /bin/launchctl bootstrap system "$job"

if [[ ! -L "$link" ]]; then
    ln -s "$sample" "$link"
fi
