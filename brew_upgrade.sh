#!/bin/bash
# Brings every Homebrew package on this machine up to date. The nightly job in
# launchd/brew-upgrade.plist runs it on factory machines.

set -e

echo "== $(date '+%Y-%m-%d %H:%M:%S %Z')"
brew update
brew upgrade
brew cleanup
