// Which permissions Sidewheel has, for the setup window, Settings and the menu.

import ApplicationServices
import Cocoa
import Combine
import IOKit.hid

@MainActor
final class SetupStatus: ObservableObject {
    static let shared = SetupStatus()

    enum Control {
        case allowed
        case missing
        /// Given for chosen apps only (see ControlPermission.isLimitedToChosenApps)
        case limited
    }

    /// The permission to handle and post events (see ControlPermission)
    @Published private(set) var control = Control.missing
    /// Needed only for the gesture button
    @Published private(set) var inputMonitoring = SetupStatus.hasInputMonitoring
    /// Set by the app
    @Published var mouseConnected = false

    /// The permission was taken away after the event tap was made, which leaves the tap useless
    private var tapLostPermission = false

    private static var hasInputMonitoring: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    func refresh() {
        let engine = Engine.shared
        let trusted = AXIsProcessTrusted()
        if tapLostPermission && trusted { _ = engine.startTap() }
        tapLostPermission = engine.isTapInstalled && !trusted

        let newControl: Control
        if ControlPermission.current.isLimitedToChosenApps {
            newControl = .limited
        } else {
            newControl = trusted && engine.isTapInstalled ? .allowed : .missing
        }
        if control != newControl { control = newControl }

        let newInputMonitoring = Self.hasInputMonitoring
        if inputMonitoring != newInputMonitoring {
            inputMonitoring = newInputMonitoring
            engine.refreshGestureButton()
        }
    }

    func openControlSettings() {
        if !ControlPermission.current.canBeLimited {
            // Adds Sidewheel to the list, and shows macOS's own message.
            // The value of kAXTrustedCheckOptionPrompt (a C global var, which Swift 6 won't read directly)
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        // This opens the right page whatever macOS calls it (see ControlPermission)
        openPrivacySettings("Privacy_Accessibility")
    }

    func openInputMonitoringSettings() {
        openPrivacySettings("Privacy_ListenEvent")
    }

    private func openPrivacySettings(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") {
            NSWorkspace.shared.open(url)
        }
    }
}
