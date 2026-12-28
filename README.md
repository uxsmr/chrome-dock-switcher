# Chrome Dock Switcher

Pin the Chrome profiles you use to the macOS Dock. Each selected profile gets a colored icon. Click its icon to bring an existing window forward, or open the profile when it has no window.

## Install and choose profiles

Requires macOS 13 or later, Google Chrome in `/Applications`, and Swift 5.9 or later from Apple's Command Line Tools or Xcode. If the tools are missing, run `xcode-select --install` first.

```sh
git clone https://github.com/uxsmr/chrome-dock-switcher.git
cd chrome-dock-switcher
./setup.sh
```

Setup numbers the Chrome profiles and marks any already selected. Enter the complete set of numbers you want in your Dock, such as `1,3`. Use `all` for every profile, `none` to remove every profile icon, or press Return to leave your selection as is. Setup puts the launchers in `~/Applications/Chrome Dock Profiles` and refreshes the Dock when the pins change. Drag the icons into the order you want.

On first setup, enable **Chrome Dock Switcher** in **System Settings → Privacy & Security → Accessibility**. On macOS versions that call this pane **Device Control and Data Access**, use that pane. If the helper is missing from the list, use **+** and add `~/Applications/Chrome Dock Switcher.app`. Then click a profile icon.

## Add or remove a profile

1. To add a brand-new profile, create it from Chrome's profile menu first.
2. Run `./setup.sh` again from this repo.
3. Enter every profile you want to keep, including the new one. For example, if Work and Personal are `1,3` and the new profile is `4`, enter `1,3,4`.

You can also select by Chrome's directory IDs:

```sh
./setup.sh --list
./setup.sh --profiles 'Default,Profile 2'
```

Rerunning setup updates the selection without rebuilding the Accessibility helper. Use `--no-pin` if you want to drag the generated apps into the Dock yourself.

### If macOS blocks profile discovery

In each Chrome profile you want to pin, open `chrome://version` and look at **Profile Path**. Use its last folder name, such as `Default` or `Profile 2`, and the profile name shown in Chrome:

```sh
./setup.sh --manual 'Default=Work' --manual 'Profile 2=Personal'
```

Supply the manual entries again when changing this selection. Setup uses their directory IDs and display names without reading Chrome's profile list. If two profiles share a display name, rename one in Chrome so the switcher can tell their windows apart.

## Try it with disposable profiles

Quit Chrome first so the demo can start in a separate data directory. It uses a mock Keychain and its own Work and Personal profiles.

```sh
./setup.sh --demo --profiles all
```

Enable **Chrome Dock Switcher Demo** in Accessibility, then click the two demo icons. Remove the demo with `./setup.sh --demo --uninstall`.

## How switching works

Each Dock icon is a small Swift app. The launchers pass profile IDs through a private local pipe to one Swift helper. The helper uses macOS Accessibility to read Chrome window titles and raise the matching window. Setup warms the helper and launchers, so subsequent clicks can skip app startup. The first click after a restart may take longer.

The helper remembers windows it has seen, including windows moved to another Space. If macOS hides a fullscreen or off-Space window before the helper has seen it, a click can open another window. When a closed profile reopens, Chrome decides whether to restore its tabs.

Setup reads the profile list from Chrome's Local State. The helper uses window titles and the profile directory ID. It does not read tabs, history, cookies, passwords, or Keychain items. Regular Chrome still uses its usual data directory and Keychain behavior.

The Dock icon idea came from [wintercodestudio/chrome-profile-dock](https://github.com/wintercodestudio/chrome-profile-dock). This implementation uses Swift and a persistent helper.

## Update or uninstall

```sh
git pull
./setup.sh --update
```

A rebuilt helper may need to be removed and re-added in Accessibility. To remove the installed apps and their Dock pins:

```sh
./setup.sh --uninstall
```

Uninstall leaves Chrome profile data in place.
