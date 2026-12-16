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

    /// Creates the event tap. False until Sidewheel has Accessibility permission.
    func startTap() -> Bool {
        events.installTap()
    }

    /// Active while the mouse is connected and the user hasn't paused Sidewheel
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
        if old.usesGestureButton != new.usesGestureButton || old.usesGestureClick != new.usesGestureClick
            || old.usesGestureMovement != new.usesGestureMovement
        {
            refreshGestureButton()
        }
    }

    /// Lets go of everything before the app quits
    func shutdown() {
        events.shutdown()
        releaseGestureButton()
    }

    // MARK: Gesture button (HID++, or BluetoothGestureButton where Bluetooth refuses it)

    private let bluetoothButton = BluetoothGestureButton()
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
        if BluetoothGestureButton.isMouseConnected {
            store.gestureButtonStatus = "Connecting…"
            tryBluetoothHIDPP(Self.bluetoothHIDPPDevices(), s.settings, generation: gestureGeneration)
        } else {
            startReceivers(s.settings)
        }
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

    /// Logitech HID devices on a vendor usage page: 0xFF00 is where receivers speak
    /// HID++, 0xFF43 where Bluetooth devices do. Never the keyboard or plain mouse
    /// interfaces of other devices.
    private static func vendorHIDDevices() -> [IOHIDDevice] {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [[String: Int]] = [0xFF00, 0xFF43].map {
            [kIOHIDVendorIDKey: logitechVendorID, kIOHIDDeviceUsagePageKey: $0]
        }
        IOHIDManagerSetDeviceMatchingMultiple(mgr, matching as CFArray)
        return Array((IOHIDManagerCopyDevices(mgr) as? Set<IOHIDDevice>) ?? [])
    }

    /// Where to try HID++ with a Bluetooth mouse, best first: the device behind its
    /// pointer service, then any of its vendor interfaces
    private static func bluetoothHIDPPDevices() -> [IOHIDDevice] {
        let vendor = vendorHIDDevices().filter {
            isBluetoothMouse(
                product: IOHIDDeviceGetProperty($0, kIOHIDProductKey as CFString) as? String,
                transport: IOHIDDeviceGetProperty($0, kIOHIDTransportKey as CFString) as? String)
        }
        var seen = Set<UInt64>()
        return (PointerControl.shared.bluetoothMouseDevices() + vendor).filter {
            guard let id = registryID(of: $0) else { return true }
            return seen.insert(id).inserted
        }
    }

    /// Tries HID++ on each Bluetooth candidate in turn and keeps the first that diverts
    /// the button (only one, so a click isn't reported twice). If none does, falls
    /// back to detecting clicks alone.
    private func tryBluetoothHIDPP(_ candidates: [IOHIDDevice], _ settings: Settings, generation: Int) {
        guard let dev = candidates.first else {
            store.gestureButtonStatus = startBluetoothButton(settings)
            if debugLogging {
                logger.info("gesture button (Bluetooth): \(self.store.gestureButtonStatus, privacy: .public)")
            }
            return
        }
        let rest = Array(candidates.dropFirst())
        guard let d = openHIDPP(dev) else {
            tryBluetoothHIDPP(rest, settings, generation: generation)
            return
        }
        d.discover(indices: [HIDPPDevice.directIndex]) { [weak self, weak d] in
            guard let self, let d, generation == self.gestureGeneration else { return }
            d.divert(cid: HIDPPDevice.gestureButtonCID, rawXY: settings.usesGestureMovement) { [weak self, weak d] ok in
                guard let self, let d, generation == self.gestureGeneration else { return }
                if ok {
                    self.store.gestureButtonStatus = "Active"
                    return
                }
                d.close()
                self.hidpp.removeAll { $0 === d }
                self.tryBluetoothHIDPP(rest, settings, generation: generation)
            }
        }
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

    /// Over Bluetooth without HID++, only clicks can be taken over. Returns the status to show.
    private func startBluetoothButton(_ settings: Settings) -> String {
        guard settings.usesGestureClick else {
            return
                "Hold + move isn't available over this Bluetooth connection. Works through the Logitech USB receiver."
        }
        bluetoothButton.onClick = { [weak self] in self?.gestureClicked() }
        guard bluetoothButton.start() else { return "Couldn't open the mouse" }
        guard PointerControl.shared.setGestureKeysBlocked(true) else {
            bluetoothButton.stop()  // the mouse would still switch apps as well
            return "Unavailable over this Bluetooth connection. Works through the Logitech USB receiver."
        }
        return settings.usesGestureMovement
            ? "Active for clicks. Hold + move needs the Logitech USB receiver." : "Active"
    }

    private func gestureClicked() {
        let s = events.current
        guard s.active else { return }
        perform(s.settings.action(for: .gestureClick, app: s.frontBundleID))
    }

    /// Hands the gesture button back to the mouse and closes the devices
    private func releaseGestureButton() {
        bluetoothButton.stop()
        PointerControl.shared.setGestureKeysBlocked(false)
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
