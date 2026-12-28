#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if ! xcode-select -p >/dev/null 2>&1; then
    echo "Install the Apple Command Line Tools with xcode-select --install, then rerun setup." >&2
    exit 1
fi
swift build -c release
exec "$(swift build -c release --show-bin-path)/DockSetup" "$@"
