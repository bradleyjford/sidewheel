// The Logitech devices Sidewheel looks for, and what it reads about them from the
// I/O Registry. Free functions with no shared state, so any thread can use them.

import Foundation
import IOKit
import IOKit.hid

// Names to look for in the "Product" field of `hidutil list`.
// "MX Master" = mouse over Bluetooth, "USB Receiver" = Logitech Unifying/Bolt receiver.
let deviceNames = ["MX Master", "USB Receiver"]
let logitechVendorID = 0x046D

func drain(_ it: io_iterator_t) {
    var s = IOIteratorNext(it)
    while s != 0 { IOObjectRelease(s); s = IOIteratorNext(it) }
}

func logitechHIDMatching() -> CFDictionary {
    let d = IOServiceMatching("IOHIDDevice") as NSMutableDictionary
    d["IOPropertyMatch"] = ["VendorID": logitechVendorID]
    return d as CFDictionary
}
