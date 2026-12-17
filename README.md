<h1>
  <img src="LogiMouse/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="64" height="64" align="center" alt="">
  LogiMouse
</h1>

A small menu bar app that remaps a Logitech mouse's extra buttons and wheels
on macOS, and gives it its own pointer and scrolling settings. It stays
dormant, with its menu bar icon hidden, until it sees your Logitech MX Master
(over Bluetooth) or a Logitech USB receiver. Requires a Mac with Apple silicon
and macOS 14 or later.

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
- If you give the gesture button an action, macOS also asks for Input
  Monitoring (see [Gesture button](#gesture-button)).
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

## Battery
The menu shows the mouse's battery level. It's checked when you open the menu
and every 5 minutes.

- **Over Bluetooth,** it's read from macOS, the same value as
  `pmset -g accps`. Just after the mouse connects, macOS can report 100% until
  the mouse sends its real level.
- **Through the USB receiver,** macOS doesn't report it, so LogiMouse asks the
  mouse itself over HID++. The line is hidden if the mouse doesn't answer, for
  example while it's asleep.

## Settings
Choose **Settings…** (⌘,) from the menu bar icon.

- **Buttons:** pick an action for the middle, back and forward buttons, each
  direction of the thumb wheel, and the gesture button (click, or hold and
  move up/down/left/right). Actions include swipe back/forward, Mission
  Control, App Exposé, Show Desktop, switching Spaces, tabs, zoom, volume,
  media and brightness keys, or any keyboard shortcut. Back and forward start
  as swipes, and everything else as the mouse's normal behaviour.
- **App overrides:** add an app with **+** to give it its own actions. Anything
  left as "Same as All Apps" follows the main settings. Chrome, Firefox,
  Edge, Brave and Arc start with back/forward passed straight through, and VS
  Code / Sublime Text with ⌃- / ⌃⇧-.
- **Pointer & Scrolling:** tracking speed and acceleration (once you turn on
  custom pointer settings), scroll direction, scroll speed, smooth scrolling,
  thumb wheel direction and how far it turns per repeated action, and swapping
  the left and right buttons. These affect only the Logitech mouse.
  The trackpad and other mice keep their System Settings.

Settings are stored in `defaults read au.bradleyford.LogiMouse Settings`, signed
with a key that LogiMouse keeps in your login keychain. If anything else changes
them (`defaults write` included), LogiMouse doesn't use them: it starts from its
defaults and tells you. Builds signed to run locally look like a new app to
macOS after each rebuild, and so can a build signed with a different
certificate. The first launch after such a build you made yourself can ask for
your login keychain password; choose **Always Allow** then. If the
prompt appears at any other time, choose **Deny**, because something else may
have replaced the key.

### Gesture button
The gesture button needs **Input Monitoring** permission (System Settings →
Privacy & Security). Its current status is shown under the gesture button's
actions in Settings.

- **Through the Logitech USB receiver,** you can choose actions for a click and
  for holding the button and moving. LogiMouse takes the button over again
  whenever the mouse reconnects to the receiver or wakes up.
- **Over Bluetooth,** LogiMouse takes the button over in the same way, which
  gives the click and holding and moving. macOS blocks this while another app
  has secure keyboard entry on: while you type in a password field, and while
  Terminal or iTerm2 is in front with Secure Keyboard Entry checked in its app
  menu. The menu bar icon shows a lock then, and the ⓘ next to "Gesture button"
  in Settings lists the apps that recently had it on.
- **If macOS refuses to let LogiMouse take the button over Bluetooth,** only
  the click can be changed. On its own the mouse types ⌘⇥ when you click it,
  which switches apps. Once you choose an action for the
  click, LogiMouse has macOS ignore those keys from the mouse and runs your
  action instead. Keyboards aren't affected. For about a second after the mouse
  connects, a click can still switch apps.

## Tests
The settings model, HID++ report parsing, and the decisions about buttons, the
thumb wheel and gestures have unit tests that run without a mouse (or a Mac):
```bash
swift test
```

## Other customising
- **Which devices turn it on:** edit `deviceNames` at the top of `Devices.swift`.
  Run `hidutil list` to see what your Mac calls each device.
