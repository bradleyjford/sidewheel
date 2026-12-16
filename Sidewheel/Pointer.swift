// Per-device pointer speed/acceleration, and the IDs used to tell this mouse's
// events apart from the trackpad's.

import Cocoa
import IOKit.hid

/// Event field holding the registry ID of the HID service that sent an event (undocumented)
let senderIDField = CGEventField(rawValue: 87)!

@MainActor
final class PointerControl {
    static let shared = PointerControl()
    private let client: IOHIDEventSystemClient
    private static let accelerationKey = "HIDMouseAcceleration" as CFString
    private static let resolutionKey = kIOHIDPointerResolutionKey as CFString
    private static let defaultResolution = 400 << 16  // 400 dpi, fixed point
    /// What each service (by registry ID) had before Sidewheel first changed it
    private var originals: [UInt64: (acceleration: CFTypeRef?, resolution: CFTypeRef?)] = [:]

    private init() {
        // The public "simple" client can read properties but not set them, so use the
        // full client. Falls back if it's gone.
        typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<IOHIDEventSystemClient>?
        if let sym = dlsym(dlopen(nil, RTLD_NOW), "IOHIDEventSystemClientCreate"),
            let c = unsafeBitCast(sym, to: CreateFn.self)(kCFAllocatorDefault)?.takeRetainedValue()
        {
            client = c
        } else {
            client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        }
        // A client only learns about devices that connect after it was made while it's
        // on a run loop. A mouse gets a new registry ID each time it connects, so without
        // this its events wouldn't be recognised after a reconnect.
        typealias ScheduleFn = @convention(c) (IOHIDEventSystemClient, CFRunLoop, CFString) -> Void
        if let sym = dlsym(dlopen(nil, RTLD_NOW), "IOHIDEventSystemClientScheduleWithRunLoop") {
            unsafeBitCast(sym, to: ScheduleFn.self)(client, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        } else if debugLogging {
            logger.info("can't follow mouse reconnects: IOHIDEventSystemClientScheduleWithRunLoop is missing")
        }
    }

    /// Logitech services that act as a mouse
    func mouseServices() -> [IOHIDServiceClient] {
        (IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []).filter {
            (IOHIDServiceClientCopyProperty($0, kIOHIDVendorIDKey as CFString) as? Int) == logitechVendorID
                && IOHIDServiceClientConformsTo($0, UInt32(kHIDPage_GenericDesktop), UInt32(kHIDUsage_GD_Mouse)) != 0
        }
    }

    private func registryID(_ s: IOHIDServiceClient) -> UInt64? {
        IOHIDServiceClientGetRegistryID(s) as? UInt64
    }

    func mouseRegistryIDs() -> Set<UInt64> {
        Set(mouseServices().compactMap(registryID))
    }

    /// The mouse's services, if it's connected over Bluetooth
    private func bluetoothMouseServices() -> [IOHIDServiceClient] {
        mouseServices().filter {
            isBluetoothMouse(
                product: IOHIDServiceClientCopyProperty($0, kIOHIDProductKey as CFString) as? String,
                transport: IOHIDServiceClientCopyProperty($0, kIOHIDTransportKey as CFString) as? String)
        }
    }

    /// The HID devices behind the mouse's services, if it's connected over Bluetooth.
    /// HID++ goes to these.
    func bluetoothMouseDevices() -> [IOHIDDevice] {
        bluetoothMouseServices().compactMap(registryID).compactMap { hidDevice(serviceRegistryID: $0) }
    }

    /// Key mappings that make macOS drop ⌘ and ⇥, which the mouse types over Bluetooth
    /// when its gesture button is clicked (the format `hidutil property` uses)
    private static let gestureKeyMappings: [[String: UInt64]] = [0x7_0000_00E3, 0x7_0000_002B].map {
        ["HIDKeyboardModifierMappingSrc": $0, "HIDKeyboardModifierMappingDst": 0x7_0000_0000]
    }

    /// Blocks or unblocks the gesture button's own ⌘⇥. Set on the mouse alone, so
    /// keyboards aren't affected. False if there was no mouse it could be set on.
    @discardableResult
    func setGestureKeysBlocked(_ blocked: Bool) -> Bool {
        let key = "UserKeyMapping" as CFString
        var done = false
        for s in bluetoothMouseServices() {
            let current = IOHIDServiceClientCopyProperty(s, key) as? [[String: UInt64]] ?? []
            let others = current.filter { !Self.gestureKeyMappings.contains($0) }  // keep any the user has set
            if !blocked && others.count == current.count { continue }
            let new = blocked ? others + Self.gestureKeyMappings : others
            if IOHIDServiceClientSetProperty(s, key, new as CFArray) { done = true }
        }
        return done
    }

    func apply(_ p: PointerSettings) {
        let services = mouseServices().compactMap { s in registryID(s).map { (id: $0, service: s) } }
        // A service that has gone away (disconnected) won't be back with the same ID
        let current = Set(services.map(\.id))
        originals = originals.filter { current.contains($0.key) }

        guard p.custom else {
            // Put back exactly what each service had. Services never changed are left alone.
            for (id, s) in services {
                guard let o = originals.removeValue(forKey: id) else { continue }
                let scaling = PointerSettings.systemScaling(
                    UserDefaults.standard.object(forKey: "com.apple.mouse.scaling") as? Double)
                IOHIDServiceClientSetProperty(
                    s, Self.accelerationKey,
                    o.acceleration ?? NSNumber(value: Int(scaling * 65536)))
                IOHIDServiceClientSetProperty(
                    s, Self.resolutionKey,
                    o.resolution ?? NSNumber(value: Self.defaultResolution))
            }
            if debugLogging { logger.info("pointer: restored") }
            return
        }
        let accel = p.acceleration ? p.speed : -1  // negative = no acceleration
        let resolution =
            p.acceleration
            ? Self.defaultResolution
            : Int(400.0 / max(0.1, p.linearSpeed) * 65536)  // lower dpi = faster
        for (id, s) in services {
            if originals[id] == nil {
                originals[id] = (
                    IOHIDServiceClientCopyProperty(s, Self.accelerationKey),
                    IOHIDServiceClientCopyProperty(s, Self.resolutionKey)
                )
            }
            IOHIDServiceClientSetProperty(s, Self.accelerationKey, NSNumber(value: Int(accel * 65536)))
            IOHIDServiceClientSetProperty(s, Self.resolutionKey, NSNumber(value: resolution))
        }
        if debugLogging { logger.info("pointer: accel=\(accel) resolution=\(resolution >> 16)") }
    }
}

// MARK: Smooth scrolling

/// Turns wheel notches into a short glide of pixel scroll events. Runs on the thread
/// that calls it (the event tap's), so the glide doesn't stall when the main thread is busy.
/// @unchecked Sendable: only ever used on that one thread, including its timer.
final class SmoothScroller: @unchecked Sendable {
    private var remaining = 0.0
    private var carry = 0.0
    private var flags: CGEventFlags = []
    private var timer: Timer?

    func add(_ pixels: Double, flags: CGEventFlags) {
        // Reversing direction cancels the rest of the old glide
        if remaining != 0 && (remaining < 0) != (pixels < 0) { remaining = 0 }
        remaining += pixels
        // Keep the modifier keys of the wheel event (⌘-scroll to zoom, ⇧-scroll sideways…)
        self.flags = flags
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.current.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        remaining = 0
        carry = 0
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        var step = remaining * 0.18
        if abs(remaining) < 1.5 { step = remaining }
        remaining -= step
        carry += step
        let whole = carry.rounded(.towardZero)
        carry -= whole
        if whole != 0,
            let e = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                wheel1: Int32(whole), wheel2: 0, wheel3: 0)
        {
            e.flags = flags
            e.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
            e.post(tap: .cghidEventTap)
        }
        if remaining == 0 || abs(remaining) < 0.5 { stop() }
    }
}
