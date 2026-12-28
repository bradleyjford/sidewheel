# Security

## Reporting a vulnerability
Please don't open a public issue. Report it privately instead: on this
repository's **Security** tab, click
[Report a vulnerability](https://github.com/bradleyjford/sidewheel/security/advisories/new).

It helps to include:
- the Sidewheel and macOS versions, and how the mouse is connected
- steps to reproduce it, or a proof of concept
- what an attacker could do with it, and what access they would need first

Sidewheel is maintained by one person in their spare time, so there's no
guaranteed response time and no bug bounty. Please allow time for a fix to be
released before you publish the details. You'll be credited in the advisory
unless you'd rather not be.

## Supported versions
Only the [latest release](https://github.com/bradleyjford/sidewheel/releases/latest)
gets security fixes. Sidewheel doesn't update itself or check for new versions. To
hear about them, choose Watch → Custom → Releases on this repository. **Check for
Updates…** in its menu opens the latest release in your browser, and **About
Sidewheel** shows the version you have.

## What Sidewheel can access
Sidewheel needs a powerful macOS permission: Accessibility, which macOS 27.3 and
later calls System & App Protection Override. It also asks for Input Monitoring if
you give the gesture button an action. A flaw that lets something else use those
permissions is serious, so Sidewheel is designed to limit that:

- **It doesn't monitor what you type.** It listens for mouse events, not keyboard
  events. It reads key presses only in its own Settings window, for example while
  you record a shortcut.
- **It has no networking code,** and collects no data.
- **It accepts only settings it saved itself.** They're signed with a key in your
  login keychain, so another program can't change what a button does by editing
  them.
- **Releases are signed and notarised.** They use Apple's Hardened Runtime, and
  don't have the entitlement that lets other programs attach to the app.

## What counts as a vulnerability
For example:
- another program using Sidewheel's permissions, or loading code into it
- getting around the check on its settings
- a mouse or other device making Sidewheel crash or run code
- Sidewheel recording or revealing what you type

These aren't vulnerabilities in Sidewheel:
- the permissions it needs, or the warnings macOS shows about them
- attacks that need administrator access, or a Mac that's already compromised
- problems in macOS, or in Logitech's software or firmware (please report those to
  Apple or Logitech)

If you're not sure, report it privately anyway.

## Checking a download
Download Sidewheel only from this repository's
[Releases](https://github.com/bradleyjford/sidewheel/releases). To check the
installed app, run:

```bash
spctl --assess --type execute --verbose /Applications/Sidewheel.app
```

It should say `accepted` and `source=Notarized Developer ID`.
