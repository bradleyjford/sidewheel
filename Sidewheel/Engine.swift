// Follows the frontmost app on the main actor, and publishes what event handling needs
// (see EventHandler).

import Cocoa

@MainActor
final class Engine {
    static let shared = Engine()
    private let events: EventHandler

    private init() {
        events = EventHandler(EngineState(frontBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier))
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
        events.setActive(connected && !paused)
    }

    func shutdown() {
        events.shutdown()
    }
}
