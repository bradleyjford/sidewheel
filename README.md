<h1 align="center">
  <img src="docs/icon.png" width="128" height="128" alt=""><br>
  Sidewheel
</h1>

A small menu bar app that remaps a Logitech mouse's extra buttons and wheels
on macOS, and gives it its own pointer and scrolling settings. It stays
dormant, with its menu bar icon hidden, until it sees your Logitech MX Master
(over Bluetooth) or a Logitech USB receiver. Requires a Mac with Apple silicon
and macOS 14 or later.

## Install
1. Download the latest `Sidewheel-<version>.dmg` from
   [Releases](https://github.com/bradleyjford/sidewheel/releases/latest).
2. Open it and drag Sidewheel into Applications.
3. Open Sidewheel from Applications.

To update, choose Quit from the menu bar icon, then do the same again and
replace the old copy. Your settings are kept.

## First run
- When macOS asks, allow Sidewheel in System Settings → Privacy &
  Security → Accessibility. Until you do, the menu bar icon is a warning
  triangle, and its menu has a shortcut to that settings page.
- If you give the gesture button an action, macOS also asks for Input
  Monitoring (see [Gesture button](#gesture-button)).
- To start it at login, choose **Launch at Login** from the menu bar icon.
- **Pause** in the same menu turns the remapping off until you choose
  **Resume**.

## Battery
The menu shows the mouse's battery level. It's checked when you open the menu
and every 5 minutes.

- **Over Bluetooth,** it's read from macOS, the same value as
  `pmset -g accps`. Just after the mouse connects, macOS can report 100% until
  the mouse sends its real level.
- **Through the USB receiver,** macOS doesn't report it, so Sidewheel asks the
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

Sidewheel signs its settings with a key that it keeps in your login keychain. If
anything else changes them, it doesn't use them: it starts from its defaults and
tells you. It doesn't normally ask for your keychain password. If a prompt for
Sidewheel's key appears unexpectedly, choose **Deny**, because something else may
have replaced the key.

### Gesture button
The gesture button needs **Input Monitoring** permission (System Settings →
Privacy & Security). Its current status is shown under the gesture button's
actions in Settings.

- **Through the Logitech USB receiver,** you can choose actions for a click and
  for holding the button and moving. Sidewheel takes the button over again
  whenever the mouse reconnects to the receiver or wakes up.
- **Over Bluetooth,** Sidewheel takes the button over in the same way, which
  gives the click and holding and moving. macOS blocks this while another app
  has secure keyboard entry on: while you type in a password field, and while
  Terminal or iTerm2 is in front with Secure Keyboard Entry checked in its app
  menu. The menu bar icon shows a lock then, and the ⓘ next to "Gesture button"
  in Settings lists the apps that recently had it on.
- **If macOS refuses to let Sidewheel take the button over Bluetooth,** only
  the click can be changed. On its own the mouse types ⌘⇥ when you click it,
  which switches apps. Once you choose an action for the
  click, Sidewheel has macOS ignore those keys from the mouse and runs your
  action instead. Keyboards aren't affected. For about a second after the mouse
  connects, a click can still switch apps.
