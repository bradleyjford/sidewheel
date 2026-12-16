// The gesture button over Bluetooth, when macOS refuses HID++ there (see HIDPP.swift).
//
// The mouse then acts on its own: each click types ⌘⇥. PointerControl has macOS drop those
// two keys when they come from the mouse, and this detects the click from the mouse's
// own key reports. Only clicks can be detected, not holding the button and moving.
//
// Needs Input Monitoring permission. Only the mouse is opened, never a keyboard.

import Foundation
import IOKit.hid

@MainActor
final class BluetoothGestureButton {
    private var devices: [IOHIDDevice] = []
    /// Kept for as long as its devices are in use
    private var manager: IOHIDManager?
    var onClick: (() -> Void)?

    /// The mice listed in `deviceNames` that are connected over Bluetooth
    private static func connectedMice(_ mgr: IOHIDManager) -> [IOHIDDevice] {
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: logitechVendorID] as CFDictionary)
        return (IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice> ?? []).filter {
            IOHIDDeviceConformsTo($0, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Mouse))
                && isBluetoothMouse(
                    product: IOHIDDeviceGetProperty($0, kIOHIDProductKey as CFString) as? String,
                    transport: IOHIDDeviceGetProperty($0, kIOHIDTransportKey as CFString) as? String)
        }
    }

    static var isMouseConnected: Bool { !connectedMice(makeManager()).isEmpty }

    private static func makeManager() -> IOHIDManager {
        IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    /// Starts listening for clicks. False if no mouse could be opened.
    func start() -> Bool {
        stop()
        // The callback is only registered while this object's owner keeps it (the app's lifetime)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let mgr = Self.makeManager()
        manager = mgr
        for d in Self.connectedMice(mgr) {
            let opened = IOHIDDeviceOpen(d, IOOptionBits(kIOHIDOptionsTypeNone))
            if debugLogging {
                logger.info("gesture button (Bluetooth): open \(UInt32(bitPattern: opened), format: .hex)")
            }
            guard opened == kIOReturnSuccess else { continue }
            // Only the keys the mouse types, not its movement or buttons
            IOHIDDeviceSetInputValueMatching(d, [kIOHIDElementUsagePageKey: kHIDPage_KeyboardOrKeypad] as CFDictionary)
            IOHIDDeviceRegisterInputValueCallback(
                d,
                { ctx, _, _, value in
                    guard let ctx, IOHIDElementGetUsage(IOHIDValueGetElement(value)) == UInt32(kHIDUsage_KeyboardTab),
                        IOHIDValueGetIntegerValue(value) == 1
                    else { return }
                    // Scheduled on the main run loop (below), so this runs on the main thread
                    MainActor.assumeIsolated {
                        Unmanaged<BluetoothGestureButton>.fromOpaque(ctx).takeUnretainedValue().clicked()
                    }
                }, ctx)
            IOHIDDeviceScheduleWithRunLoop(d, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            devices.append(d)
        }
        return !devices.isEmpty
    }

    func stop() {
        for d in devices {
            IOHIDDeviceRegisterInputValueCallback(d, nil, nil)
            IOHIDDeviceUnscheduleFromRunLoop(d, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDDeviceClose(d, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        devices = []
        manager = nil
    }

    private func clicked() {
        if debugLogging { logger.info("gesture button clicked (Bluetooth)") }
        onClick?()
    }
}
