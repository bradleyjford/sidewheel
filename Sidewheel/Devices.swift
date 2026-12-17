// The Logitech devices Sidewheel looks for, and what it reads about them from the
// I/O Registry. Free functions with no shared state, so any thread can use them.

import Foundation
import IOKit
import IOKit.hid
import IOKit.ps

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

/// Logitech's receivers all call themselves "USB Receiver"; the product ID says which kind.
func receiverName(productID: Int) -> String {
    switch productID {
    case 0xC548: return "Logi Bolt receiver"
    case 0xC52B, 0xC532: return "Unifying receiver"
    default: return "USB receiver"
    }
}

/// Logitech HID devices on the given vendor usage pages: 0xFF00 is where receivers
/// speak HID++, 0xFF43 where Bluetooth devices do. Never the keyboard or plain mouse
/// interfaces of other devices.
func logitechVendorHIDDevices(usagePages: [Int]) -> [IOHIDDevice] {
    let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    let matching: [[String: Int]] = usagePages.map {
        [kIOHIDVendorIDKey: logitechVendorID, kIOHIDDeviceUsagePageKey: $0]
    }
    IOHIDManagerSetDeviceMatchingMultiple(mgr, matching as CFArray)
    return Array((IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>) ?? [])
}

// MARK: Battery
// macOS reads the battery level of Bluetooth mice itself. Through the USB receiver it
// doesn't, and HIDPPDevice.receiverMouseBattery asks the mouse instead.
func readBatteryPercent() -> Int? {
    powerSourceBatteryPercent() ?? registryBatteryPercent() ?? systemProfilerBatteryPercent()
}

/// The level in macOS's list of accessory power sources (what `pmset -g accps` prints).
/// macOS updates it about once a minute while the mouse is connected, and it's there when
/// the other two sources have nothing. Listing accessories isn't public API: the function
/// and its type 4 (accessories) are what pmset uses.
func powerSourceBatteryPercent() -> Int? {
    typealias CopyByTypeFn = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
    guard let sym = dlsym(dlopen(nil, RTLD_NOW), "IOPSCopyPowerSourcesByType"),
        let info = unsafeBitCast(sym, to: CopyByTypeFn.self)(4)?.takeRetainedValue(),
        let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
    else { return nil }
    for source in sources {
        guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
            d[kIOPSVendorIDKey] as? Int == logitechVendorID,
            let name = d[kIOPSNameKey] as? String, deviceNames.contains(where: { name.contains($0) }),
            let level = d[kIOPSCurrentCapacityKey] as? Int,
            let full = d[kIOPSMaxCapacityKey] as? Int, full > 0, (0...full).contains(level)
        else { continue }
        return Int((Double(level) / Double(full) * 100).rounded())
    }
    return nil
}

/// The level as published in the I/O Registry under the mouse's HID device. A cheap
/// lookup, so it's tried first.
func registryBatteryPercent() -> Int? {
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, logitechHIDMatching(), &it) == KERN_SUCCESS else {
        return nil
    }
    defer { IOObjectRelease(it) }
    var result: Int?
    var s = IOIteratorNext(it)
    while s != 0 {
        if result == nil,
            let name = IORegistryEntryCreateCFProperty(s, "Product" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String,
            deviceNames.contains(where: { name.contains($0) }),
            let pct = IORegistryEntrySearchCFProperty(
                s, kIOServicePlane, "BatteryPercent" as CFString, kCFAllocatorDefault,
                IOOptionBits(kIORegistryIterateRecursively)) as? Int,
            (0...100).contains(pct)
        {
            result = pct
        }
        IOObjectRelease(s)
        s = IOIteratorNext(it)
    }
    return result
}

/// The level as system_profiler reports it. Slow (it starts a process and gathers all
/// Bluetooth information), so only used when the registry doesn't have it.
func systemProfilerBatteryPercent() -> Int? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
    p.arguments = ["SPBluetoothDataType", "-json"]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()

    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let controllers = root["SPBluetoothDataType"] as? [[String: Any]]
    else { return nil }
    for controller in controllers {
        for entry in controller["device_connected"] as? [[String: Any]] ?? [] {
            for (name, value) in entry {
                guard let props = value as? [String: Any],
                    deviceNames.contains(where: { name.contains($0) }),
                    let level = props["device_batteryLevelMain"] as? String,
                    let pct = Int(level.trimmingCharacters(in: CharacterSet(charactersIn: "% ")))
                else { continue }
                return pct
            }
        }
    }
    return nil
}
