// Decides what to do with each mouse event. Runs on the event tap's own thread (see
// EventTap); Engine publishes what it needs to know from the main actor.

import Cocoa
import os

struct Shortcut: Sendable {
    let key: CGKeyCode
    let flags: CGEventFlags
}

/// What the back and forward buttons do in an app
enum NavigationAction: Sendable {
    case swipe  // a trackpad-style swipe
    case keys(back: Shortcut, forward: Shortcut)  // the app's own shortcuts
    case passThrough  // the app sees the buttons themselves
}

/// Used for any app not listed in appRules (Safari, Finder, Xcode, Music…). Text views
/// ignore a swipe, so it can't type anything.
let defaultAction = NavigationAction.swipe

/// Per-app overrides, by bundle ID.
/// Find an app's ID with:  osascript -e 'id of app "AppName"'
let appRules: [String: NavigationAction] = [
    // Browsers understand mouse buttons 4/5 themselves
    "com.google.Chrome": .passThrough,
    "org.mozilla.firefox": .passThrough,
    "com.microsoft.edgemac": .passThrough,
    "com.brave.Browser": .passThrough,
    "company.thebrowser.Browser": .passThrough,  // Arc

    // Editors that don't navigate on swipes: their own back/forward shortcuts (⌃- / ⌃⇧-)
    "com.microsoft.VSCode": .keys(
        back: Shortcut(key: kVKMinus, flags: .maskControl),
        forward: Shortcut(key: kVKMinus, flags: [.maskControl, .maskShift])),
    "com.sublimetext.4": .keys(
        back: Shortcut(key: kVKMinus, flags: .maskControl),
        forward: Shortcut(key: kVKMinus, flags: [.maskControl, .maskShift])),
]

/// What event handling needs to know, published by the main actor
struct EngineState: Sendable {
    var active = false
    var frontBundleID: String?
}

/// Handles mouse events on the event tap's thread.
///
/// @unchecked Sendable: the state below `state` is only ever used on the tap's thread
/// (in handle(), and in blocks the tap runs between events). `state` is shared with
/// the main actor and protected by its lock.
final class EventHandler: @unchecked Sendable {
    private let state: OSAllocatedUnfairLock<EngineState>
    private var tap: EventTap!

    init(_ initial: EngineState) {
        state = OSAllocatedUnfairLock(initialState: initial)
        tap = EventTap { [unowned self] type, event in self.handle(type, event) }
    }

    var current: EngineState { state.withLock { $0 } }

    func update(_ change: @Sendable (inout EngineState) -> Void) {
        state.withLock { change(&$0) }
    }

    var isTapInstalled: Bool { tap.isInstalled }

    func installTap() -> Bool {
        tap.install([.otherMouseDown, .otherMouseUp])
    }

    func setActive(_ active: Bool) {
        let was = state.withLock { s in
            let was = s.active
            s.active = active
            return was
        }
        if was && !active { tap.perform { [unowned self] in self.swallowed = [] } }
        tap.setEnabled(active)
    }

    func shutdown() {
        tap.uninstall()
    }

    // MARK: Event handling

    private var swallowed: Set<Int64> = []  // buttons whose press was replaced by navigation

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        let s = current
        guard s.active, event.getIntegerValueField(.eventSourceUserData) != syntheticEventMarker else { return pass }
        let btn = event.getIntegerValueField(.mouseEventButtonNumber)
        guard btn == 3 || btn == 4 else { return pass }  // 3 = back, 4 = forward
        let down = type == .otherMouseDown
        if debugLogging { logger.info("button \(btn) \(down ? "down" : "up", privacy: .public)") }

        // A release goes the same way as its press
        if !down { return swallowed.remove(btn) != nil ? nil : pass }

        let back = btn == 3
        switch appRules[s.frontBundleID ?? ""] ?? defaultAction {
        case .passThrough:
            return pass
        case .swipe:
            postSwipe(back: back)
        case .keys(let backKeys, let forwardKeys):
            let k = back ? backKeys : forwardKeys
            sendKey(k.key, k.flags)
        }
        swallowed.insert(btn)
        return nil
    }
}
