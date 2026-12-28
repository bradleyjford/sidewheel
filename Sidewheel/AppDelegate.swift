// The menu bar item and its menu, and what happens as mice come and go.

import Cocoa
import IOKit
import IOKit.hid
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    let connectionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let connectionRow = MenuInfoRow()
    let batteryItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let batteryRow = MenuInfoRow()
    var connection: Connection?
    let limitedPermissionItem = NSMenuItem(
        title: "Added with Choose Apps, which isn't enough", action: nil, keyEquivalent: "")
    let permissionItem = NSMenuItem(
        title: "Open \(ControlPermission.current.name) Settings…", action: #selector(openPermissionSettings),
        keyEquivalent: "")
    let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
    let toggleItem = NSMenuItem(title: "Pause", action: #selector(toggle), keyEquivalent: "")
    let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
    var batteryTimer: Timer?
    var batteryRefreshing = false
    var userPaused = false
    var mouseConnected = false
    var notifyPort: IONotificationPortRef?
    var iterators: [io_iterator_t] = []
    var settingsWindow: NSWindow?
    let engine = Engine.shared
    let store = SettingsStore.shared
    let secureInput = SecureInputMonitor.shared

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.isVisible = false

        let menu = NSMenu()
        connectionItem.view = connectionRow
        connectionItem.isEnabled = false
        connectionItem.isHidden = true
        menu.addItem(connectionItem)
        batteryItem.view = batteryRow
        batteryItem.isEnabled = false
        batteryItem.isHidden = true
        menu.addItem(batteryItem)
        limitedPermissionItem.isEnabled = false
        limitedPermissionItem.isHidden = true
        menu.addItem(limitedPermissionItem)
        permissionItem.target = self
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        settingsItem.target = self
        menu.addItem(settingsItem)
        toggleItem.target = self
        menu.addItem(toggleItem)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let aboutItem = NSMenuItem(title: "About Sidewheel", action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)
        let updatesItem = NSMenuItem(
            title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updatesItem.target = self
        updatesItem.toolTip = "Opens the latest release on GitHub"
        menu.addItem(updatesItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Sidewheel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.delegate = self
        statusItem.menu = menu

        NSApp.mainMenu = makeMainMenu(target: self)
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.windowClosed() }  // once it's gone
        }

        // Ask for permission once. This shows the system prompt, except on macOS 27.3 and later, which has none.
        // The value of kAXTrustedCheckOptionPrompt (a C global var, which Swift 6 won't read directly)
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)

        store.onChange = { [weak self] old, new in self?.settingsChanged(old, new) }
        secureInput.onChange = { [weak self] in self?.updateUI() }
        secureInput.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                self?.deviceChanged()
            }
        }

        updateLoginItem()
        startTap()
        startWatching()
        if let problem = store.loadProblem {
            Task { self.showSettingsProblem(problem.title, problem.detail) }
        }
    }

    func showSettingsProblem(_ title: String, _ detail: String) {
        if debugLogging { logger.info("settings: \(title, privacy: .public)") }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        NSApp.activate()
        alert.window.orderFrontRegardless()
        alert.runModal()
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.shutdown()
        var p = store.settings.pointer
        p.custom = false
        PointerControl.shared.apply(p)  // hand the pointer back to System Settings
    }

    // MARK: Event tap

    func startTap() {
        let limited = ControlPermission.current.isLimitedToChosenApps
        guard !limited, engine.startTap() else {
            if debugLogging {
                let reason = limited ? "permission is for chosen apps only" : "tapCreate failed (no permission?)"
                logger.info("\(reason, privacy: .public), retrying")
            }
            applyState()
            // Keep retrying until permission is granted
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                self?.startTap()
            }
            return
        }
        if debugLogging { logger.info("event tap created") }
        applyState()
    }

    // MARK: Device watching (reads the device registry only; opens no devices)

    func startWatching() {
        notifyPort = IONotificationPortCreate(kIOMainPortDefault)
        CFRunLoopAddSource(
            CFRunLoopGetMain(),
            IONotificationPortGetRunLoopSource(notifyPort).takeUnretainedValue(), .defaultMode)
        let cb: IOServiceMatchingCallback = { refcon, iterator in
            drain(iterator)  // must drain to keep notifications coming
            guard let refcon else { return }
            let me = Unmanaged<AppDelegate>.fromOpaque(refcon).takeUnretainedValue()
            // The notification port is on the main run loop (below), so this runs on the main thread
            MainActor.assumeIsolated { me.devicesChanged() }
        }
        let refcon = Unmanaged.passUnretained(self).toOpaque()  // the app delegate lives as long as the app
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var it: io_iterator_t = 0
            IOServiceAddMatchingNotification(notifyPort, type, logitechHIDMatching(), cb, refcon, &it)
            drain(it)
            iterators.append(it)
        }
        rescan()
    }

    /// Waits a moment for a device that's arriving or leaving to settle, then rescans
    func devicesChanged() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.rescan()
        }
    }

    func rescan() {
        var found = false
        var bluetooth: Connection?, receiver: Connection?
        var it: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, logitechHIDMatching(), &it) == KERN_SUCCESS {
            var s = IOIteratorNext(it)
            while s != 0 {
                func prop(_ k: String) -> Any? {
                    IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                }
                if let name = prop("Product") as? String, deviceNames.contains(where: { name.contains($0) }) {
                    found = true
                    if name.localizedCaseInsensitiveContains("receiver") {
                        receiver = .receiver(name: receiverName(productID: prop("ProductID") as? Int ?? 0))
                    } else if (prop("Transport") as? String ?? "").contains("Bluetooth") {
                        bluetooth = .bluetooth(name: name)
                    }
                }
                IOObjectRelease(s)
                s = IOIteratorNext(it)
            }
            IOObjectRelease(it)
        }
        mouseConnected = found
        // If the mouse is on Bluetooth, a receiver that's also plugged in is for something else
        connection = bluetooth ?? receiver
        updateConnectionItem()
        if debugLogging { logger.info("rescan: mouseConnected=\(found)") }
        applyState()
        deviceChanged()
        updateBatteryTimer()
    }

    /// Re-applies everything that a reconnect resets
    func deviceChanged() {
        engine.setMouseIDs(PointerControl.shared.mouseRegistryIDs())
        if mouseConnected { PointerControl.shared.apply(store.settings.pointer) }
        engine.refreshGestureButton()
    }

    func settingsChanged(_ old: Settings, _ new: Settings) {
        if old.pointer != new.pointer { PointerControl.shared.apply(new.pointer) }
        engine.settingsChanged(old, new)
    }

    func updateConnectionItem() {
        connectionItem.isHidden = (connection == nil)
        connectionItem.title = connection?.title ?? ""
        connectionRow.set(title: connectionItem.title, image: connection?.image)
    }

    // MARK: Battery

    func menuWillOpen(_ menu: NSMenu) {
        refreshBattery()
    }

    // Check every 5 minutes while the mouse is connected, so the value is fresh when the menu opens
    func updateBatteryTimer() {
        if mouseConnected {
            if batteryTimer == nil {
                // On the main run loop, so the block runs on the main thread
                let t = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshBattery() }
                }
                RunLoop.main.add(t, forMode: .common)
                batteryTimer = t
                refreshBattery()
            }
        } else {
            batteryTimer?.invalidate()
            batteryTimer = nil
            batteryItem.isHidden = true
        }
    }

    func refreshBattery() {
        guard mouseConnected, !batteryRefreshing else { return }
        batteryRefreshing = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let pct = readBatteryPercent()
            // .common so the menu updates even while it's open
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated {
                    if let pct {
                        self?.showBattery(pct)
                    } else {
                        // macOS has nothing for a mouse on the USB receiver: ask the mouse
                        HIDPPDevice.receiverMouseBattery { self?.showBattery($0) }
                    }
                }
            }
        }
    }

    private func showBattery(_ pct: Int?) {
        batteryRefreshing = false
        if debugLogging { logger.info("battery: \(pct.map { "\($0)%" } ?? "unavailable", privacy: .public)") }
        if let pct, mouseConnected {
            batteryItem.title = "Battery: \(pct)%"
            batteryRow.set(title: batteryItem.title, image: batteryIcon(pct))
            batteryItem.isHidden = false
        } else {
            batteryItem.isHidden = true
        }
    }

    // MARK: Actions

    @objc func openSettings() {
        if settingsWindow == nil {
            settingsWindow = makeSettingsWindow(store: store)
        }
        if let w = settingsWindow { bringToFront(w) }
    }

    /// Menu bar apps don't become active when their status item menu is used, so on
    /// recent macOS their windows open behind the frontmost app. Act like a regular
    /// app (with a Dock icon) while a window is open, and force the window forward.
    func bringToFront(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    /// Sidewheel's own windows that are open, as opposed to its status item and alerts
    private var openWindows: [NSWindow] {
        NSApp.windows.filter { ($0.isVisible || $0.isMiniaturized) && $0.styleMask.contains(.closable) }
    }

    private func windowClosed() {
        if openWindows.isEmpty { NSApp.setActivationPolicy(.accessory) }  // back to menu bar only
    }

    /// macOS's standard panel: the icon, name, version and copyright, with a link to the project
    @objc func showAbout() {
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        let link = NSAttributedString(
            string: "Sidewheel on GitHub",
            attributes: [
                .link: Links.repository, .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .paragraphStyle: centred,
            ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: link])
        if let panel = openWindows.first(where: { $0 !== settingsWindow }) { bringToFront(panel) }
    }

    /// Sidewheel makes no connections itself, so this opens the latest release in the browser
    @objc func checkForUpdates() {
        NSWorkspace.shared.open(Links.latestRelease)
    }

    @objc func toggle() {
        userPaused.toggle()
        applyState()
        engine.refreshGestureButton()  // a paused app hands the gesture button back to the mouse
    }

    @objc func openPermissionSettings() {
        // This opens the right page whatever macOS calls it (see ControlPermission)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
                if service.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = error.localizedDescription
            NSApp.activate()
            alert.window.orderFrontRegardless()
            alert.runModal()
        }
        updateLoginItem()
    }

    // MARK: State + UI

    func updateLoginItem() {
        loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
    }

    func applyState() {
        engine.setState(connected: mouseConnected, paused: userPaused)
        // Show the icon while the mouse is connected, or while permission is missing
        statusItem.isVisible = mouseConnected || !engine.isTapInstalled
        updateUI()
    }

    func updateUI() {
        let icon: NSImage?
        if !engine.isTapInstalled {
            icon = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Sidewheel")
        } else {
            icon = menuBarIcon(filled: !userPaused)
        }
        let limited = !engine.isTapInstalled && ControlPermission.current.isLimitedToChosenApps
        limitedPermissionItem.isHidden = !limited
        permissionItem.isHidden = engine.isTapInstalled
        permissionItem.toolTip =
            limited
            ? "Select Sidewheel, click −, then add it again with Override System Protections."
            : ControlPermission.current.help
        toggleItem.isHidden = !engine.isTapInstalled
        toggleItem.title = userPaused ? "Resume" : "Pause"
        let secureHolder = secureInput.current?.name
        let image =
            secureHolder == nil
            ? icon
            : icon.flatMap { lockBadged($0, accessibilityDescription: "Sidewheel, secure keyboard entry on") }
        if let img = image {
            img.isTemplate = true
            statusItem.button?.image = img
            statusItem.button?.title = ""
        } else {
            statusItem.button?.title = "🖱"
        }
        statusItem.button?.toolTip = secureHolder.map {
            "\($0) has secure keyboard entry on: macOS blocks the gesture button over Bluetooth"
        }
    }
}
