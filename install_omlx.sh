#!/bin/bash
# Download the oMLX app and put it in /Applications.
#
# oMLX has no Homebrew cask. Its Homebrew formula builds from source and needs
# full Xcode for the fast model kernels; the app ships them built. So this
# takes the app from the project's GitHub releases: the newest release that is
# not a test build (rc, dev), in the image made for this macOS.
#
# An installed app is left alone, because it updates itself.
#
#   ./install_omlx.sh

set -euo pipefail

APP_DIR="${OMLX_APP_DIR:-/Applications}"
RELEASES="https://api.github.com/repos/jundot/omlx/releases?per_page=30"
# The Apple developer team that signs oMLX (Heejun Kim). An app signed by
# anyone else is not installed.
TEAM_ID="PSK5Q5T46L"

if [ -d "$APP_DIR/oMLX.app" ]; then
    echo "oMLX is already installed in $APP_DIR"
    exit 0
fi

# The project names each image after the macOS it is built for.
macos="$(sw_vers -productVersion)"
case "$macos" in
    15.*) image="macos15-sequoia" ;;
    26.* | 27.*) image="macos26-27" ;;
    *)
        echo "No known oMLX image for macOS $macos. See https://github.com/jundot/omlx/releases" >&2
        exit 1
        ;;
esac

url="$(curl -fsSL "$RELEASES" | jq -r --arg suffix "-$image.dmg" '
    [.[] | select(.tag_name | test("^v[0-9]+(\\.[0-9]+)*$"))][0].assets[]
    | select(.name | endswith($suffix))
    | .browser_download_url')"
if [ -z "$url" ]; then
    echo "Found no oMLX release with a $image image. See https://github.com/jundot/omlx/releases" >&2
    exit 1
fi

work="$(mktemp -d)"
mount="$work/mount"
cleanup() {
    hdiutil detach "$mount" >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT

echo "Downloading $url"
curl -fL --progress-bar -o "$work/oMLX.dmg" "$url"
mkdir "$mount"
# hdiutil works on every macOS oMLX supports. Newer ones print a notice that it
# is deprecated, so its output is shown only when it fails.
if ! attached="$(hdiutil attach "$work/oMLX.dmg" -nobrowse -readonly -mountpoint "$mount" 2>&1)"; then
    echo "$attached" >&2
    exit 1
fi

codesign --verify --deep --strict "$mount/oMLX.app" 2>/dev/null
team="$(codesign -dv --verbose=2 "$mount/oMLX.app" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [ "$team" != "$TEAM_ID" ]; then
    echo "Not installing oMLX: signed by team '$team', expected $TEAM_ID" >&2
    exit 1
fi

cp -R "$mount/oMLX.app" "$APP_DIR/"
echo "Installed oMLX in $APP_DIR"
