#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

./build.sh --universal
mkdir -p dist
archive=Chrome-Dock-Setup.zip
staging=$(mktemp -d "$PWD/dist/.release.XXXXXX")
trap 'rm -rf "$staging"' EXIT
ditto -c -k --sequesterRsrc --keepParent 'build/Chrome Dock.app' "$staging/$archive"
(cd "$staging" && shasum -a 256 "$archive" > "$archive.sha256")
mv -f "$staging/$archive" "$staging/$archive.sha256" dist/
printf 'Release ready: %s/dist/%s\n' "$PWD" "$archive"
