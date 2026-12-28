# Chrome Dock Switcher

Pin the Chrome profiles you use to the macOS Dock. Each selected profile gets a colored icon. Click its icon to bring an existing window forward, or open the profile when it has no window.

## Download and setup

[Download Chrome Dock Setup for Mac](https://github.com/uxsmr/chrome-dock-switcher/releases/latest/download/Chrome-Dock-Setup.zip). Unzip it and open **Chrome Dock Setup**. It runs on Apple silicon and Intel Macs with macOS 13 or later and Google Chrome in `/Applications`.

Or install and open the same app with one command:

```sh
curl -fsSL https://raw.githubusercontent.com/uxsmr/chrome-dock-switcher/main/install.sh | bash
```

This puts **Chrome Dock Setup.app** in `~/Applications`. The app is ad-hoc signed and distributed without Apple notarization.

1. Check the profiles you want and click **Apply to Dock**.
2. On first setup, click **Accessibility Settings** and enable **Chrome Dock Switcher**. If the helper is missing from the list, use **+** and add `~/Applications/Chrome Dock Switcher.app`.

The app remembers your selection. Drag the icons into the order you want.

## Add or remove a profile

If the profile is new, create it from Chrome’s profile menu first. Then open **Chrome Dock Setup**, click **Refresh**, check or uncheck the profile, and click **Apply to Dock**. Your Accessibility grant stays in place when you change the selection.

If macOS blocks the profile list, click **Choose File…**, select **Local State** in Chrome’s data folder, and click **Load Profiles**. Setup reads profile names and directory IDs from the selected file.

To allow automatic discovery in **Privacy & Security → Files & Folders → Chrome Dock Setup**, use **Chrome Access…**, turn on **Google Chrome**, then click **Refresh**. The separate Accessibility permission lets the helper switch windows.

To enter a profile manually, use **Manual Entry…**, open `chrome://version` in that profile, and look at **Profile Path**. Enter its last folder name and the exact profile name, one per line:

```text
Default=Work
Profile 2=Personal
```

If two profiles share a display name, rename one in Chrome so the switcher can tell their windows apart.

## Build from source or use the terminal

Building from source requires Swift 5.9 or later from Apple’s Command Line Tools or Xcode. If the tools are missing, run `xcode-select --install`.

```sh
git clone https://github.com/uxsmr/chrome-dock-switcher.git
cd chrome-dock-switcher
./setup.sh
```

Follow the numbered profile list. Enter the complete set of numbers you want in your Dock, such as `1,3`. Use `all` for every profile, `none` to remove every icon, or press Return to leave your selection as is. You can also use Chrome’s directory IDs:

```sh
./setup.sh --list
./setup.sh --profiles 'Default,Profile 2'
```

Run `./package.sh` to build the universal setup app and its ZIP in `dist/`.

## Try it with disposable profiles

Quit Chrome first so the demo can start in a separate data directory. It uses its own Work and Personal profiles and Chrome’s mock Keychain.

```sh
./setup.sh --demo --profiles all
```

Enable **Chrome Dock Switcher Demo** in Accessibility, then try the two icons. Use `./setup.sh --demo --uninstall` to remove the demo.

## How switching works

Each Dock icon is a small Swift app. The launchers pass profile IDs through a private local pipe to one Swift helper. The helper uses macOS Accessibility to read Chrome window titles and raise the matching window. Setup warms the helper and launchers, so subsequent clicks can skip app startup. The first click after a restart may take longer.

The helper remembers windows it has seen, including windows moved to another Space. If macOS hides a fullscreen or off-Space window before the helper has seen it, a click can open another window. When a closed profile reopens, Chrome decides whether to restore its tabs.

Setup reads the profile list from Chrome’s Local State. The helper uses window titles and the profile directory ID. Regular Chrome still uses its usual data directory and Keychain behavior.

The Dock icon idea came from [wintercodestudio/chrome-profile-dock](https://github.com/wintercodestudio/chrome-profile-dock). This implementation uses Swift and a persistent helper.

## Remove

To remove the icons, uncheck every profile in **Chrome Dock Setup** and click **Apply to Dock**. To remove the helper and the launchers too, run `./setup.sh --uninstall` from the source checkout. Uninstall leaves Chrome profiles in place.
