#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

version=1.0.1
output="$PWD/dist"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sdk=$(xcrun --sdk macosx --show-sdk-path)
for arch in arm64 x86_64; do
    triple="$arch-apple-macosx13.0"
    swift build -c release --triple "$triple" --sdk "$sdk" --scratch-path "$work/$arch"
    binary_dir=$(swift build -c release --triple "$triple" --sdk "$sdk" --scratch-path "$work/$arch" --show-bin-path)
    mkdir "$work/bin-$arch"
    for binary in DockSetupUI DockSetup DockHelper DockLauncher; do
        cp "$binary_dir/$binary" "$work/bin-$arch/$binary"
    done
done

app="$work/Chrome Dock Setup.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
for binary in DockSetupUI DockSetup DockHelper DockLauncher; do
    directory=Resources
    if [[ "$binary" == DockSetupUI ]]; then directory=MacOS; fi
    lipo -create "$work/bin-arm64/$binary" "$work/bin-x86_64/$binary" -output "$app/Contents/$directory/$binary"
    chmod +x "$app/Contents/$directory/$binary"
    codesign --force --sign - "$app/Contents/$directory/$binary"
done
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>io.github.uxsmr.chromedockswitcher.setup</string>
    <key>CFBundleName</key><string>Chrome Dock Setup</string>
    <key>CFBundleExecutable</key><string>DockSetupUI</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
mkdir -p "$output"
archive="$output/Chrome-Dock-Setup.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$work/Chrome-Dock-Setup.zip"
mv "$work/Chrome-Dock-Setup.zip" "$archive"
(cd "$output" && shasum -a 256 Chrome-Dock-Setup.zip > Chrome-Dock-Setup.zip.sha256)
printf 'Release ready: %s\n' "$archive"
