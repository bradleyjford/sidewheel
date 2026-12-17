// HID++: Logitech's vendor protocol. HID++ 2.0 takes over ("diverts") the gesture
// button so its presses and movement come to this app. Receivers also speak HID++ 1.0
// themselves, which is used to hear when the mouse reconnects to them.
//
// Works through a Logitech USB receiver (device indices 1-6), and over Bluetooth by
// writing to the mouse's own HID device (index 0xFF). macOS refuses those output
// reports (kIOReturnNotPermitted) while another app has Secure Event Input on.

import Foundation
import IOKit.hid
import os

/// Used on the main actor: its input reports are delivered on the main run loop.
@MainActor
final class HIDPPDevice {
    static let reprogControlsV4: UInt16 = 0x1B04
    static let gestureButtonCID: UInt16 = 0x00C3
    /// The index a device connected straight to the Mac (Bluetooth) answers at. Some
    /// reply and notify at 0x00 instead, which is treated the same.
    static let directIndex: UInt8 = 0xFF

    let device: IOHIDDevice
    let product: String
    /// Tells this object's replies apart from those to anything else using the device
    private let swID: UInt8
    /// IOKit writes input reports here for as long as the callback is registered, so
    /// it needs a stable address of its own (not a Swift array's temporary pointer).
    private static let reportBufferSize = 64
    private let reportBuffer: UnsafeMutablePointer<UInt8> = {
        let p = UnsafeMutablePointer<UInt8>.allocate(capacity: reportBufferSize)
        p.initialize(repeating: 0, count: reportBufferSize)
        return p
    }()

    private enum Reply { case ok([UInt8]), failed }
    private typealias Matcher = ([UInt8]) -> Reply?
    private var pending: (match: Matcher, done: ([UInt8]?) -> Void)?
    private var queue: [(bytes: [UInt8], match: Matcher, done: ([UInt8]?) -> Void)] = []
    private var timeout: Task<Void, Never>?
    /// device index -> feature index of REPROG_CONTROLS_V4
    private(set) var reprogIndex: [UInt8: UInt8] = [:]
    private var pressed: [UInt8: Set<UInt16>] = [:]
    /// The receiver's notification flags before this app turned on connection
    /// notifications, to put back when done (nil if it didn't change them)
    private var originalNotificationFlags: UInt32?

    var onButton: ((UInt16, Bool) -> Void)?
    var onRawXY: ((Int, Int) -> Void)?
    /// A receiver's paired device (slot 1-6) connected or lost its link
    var onConnection: ((UInt8, Bool) -> Void)?

    init(device: IOHIDDevice, product: String, softwareID: UInt8 = 0x0B) {
        self.device = device
        self.product = product
        swID = softwareID & 0x0F
    }

    deinit {
        // Released on the main thread, like everything else here. close() unregisters
        // the callback before the buffer goes away.
        MainActor.assumeIsolated {
            close()
            reportBuffer.deallocate()
        }
    }

    func open() -> Bool {
        guard IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return false }
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(
            device, reportBuffer, Self.reportBufferSize,
            { ctx, _, _, _, _, report, length in
                // Over Bluetooth this is the mouse itself, so every movement report comes
                // here too: skip anything that isn't HID++ before doing any work.
                guard let ctx, length >= 7, report[0] == HIDPPReport.shortID || report[0] == HIDPPReport.longID else {
                    return
                }
                let bytes = Array(UnsafeBufferPointer(start: report, count: min(length, 64)))
                // Scheduled on the main run loop (below), so this runs on the main thread
                MainActor.assumeIsolated {
                    let d = Unmanaged<HIDPPDevice>.fromOpaque(ctx).takeUnretainedValue()
                    d.inCallback = true
                    d.handle(bytes)
                    d.inCallback = false
                    // A reply can lead to this object being let go of. Keep it until IOKit
                    // has returned from this callback.
                    Task { @MainActor in withExtendedLifetime(d) {} }
                }
            }, ctx)
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        opened = true
        return true
    }
    private var opened = false
    /// Set while IOKit is calling the input report callback. IOKit holds a lock on the
    /// device then, and closing the device inside the callback breaks it (a crash).
    private var inCallback = false

    func close() {
        guard opened else { return }
        opened = false
        // Drop unsent requests and their callbacks (which also hold on to this object)
        timeout?.cancel()
        timeout = nil
        pending = nil
        queue = []
        if inCallback {
            Task { @MainActor in self.closeDevice() }  // once IOKit has returned
        } else {
            closeDevice()
        }
    }

    private func closeDevice() {
        IOHIDDeviceRegisterInputReportCallback(device, reportBuffer, Self.reportBufferSize, nil, nil)
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    // MARK: Requests

    /// Sends a HID++ 2.0 request as a long (0x11) report; done gets the 16 parameter
    /// bytes of the reply (nil on error/timeout)
    func request(
        index: UInt8, feature: UInt8, function: UInt8, params: [UInt8] = [], done: @escaping ([UInt8]?) -> Void
    ) {
        let swID = self.swID
        let indices: Set<UInt8> = index == Self.directIndex ? [Self.directIndex, 0x00] : [index]
        enqueue(
            report(index: index, feature: feature, function: function, params: params),
            match: { bytes in
                guard let r = HIDPPReport(bytes: bytes), indices.contains(r.deviceIndex) else { return nil }
                // Error replies carry the request's function and software ID in their first parameter
                if r.isError { return r.failedFeatureIndex == feature && r.params[0] & 0x0F == swID ? .failed : nil }
                guard r.softwareID == swID, r.featureIndex == feature, r.function == function else { return nil }
                return .ok(r.params)
            }, done: done)
    }

    /// Reads or writes a receiver register (HID++ 1.0); done gets its 3 bytes (nil on error/timeout)
    private func register(
        _ subID: UInt8, _ register: UInt8, value: [UInt8] = [0, 0, 0],
        done: @escaping ([UInt8]?) -> Void
    ) {
        enqueue(
            ReceiverHIDPP.request(subID, register: register, value: value),
            match: { bytes in
                switch ReceiverHIDPP.reply(bytes, to: subID, register: register) {
                case .value(let v): return .ok(v)
                case .error: return .failed
                case nil: return nil
                }
            }, done: done)
    }

    private func enqueue(_ bytes: [UInt8], match: @escaping Matcher, done: @escaping ([UInt8]?) -> Void) {
        queue.append((bytes, match, done))
        pump()
    }

    private func report(index: UInt8, feature: UInt8, function: UInt8, params: [UInt8]) -> [UInt8] {
        HIDPPReport(deviceIndex: index, featureIndex: feature, function: function, softwareID: swID, params: params)
            .bytes
    }

    private func write(_ bytes: [UInt8]) -> IOReturn {
        bytes.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(bytes[0]), $0.baseAddress!, $0.count)
        }
    }

    private func pump() {
        guard pending == nil, !queue.isEmpty else { return }
        let item = queue.removeFirst()
        pending = (item.match, item.done)
        let r = write(item.bytes)
        if r != kIOReturnSuccess {
            if debugLogging {
                logger.info(
                    "HID++ \(self.product, privacy: .public): write failed: \(UInt32(bitPattern: r), format: .hex)")
            }
            finish(nil)
            return
        }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.finish(nil) }
        }
    }

    private func finish(_ params: [UInt8]?) {
        timeout?.cancel()
        timeout = nil
        let p = pending
        pending = nil
        p?.done(params)
        pump()
    }

    private func handle(_ bytes: [UInt8]) {
        if let p = pending, let reply = p.match(bytes) {
            switch reply {
            case .ok(let params): finish(params)
            case .failed: finish(nil)
            }
            return
        }
        if let c = ReceiverHIDPP.connection(bytes) {
            if !c.connected { pressed[c.slot] = nil }
            onConnection?(c.slot, c.connected)
            return
        }
        guard let r = HIDPPReport(bytes: bytes), !r.isError else { return }
        let index = r.deviceIndex == 0x00 ? Self.directIndex : r.deviceIndex
        // Notifications (software ID 0) from the reprogrammable-controls feature
        guard r.softwareID == 0, let reprog = reprogIndex[index], r.featureIndex == reprog else { return }
        switch r.function {
        case 0:  // diverted buttons: the controls held now
            let now = r.heldControls
            let before = pressed[index] ?? []
            pressed[index] = now
            for cid in now.subtracting(before) { onButton?(cid, true) }
            for cid in before.subtracting(now) { onButton?(cid, false) }
        case 1:  // raw movement while a rawXY-diverted button is held
            let (dx, dy) = r.rawXY
            onRawXY?(dx, dy)
        default: break
        }
    }

    // MARK: High level

    /// Looks for REPROG_CONTROLS_V4 at each index (0xFF = direct/Bluetooth, 1-6 = receiver slots)
    func discover(indices: [UInt8], done: @escaping () -> Void) {
        for idx in indices { reprogIndex[idx] = nil }
        var left = indices.count
        for idx in indices {
            request(
                index: idx, feature: 0, function: 0,
                params: [UInt8(Self.reprogControlsV4 >> 8), UInt8(Self.reprogControlsV4 & 0xFF)]
            ) { [weak self] p in
                if let p, p[0] != 0 {
                    self?.reprogIndex[idx] = p[0]
                    if debugLogging {
                        logger.info(
                            "HID++ \(self?.product ?? "", privacy: .public): index \(idx) has REPROG_CONTROLS_V4")
                    }
                }
                left -= 1
                if left == 0 { done() }
            }
        }
    }

    /// Diverts a control at the given indices (all that have the feature if nil);
    /// done(true) if any accepted it
    func divert(cid: UInt16, rawXY: Bool, indices: [UInt8]? = nil, done: @escaping (Bool) -> Void) {
        let targets = reprogIndex.filter { indices?.contains($0.key) ?? true }
        guard !targets.isEmpty else { done(false); return }
        var left = targets.count, any = false
        let flags: UInt8 = rawXY ? 0x33 : 0x23  // 0x23: divert on, rawXY off
        for (idx, feat) in targets {
            request(index: idx, feature: feat, function: 3, params: [UInt8(cid >> 8), UInt8(cid & 0xFF), flags]) { p in
                if p != nil { any = true }
                left -= 1
                if left == 0 { done(any) }
            }
        }
    }

    /// Asks a receiver to report its devices connecting and disconnecting (0x41), so
    /// the button can be diverted again: the mouse forgets it whenever it reconnects
    /// or wakes. done(false) if the receiver didn't accept.
    func enableConnectionNotifications(done: @escaping (Bool) -> Void) {
        let bit = ReceiverHIDPP.wirelessNotifications
        register(ReceiverHIDPP.getRegister, ReceiverHIDPP.notificationsRegister) { [weak self] value in
            guard let self, let value else { done(false); return }
            let flags = ReceiverHIDPP.flags(value)
            if flags & bit != 0 { done(true); return }  // already on (e.g. Logi Options+)
            self.register(
                ReceiverHIDPP.setRegister, ReceiverHIDPP.notificationsRegister,
                value: ReceiverHIDPP.bytes(flags | bit)
            ) { [weak self] reply in
                if reply != nil { self?.originalNotificationFlags = flags }
                done(reply != nil)
            }
        }
    }

    /// Hands the control back to the mouse, and puts back the receiver's notification
    /// flags. Sent straight away, without queueing or waiting for replies, because it's
    /// used just before the device is closed or the app quits, when queued requests
    /// would never go out.
    func undivertNow(cid: UInt16) {
        guard opened else { return }
        for (idx, feat) in reprogIndex {
            _ = write(
                report(index: idx, feature: feat, function: 3, params: [UInt8(cid >> 8), UInt8(cid & 0xFF), 0x22]))
        }
        if let flags = originalNotificationFlags {
            _ = write(
                ReceiverHIDPP.request(
                    ReceiverHIDPP.setRegister, register: ReceiverHIDPP.notificationsRegister,
                    value: ReceiverHIDPP.bytes(flags)))
            originalNotificationFlags = nil
        }
    }

    // MARK: Battery

    /// The battery level of the mouse behind a Logitech receiver, in percent, which
    /// macOS doesn't report. Asks each paired device in turn. Opens the receiver
    /// separately, with its own software ID, so the gesture button's requests on the
    /// same receiver aren't disturbed. nil if no mouse answers (asleep, say).
    static func receiverMouseBattery(done: @escaping (Int?) -> Void) {
        let devices = logitechVendorHIDDevices(usagePages: [0xFF00]).compactMap { dev -> HIDPPDevice? in
            let maxOut = IOHIDDeviceGetProperty(dev, kIOHIDMaxOutputReportSizeKey as CFString) as? Int ?? 0
            guard maxOut >= HIDPPReport.longLength else { return nil }
            let product = IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String ?? "?"
            let d = HIDPPDevice(device: dev, product: product, softwareID: 0x0C)
            return d.open() ? d : nil
        }
        var candidates = devices.flatMap { d in (1...6).map { (d, UInt8($0)) } }
        func finish(_ pct: Int?) {
            devices.forEach { $0.close() }
            done(pct)
        }
        func next() {
            guard !candidates.isEmpty else { finish(nil); return }
            let (d, slot) = candidates.removeFirst()
            d.mouseBattery(at: slot) { pct in
                if let pct { finish(pct) } else { next() }
            }
        }
        next()
    }

    /// The feature index of a HID++ 2.0 feature on the device at an index (nil if it hasn't got it)
    private func featureIndex(_ feature: UInt16, at index: UInt8, done: @escaping (UInt8?) -> Void) {
        request(index: index, feature: 0, function: 0, params: [UInt8(feature >> 8), UInt8(feature & 0xFF)]) { p in
            done(p.flatMap { $0[0] != 0 ? $0[0] : nil })
        }
    }

    /// The battery level of the device at an index, if it's a mouse
    private func mouseBattery(at index: UInt8, done: @escaping (Int?) -> Void) {
        featureIndex(HIDPPBattery.deviceNameType, at: index) { [weak self] f in
            guard let self, let f else { done(nil); return }
            self.request(index: index, feature: f, function: 2) { [weak self] p in
                guard let self, let p, HIDPPBattery.isPointingDevice(type: p[0]) else { done(nil); return }
                self.featureIndex(HIDPPBattery.unifiedBattery, at: index) { [weak self] f in
                    guard let self else { done(nil); return }
                    if let f {
                        self.request(index: index, feature: f, function: 1) { done($0.flatMap(HIDPPBattery.percent)) }
                        return
                    }
                    self.featureIndex(HIDPPBattery.batteryStatus, at: index) { [weak self] f in
                        guard let self, let f else { done(nil); return }
                        self.request(index: index, feature: f, function: 0) { done($0.flatMap(HIDPPBattery.percent)) }
                    }
                }
            }
        }
    }
}
