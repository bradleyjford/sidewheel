// Sidewheel — makes a Logitech mouse's back and forward buttons navigate on macOS.
// Menu bar only (no Dock icon). Active while a matching mouse/receiver is connected.

import Cocoa

let app = NSApplication.shared
let appDelegate = AppDelegate()  // NSApplication holds its delegate weakly
app.delegate = appDelegate
app.setActivationPolicy(.accessory)  // menu bar only, no Dock icon
app.run()
