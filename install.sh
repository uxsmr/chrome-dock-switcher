#!/bin/bash
set -euo pipefail

[[ "$(uname -s)" == Darwin ]] || { echo "Chrome Dock requires macOS." >&2; exit 1; }
version=$(/usr/bin/sw_vers -productVersion)
if (( ${version%%.*} < 13 )); then
    echo "Chrome Dock requires macOS 13 or later." >&2
    exit 1
fi

base=https://github.com/uxsmr/chrome-dock-switcher/releases/download/v1.2.0
filename=Chrome-Dock-Setup.zip
applications="$HOME/Applications"
target="$applications/Chrome Dock.app"
mkdir -p "$applications"
work=$(mktemp -d "$applications/.chrome-dock-setup.XXXXXX")
backup="$work/Previous Chrome Dock.app"
cleanup() {
    if [[ -d "$backup" && ! -e "$target" ]]; then
        mv "$backup" "$target" || return
    fi
    rm -rf "$work"
}
trap cleanup EXIT

echo "Downloading Chrome Dock…"
/usr/bin/curl --fail --silent --show-error --location --retry 2 --max-time 120 \
    "$base/$filename" --output "$work/$filename"
/usr/bin/curl --fail --silent --show-error --location --retry 2 --max-time 30 \
    "$base/$filename.sha256" --output "$work/$filename.sha256"
read -r expected name extra < "$work/$filename.sha256"
if [[ ! "$expected" =~ ^[[:xdigit:]]{64}$ || "$name" != "$filename" || -n "$extra" ]]; then
    echo "The release checksum is invalid." >&2
    exit 1
fi
(cd "$work" && printf '%s  %s\n' "$expected" "$filename" | /usr/bin/shasum -a 256 -c -)
/usr/bin/ditto -x -k "$work/$filename" "$work"

app="$work/Chrome Dock.app"
expected_id=io.github.uxsmr.chromedock
/usr/bin/codesign --verify --strict --deep "$app"
app_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")
[[ "$app_id" == "$expected_id" ]] || { echo "The downloaded app has an unexpected identifier." >&2; exit 1; }

if [[ -e "$target" ]]; then
    installed_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$target/Contents/Info.plist" 2>/dev/null || true)
    if [[ "$installed_id" != "$expected_id" || -L "$target" ]]; then
        echo "Another item already exists at $target." >&2
        exit 1
    fi
    app_executable="$target/Contents/MacOS/ChromeDock"
    /bin/ps -axo pid=,command= | /usr/bin/awk -v executable="$app_executable" '
        {
            command_line = $0
            sub(/^[[:space:]]*[0-9]+[[:space:]]+/, "", command_line)
            if (command_line == executable || index(command_line, executable " ") == 1) print $1
        }
    ' | while read -r pid; do
        kill -TERM "$pid" 2>/dev/null || true
    done
    mv "$target" "$backup"
fi
mv "$app" "$target"
/usr/bin/open "$target"
printf 'Installed and opened %s\n' "$target"
