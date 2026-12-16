// Follows settings and devices on the main actor, publishes what event handling needs
// (see EventHandler), and drives the gesture button over HID++.

import Cocoa
import IOKit.hid
import os

@MainActor
final class Engine {
    static let shared = Engine()
    let store = SettingsStore.shared
    private let events: EventHandler
    private var paused = false

    private init() {
        events = EventHandler(
            EngineState(
                settings: store.settings,
                frontBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier))
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [events] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            events.update { $0.frontBundleID = id }
        }
    }

    var isTapInstalled: Bool { events.isTapInstalled }

    /// Creates the event tap. False until LogiMouse has Accessibility permission.
    func startTap() -> Bool {
        events.installTap()
    }

    /// Active while the mouse is connected and the user hasn't paused LogiMouse
    func setState(connected: Bool, paused: Bool) {
        self.paused = paused
        events.setActive(connected && !paused)
    }

    func setMouseIDs(_ ids: Set<UInt64>) {
        if debugLogging && ids.isEmpty { logger.info("no mouse services found; events will be left alone") }
        events.update { $0.mouseIDs = ids }
    }

    func settingsChanged(_ old: Settings, _ new: Settings) {
        events.update { $0.settings = new }
        if old.swapButtons != new.swapButtons && events.isTapInstalled { _ = events.installTap() }
        if old.usesGestureButton != new.usesGestureButton || old.usesGestureMovement != new.usesGestureMovement {
            refreshGestureButton()
        }
    }

    /// Lets go of everything before the app quits
    func shutdown() {
        events.shutdown()
        releaseGestureButton()
    }

    // MARK: Gesture button (HID++ through a receiver)

    private var hidpp: [HIDPPDevice] = []
    /// Counts refreshes, so replies to an earlier one are ignored
    private var gestureGeneration = 0
    private var gesture = GestureTracker()

    /// Takes over (or releases) the gesture button, to match the settings. Only while
    /// active: when paused or disconnected, the button goes back to the mouse.
    func refreshGestureButton() {
        releaseGestureButton()
        gestureGeneration += 1
        let s = events.current
        guard s.active else { store.gestureButtonStatus = paused ? "Paused" : "Not connected"; return }
        guard s.settings.usesGestureButton else { store.gestureButtonStatus = "Off (no actions set)"; return }

        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            store.gestureButtonStatus = "Needs Input Monitoring permission (System Settings → Privacy & Security)"
            return
        }
        startReceivers(s.settings)
    }

    /// Opens a HID device for HID++ and passes its button reports on
    private func openHIDPP(_ dev: IOHIDDevice) -> HIDPPDevice? {
        let maxOut = IOHIDDeviceGetProperty(dev, kIOHIDMaxOutputReportSizeKey as CFString) as? Int ?? 0
        guard maxOut >= HIDPPReport.longLength else { return nil }
        let product = IOHIDDeviceGetProperty(dev, kIOHIDProductKey as CFString) as? String ?? "?"
        let d = HIDPPDevice(device: dev, product: product)
        guard d.open() else { return nil }
        d.onButton = { [weak self] cid, down in
            if cid == HIDPPDevice.gestureButtonCID { self?.gestureButton(down: down) }
        }
        d.onRawXY = { [weak self] dx, dy in self?.gestureMoved(dx, dy) }
        hidpp.append(d)
        return d
    }

    /// Logitech receivers' HID++ interfaces (vendor usage page 0xFF00). Never the
    /// keyboard or plain mouse interfaces.
    private static func vendorHIDDevices() -> [IOHIDDevice] {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Int] = [kIOHIDVendorIDKey: logitechVendorID, kIOHIDDeviceUsagePageKey: 0xFF00]
        IOHIDManagerSetDeviceMatching(mgr, matching as CFDictionary)
        return Array((IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>) ?? [])
    }

    /// Through receivers: diverts the button on each paired device that has it, and
    /// again whenever one of them reconnects
    private func startReceivers(_ settings: Settings) {
        let generation = gestureGeneration
        let rawXY = settings.usesGestureMovement
        let slots: [UInt8] = [1, 2, 3, 4, 5, 6]
        var left = 0, anyOK = false
        store.gestureButtonStatus = "Connecting…"
        for dev in Self.vendorHIDDevices() {
            guard let d = openHIDPP(dev) else { continue }
            left += 1
            d.onConnection = { [weak self, weak d] slot, connected in
                guard let self, let d, generation == self.gestureGeneration else { return }
                guard connected else {
                    self.gesture.cancel()  // its release will never come
                    return
                }
                d.discover(indices: [slot]) { [weak self, weak d] in
                    d?.divert(cid: HIDPPDevice.gestureButtonCID, rawXY: rawXY, indices: [slot]) { [weak self] ok in
                        guard let self, ok, generation == self.gestureGeneration else { return }
                        self.store.gestureButtonStatus = "Active"
                    }
                }
            }
            // Notifications first, so a mouse that connects during discovery is still seen
            d.enableConnectionNotifications { [weak self, weak d] _ in
                guard let self, let d, generation == self.gestureGeneration else { return }
                d.discover(indices: slots) { [weak self, weak d] in
                    guard let self, let d, generation == self.gestureGeneration else { return }
                    d.divert(cid: HIDPPDevice.gestureButtonCID, rawXY: rawXY) { [weak self] ok in
                        guard let self, generation == self.gestureGeneration else { return }
                        anyOK = anyOK || ok
                        left -= 1
                        if left == 0 && self.store.gestureButtonStatus != "Active" {
                            self.store.gestureButtonStatus = anyOK ? "Active" : "Not found on the connected mouse"
                        }
                    }
                }
            }
        }
        if left == 0 { store.gestureButtonStatus = "Not connected" }
    }

    /// Hands the gesture button back to the mouse and closes the devices
    private func releaseGestureButton() {
        for d in hidpp {
            d.undivertNow(cid: HIDPPDevice.gestureButtonCID)
            d.close()
        }
        hidpp = []
        gesture.cancel()
    }

    private func gestureButton(down: Bool) {
        let s = events.current
        guard s.active else { return }
        if down {
            gesture.down()
        } else if let click = gesture.up() {
            perform(s.settings.action(for: click, app: s.frontBundleID))
        }
    }

    private func gestureMoved(_ dx: Int, _ dy: Int) {
        guard let direction = gesture.moved(dx, dy) else { return }
        let s = events.current
        perform(s.settings.action(for: direction, app: s.frontBundleID))
    }
}
