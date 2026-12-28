# Chrome Dock

A native Swift macOS app that uses Chrome’s Profiles menu to create per-profile launchers and pin them in the Dock.

- Run `./build.sh` to build an app in `build/`. Run `./package.sh` to create the universal release ZIP and checksum in `dist/`.
- Use the Accessibility grant on the main app for both profile discovery and switching. Launchers send the profile name to that app.
- Change only managed Chrome Dock launchers and Dock tiles. Preserve all unrelated Dock entries and their order.
- Use ad-hoc signing for local builds unless a signing identity is explicitly supplied. Code changes can require a fresh Accessibility approval.
