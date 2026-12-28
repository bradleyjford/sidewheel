# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Sidewheel is a macOS 14+ menu bar app (Swift 6 language mode, AppKit with a SwiftUI settings window, no dependencies) that remaps a Logitech mouse's buttons and wheels. It holds Accessibility permission, and Input Monitoring if the gesture button is used, so treat changes to event handling, settings loading and signing as security-sensitive.

## Commands

```bash
swift test                                                  # unit tests; also run on Linux
swift test --filter SettingsTests/testGestureUsage          # a single test
swift format -i -r Sidewheel Tests Package.swift            # format (settings in .swift-format)
./scripts/build.sh --open                                   # Developer ID Release build, notarise, install to /Applications, open (Mac only)
./scripts/publish.sh                                        # new version: build.sh, pull request, tag, optional GitHub release; interactive, for the user to run
xcodebuild -project Sidewheel.xcodeproj -scheme Sidewheel \
  -configuration Debug -derivedDataPath build               # build the app without installing (Mac only)
```

GitHub Actions (`.github/workflows/ci.yml`) checks the formatting, runs the tests on Linux and builds the app unsigned on macOS. It runs only on pushes to this repository's own branches; don't add a `pull_request` trigger, which would run it for forks too. Debug builds always log. For Release builds, turn logging on and watch it with:

```bash
defaults write au.bradleyford.Sidewheel DebugLogging -bool YES
log stream --predicate 'subsystem == "au.bradleyford.Sidewheel"' --level info
```

## Two build systems

- `Sidewheel.xcodeproj` builds the app. Its `Sidewheel` folder is synchronised, so every file in it is built; adding one needs no change to `project.pbxproj`. This needs Xcode 26 or later, for the icon.
- `Sidewheel/AppIcon.icon` is the app icon, a layered Icon Composer document that macOS renders as Liquid Glass; Xcode also makes the flat icon for macOS 14 and 15 from it. `docs/icon.png` is a picture of it for the README. `docs/social-preview.png` is the image for GitHub's Social preview setting, where it's uploaded by hand.
- `Package.swift` exists only for the tests. It compiles just `ControlPermission.swift`, `HIDPPReport.swift`, `MouseLogic.swift` and `Settings.swift`, which must therefore stay free of AppKit and IOKit (`Settings.swift` has a small `CGEventFlags` stand-in for Linux). To make logic testable, put it in one of these or add its file to `sources`.

## Architecture

**Two threads.** `Engine` (main actor) follows settings and devices. `EventHandler` runs on the dedicated thread owned by `EventTap`, because macOS delays all mouse input until a tap answers and disables slow ones. They share only `EngineState`, a value behind a lock: the main actor publishes to it and the handler reads a copy for each event. The handler's other state belongs to the tap thread, so reach it from outside only through `tap.perform`. Nothing on that thread may block; `Actions.swift` launches Mission Control from a background queue for this reason.

**Flow.** `AppDelegate` watches the I/O Registry for devices matching `deviceNames` (`Devices.swift`), then `rescan()` sets the active state, the mouse's IDs, pointer settings and the gesture button. Mouse event → `EventHandler.handle` → `Settings.action(for:app:)` (frontmost app's override, else All Apps) → `perform()` in `Actions.swift`. Settings edits go through `SettingsStore.settings`, whose `didSet` saves and calls `onChange` → `AppDelegate.settingsChanged`.

**Only the Logitech mouse is affected.** Events are matched by sender registry ID (undocumented event field 87) against `EngineState.mouseIDs`. If the IDs are unknown, events pass through unchanged. Key, middle-click and smooth-scroll events the app posts carry `syntheticEventMarker`, which the handler ignores.

**Presses must end as they began.** `ButtonPresses` and `SwappedPresses` (`MouseLogic.swift`, with the thumb wheel and gesture decisions) record what each button-down became (passed through, middle click, swallowed, swapped) so that the matching up and drags agree, even if settings change in between. `releaseHeld()` clears this on pause, disconnect and quit.

**Gesture button.** It doesn't use the event tap. `HIDPPDevice` speaks HID++ 2.0 on the main run loop to divert the button, and `Engine` turns its reports into actions. Through a receiver it writes to the receiver's vendor interface and also turns on the receiver's HID++ 1.0 connection notifications (register 0x00, restored afterwards), so the button is diverted again when the mouse reconnects or wakes, which resets it. Over Bluetooth it writes to the HID device behind the mouse's pointer service at index 0xFF, then to its 0xFF43 interface, and keeps only the first that accepts. macOS refuses these writes (`kIOReturnNotPermitted`), and holds back the mouse's reports, while another app has Secure Event Input on, such as Terminal with Secure Keyboard Entry: the mouse also presents itself as a keyboard. `SecureInputMonitor` (`SecureInput.swift`) checks which app has it on (an undocumented `CGSessionCopyCurrentDictionary` key) for the menu bar icon and the list in Settings: when the frontmost app changes and every 5 seconds, not while the screen is asleep or locked. If no device accepts, the mouse types ⌘⇥ on each click: `PointerControl.setGestureKeysBlocked` maps those keys to nothing on the mouse's own HID service, and `BluetoothGestureButton` detects the click by opening the mouse (never a keyboard) with IOHIDManager. This avoids a keyboard event tap, which would see everything the user types. The button must be handed back (`undivertNow`, or unblocking the keys) on pause and quit; likewise, `PointerControl` restores each service's original pointer values.

**Settings trust.** Any process running as the user can write the app's preferences, so the settings JSON in UserDefaults is signed with an HMAC key from the login keychain (`SettingsSignature`). Unsigned or altered settings are replaced by defaults and the user is told. Loaded settings then go through `Settings.validated()`. When adding a setting, add it to the lenient `init(from:)` decoder and, if it has a range, to `validated()`. Treat any other value read from UserDefaults as untrusted too.

**Private APIs.** The swipe event fields, event field 87 and `IOHIDEventSystemClientCreate` / `IOHIDEventSystemClientScheduleWithRunLoop` (looked up with `dlsym`) are undocumented, as are `IOPSCopyPowerSourcesByType`, used for the battery level, and the `kCGSSessionSecureInputPID` session key. The client must stay on a run loop: the mouse gets a new registry ID each time it connects, and an unscheduled client never sees it. Their comments explain where the values come from.

## Signing

`Config.xcconfig` defaults to ad-hoc signing, and the git-ignored `Local.xcconfig` (copy `Local.xcconfig.example`) sets a developer certificate. Ad-hoc builds lose their macOS permissions on every rebuild. The target's Release configuration sets `CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO` so that installed builds don't get `get-task-allow`, which would let other processes attach and use the app's permissions. Keep it that way; `scripts/build.sh` refuses to install a build that has it. That script archives with automatic signing and exports for Developer ID, so it needs `DEVELOPMENT_TEAM` in `Local.xcconfig`.

If buttons do nothing although the mouse is detected, check Accessibility permission first (macOS 27 renamed it: see `ControlPermission.swift`; from 27.3 it must be granted with Override System Protections, not Choose Apps): without it, `CGEvent.tapCreate` fails (logged as "tapCreate failed").
