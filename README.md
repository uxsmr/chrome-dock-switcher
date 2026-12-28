<p align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt="Chrome Dock app icon">
</p>

# Chrome Dock

Give each Google Chrome profile its own icon in the Mac Dock. Click an icon to bring that profile’s existing window forward. If the profile has no window open, Chrome opens one.

## Install

[Download Chrome Dock for Mac](https://github.com/uxsmr/chrome-dock-switcher/releases/latest/download/Chrome-Dock-Setup.zip). Unzip the download, move **Chrome Dock.app** to Applications, and open it. Requires Google Chrome and macOS 13 or later. The download contains a universal build for Apple silicon and Intel Macs.

Or install and open it with one command:

```sh
curl -fsSL https://raw.githubusercontent.com/uxsmr/chrome-dock-switcher/main/install.sh | bash
```

The public build uses ad-hoc signing. macOS may ask you to approve the app’s first launch.

## Choose profiles

1. In Chrome Dock, click **Open Accessibility Settings…**.
2. Drag the Chrome Dock icon from the guide into the list and turn on its switch. If Chrome Dock is already in the list, turn it on there. Use **Use System Prompt…** if you need macOS to show its permission prompt.
3. With Chrome open, select the profiles you want and click **Create Dock Icons**. Chrome Dock pins the icons automatically. Rearrange them in the Dock if you wish.

To add a new profile, create it in Chrome and click **Update Dock Icons** in Chrome Dock. Uncheck a profile and apply again to remove its icon. Use the **Icon** menu to customize a launcher’s picture or badge.

## Start at login

Chrome Dock turns on **Start at login** the first time you successfully pin profiles. If macOS asks for approval,
use **Open Login Items…** in the setup window. You can turn startup off with the same checkbox.

After you sign in, Chrome Dock runs in the background. Your profile icons stay in the Dock. Open **Chrome Dock.app**
from Applications whenever you want to change the selection, change startup settings, or quit.

## How it works

The app uses one Accessibility grant to read and press entries in Chrome’s **Profiles** menu. Each Dock icon is a small launcher that sends the profile name to Chrome Dock. Profile settings and optional custom artwork stay on your Mac.

## Build from source

Run `./build.sh` with Apple’s Command Line Tools installed to create `build/Chrome Dock.app`. Run `./package.sh` to build the universal release ZIP and checksum in `dist/`.

## Credits

Chrome Dock is based on [Dorian by Johan Bellander](https://github.com/JohanBellander/Dorian). The [MIT license](LICENSE) includes the upstream copyright.
