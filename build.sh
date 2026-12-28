#!/usr/bin/env bash
# Builds Chrome Dock.app under build/. Pass --universal for a release build.
set -euo pipefail
cd "$(dirname "$0")"

version=1.2.0
bundle_id=io.github.uxsmr.chromedock
identity=${SIGN_IDENTITY:--}
architecture=$(uname -m)
case "${1:-}" in
    --universal) architectures=(arm64 x86_64) ;;
    "") architectures=("$architecture") ;;
    *) echo "Usage: ./build.sh [--universal]" >&2; exit 2 ;;
esac
sdk=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p build
staging=$(mktemp -d "$PWD/build/.chrome-dock.XXXXXX")
trap 'rm -rf "$staging"' EXIT
app="$staging/Chrome Dock.app"
login_app="$app/Contents/Library/LoginItems/Chrome Dock Login.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$login_app/Contents/MacOS"

compile() {
    local target="$1" output="$2"
    shift 2
    swiftc -O -swift-version 5 -target "$target-apple-macos13.0" -sdk "$sdk" -o "$output" "$@"
}

for arch in "${architectures[@]}"; do
    mkdir "$staging/$arch"
    swift build -c release --arch "$arch" --disable-automatic-resolution --product ChromeDock
    bin_dir=$(swift build -c release --arch "$arch" --show-bin-path)
    cp "$bin_dir/ChromeDock" "$staging/$arch/ChromeDock"
    compile "$arch" "$staging/$arch/launcher" Sources/Shared/Brand.swift Sources/Launcher/main.swift
    compile "$arch" "$staging/$arch/ChromeDockLogin" Sources/Shared/Brand.swift Sources/LoginItem/main.swift
done

bundle_binary() {
    local name="$1" destination="$2"
    local binaries=()
    for arch in "${architectures[@]}"; do binaries+=("$staging/$arch/$name"); done
    if (( ${#binaries[@]} > 1 )); then
        lipo -create "${binaries[@]}" -output "$destination"
    else
        cp "${binaries[0]}" "$destination"
    fi
    chmod +x "$destination"
}

bundle_binary ChromeDock "$app/Contents/MacOS/ChromeDock"
bundle_binary launcher "$app/Contents/Resources/launcher"
bundle_binary ChromeDockLogin "$login_app/Contents/MacOS/ChromeDockLogin"
cp -R "$bin_dir/PermissionFlow_PermissionFlow.bundle" "$app/Contents/Resources/"
cp .build/checkouts/permissionflow/LICENSE "$app/Contents/Resources/PermissionFlow-LICENSE.txt"
compile "$architecture" "$staging/iconset" Sources/Tools/iconset.swift
"$staging/iconset" Resources/AppIcon.png "$staging/AppIcon.iconset"
iconutil -c icns -o "$app/Contents/Resources/AppIcon.icns" "$staging/AppIcon.iconset"

plist="$app/Contents/Info.plist"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string ChromeDock "$plist"
plutil -insert CFBundleIdentifier -string "$bundle_id" "$plist"
plutil -insert CFBundleName -string 'Chrome Dock' "$plist"
plutil -insert CFBundleDisplayName -string 'Chrome Dock' "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
plutil -insert CFBundleIconFile -string AppIcon "$plist"
plutil -insert CFBundleShortVersionString -string "$version" "$plist"
plutil -insert CFBundleVersion -string "$version" "$plist"
plutil -insert LSMinimumSystemVersion -string 13.0 "$plist"
plutil -insert LSUIElement -bool true "$plist"
plutil -insert NSHighResolutionCapable -bool true "$plist"
plutil -insert NSPrincipalClass -string NSApplication "$plist"
plutil -insert CFBundleURLTypes -json '[{"CFBundleURLName":"Chrome Dock switch","CFBundleURLSchemes":["chromedock-uxsmr"]}]' "$plist"

login_plist="$login_app/Contents/Info.plist"
plutil -create xml1 "$login_plist"
plutil -insert CFBundleExecutable -string ChromeDockLogin "$login_plist"
plutil -insert CFBundleIdentifier -string "$bundle_id.login" "$login_plist"
plutil -insert CFBundleName -string 'Chrome Dock Login' "$login_plist"
plutil -insert CFBundlePackageType -string APPL "$login_plist"
plutil -insert CFBundleShortVersionString -string "$version" "$login_plist"
plutil -insert CFBundleVersion -string "$version" "$login_plist"
plutil -insert LSMinimumSystemVersion -string 13.0 "$login_plist"
plutil -insert LSBackgroundOnly -bool true "$login_plist"

codesign --force --sign "$identity" "$app/Contents/Resources/launcher"
codesign --force --sign "$identity" --identifier "$bundle_id.login" "$login_app"
codesign --force --sign "$identity" --identifier "$bundle_id" "$app"
codesign --verify --deep --strict "$app"

destination="$PWD/build/Chrome Dock.app"
if [[ -e "$destination" || -L "$destination" ]]; then
    existing=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$destination/Contents/Info.plist" 2>/dev/null || true)
    if [[ "$existing" != "$bundle_id" || -L "$destination" ]]; then
        echo "Another item already exists at $destination." >&2
        exit 1
    fi
    rm -rf "$destination"
fi
mv "$app" "$destination"
printf 'Built and verified %s\n' "$destination"
