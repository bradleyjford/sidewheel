// The Logitech devices Sidewheel looks for, and what it reads about them from the
// I/O Registry. Free functions with no shared state, so any thread can use them.

import Foundation
import IOKit
import IOKit.hid

// Names to look for in the "Product" field of `hidutil list`.
// "MX Master" = mouse over Bluetooth, "USB Receiver" = Logitech Unifying/Bolt receiver.
let deviceNames = ["MX Master", "USB Receiver"]
let logitechVendorID = 0x046D

/// Whether a device is one of `deviceNames` connected over Bluetooth
func isBluetoothMouse(product: String?, transport: String?) -> Bool {
    guard let product, let transport else { return false }
    return transport.contains("Bluetooth") && deviceNames.contains { product.contains($0) }
}

/// The HID device behind a HID service, given the service's registry ID: the service
/// itself if it is one, else the nearest parent that is
func hidDevice(serviceRegistryID id: UInt64) -> IOHIDDevice? {
    var entry = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(id))
    for _ in 0..<8 where entry != 0 {
        if IOObjectConformsTo(entry, kIOHIDDeviceKey) != 0 {
            defer { IOObjectRelease(entry) }
            return IOHIDDeviceCreate(kCFAllocatorDefault, entry)
        }
        var parent: io_registry_entry_t = 0
        let r = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
        IOObjectRelease(entry)
        entry = r == KERN_SUCCESS ? parent : 0
    }
    if entry != 0 { IOObjectRelease(entry) }
    return nil
}

/// A HID device's registry ID, to tell whether two IOHIDDevice objects are the same device
func registryID(of device: IOHIDDevice) -> UInt64? {
    var id: UInt64 = 0
    return IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &id) == KERN_SUCCESS ? id : nil
}

func drain(_ it: io_iterator_t) {
    var s = IOIteratorNext(it)
    while s != 0 { IOObjectRelease(s); s = IOIteratorNext(it) }
}

func logitechHIDMatching() -> CFDictionary {
    let d = IOServiceMatching("IOHIDDevice") as NSMutableDictionary
    d["IOPropertyMatch"] = ["VendorID": logitechVendorID]
    return d as CFDictionary
}
