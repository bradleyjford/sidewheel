// The menu bar item and its menu, and what happens as mice come and go.

import Cocoa
import IOKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem!
    let permissionItem = NSMenuItem(
        title: "Open Accessibility Settings…", action: #selector(openAccessibility), keyEquivalent: "")
    let toggleItem = NSMenuItem(title: "Pause", action: #selector(toggle), keyEquivalent: "p")
    let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
    var userPaused = false
    var mouseConnected = false
    var notifyPort: IONotificationPortRef?
    var iterators: [io_iterator_t] = []
    let engine = Engine.shared

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.isVisible = false

        let menu = NSMenu()
        permissionItem.target = self
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        toggleItem.target = self
        menu.addItem(toggleItem)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit LogiMouse", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        // Ask for Accessibility permission once (shows the system prompt)
        // The value of kAXTrustedCheckOptionPrompt (a C global var, which Swift 6 won't read directly)
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)

        updateLoginItem()
        startTap()
        startWatching()
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.shutdown()
    }

    // MARK: Event tap

    func startTap() {
        guard engine.startTap() else {
            if debugLogging { logger.info("tapCreate failed (no Accessibility permission?), retrying") }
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
        var it: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, logitechHIDMatching(), &it) == KERN_SUCCESS {
            var s = IOIteratorNext(it)
            while s != 0 {
                if let name = IORegistryEntryCreateCFProperty(s, "Product" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? String,
                    deviceNames.contains(where: { name.contains($0) })
                {
                    found = true
                }
                IOObjectRelease(s)
                s = IOIteratorNext(it)
            }
            IOObjectRelease(it)
        }
        mouseConnected = found
        if debugLogging { logger.info("rescan: mouseConnected=\(found)") }
        applyState()
    }

    // MARK: Actions

    @objc func toggle() {
        userPaused.toggle()
        applyState()
    }

    @objc func openAccessibility() {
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
        let symbol: String
        if !engine.isTapInstalled {
            symbol = "exclamationmark.triangle"
        } else if userPaused {
            symbol = "computermouse"
        } else {
            symbol = "computermouse.fill"
        }
        permissionItem.isHidden = engine.isTapInstalled
        toggleItem.isHidden = !engine.isTapInstalled
        toggleItem.title = userPaused ? "Resume" : "Pause"
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "LogiMouse") {
            img.isTemplate = true
            statusItem.button?.image = img
            statusItem.button?.title = ""
        } else {
            statusItem.button?.title = "🖱"
        }
    }
}
