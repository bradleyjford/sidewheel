<h1>
  <img src="LogiMouse/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="64" height="64" align="center" alt="">
  LogiMouse
</h1>

A small menu bar app that makes a Logitech mouse's back and forward buttons
navigate on macOS. It stays dormant, with its menu bar icon hidden, until it
sees your Logitech MX Master (over Bluetooth) or a Logitech USB receiver.
Requires a Mac with Apple silicon and macOS 14 or later.

## Build and install
You need Xcode 16 or later. Set your team ID first (see [Signing](#signing)), or
build without one, with the limits described there.

1. Open `LogiMouse.xcodeproj`.
2. Choose Product → Archive.
3. In the Organizer window, click Distribute App → Custom → Copy App.
4. Move `LogiMouse.app` into `/Applications`.

To try it out first, press ⌘R in Xcode.

## First run
- When macOS asks, allow LogiMouse in System Settings → Privacy &
  Security → Accessibility. Until you do, the menu bar icon is a warning
  triangle, and its menu has a shortcut to that settings page.
- To start it at login, choose **Launch at Login** from the menu bar icon.
- **Pause** in the same menu turns the remapping off until you choose
  **Resume**.

## Signing
To keep macOS permissions across rebuilds, sign with your own certificate:
1. Copy `Local.xcconfig.example` to `Local.xcconfig`. Git ignores it, so your
   settings stay on your Mac.
2. Set `DEVELOPMENT_TEAM` to your team ID. The example file says where to find
   it. A free Apple ID (Personal Team) works.

Without `Local.xcconfig`, builds are signed to run locally. They work, but
macOS treats every rebuild as a new app, so you have to allow its permissions
again after each one. Use them to try the app out. These builds may not have
Hardened Runtime, which would let other programs load code into the app, so an
installed copy that you give Accessibility permission should be signed with
your own certificate.

To check an installed copy, run:
```bash
codesign -d --entitlements - /Applications/LogiMouse.app
```
The output should not list `com.apple.security.get-task-allow`. That
entitlement lets other programs attach to the app and use its permissions.

## Tests
HID++ report parsing has unit tests that run without a mouse (or a Mac):
```bash
swift test
```

## Customising
- **Which devices turn it on:** edit `deviceNames` at the top of `Devices.swift`.
  Run `hidutil list` to see what your Mac calls each device.
- **What the buttons do in each app:** edit `appRules` in `EventHandler.swift`.
  Apps not listed get a swipe; browsers see the buttons themselves; VS Code and
  Sublime Text get their own back/forward shortcuts.
