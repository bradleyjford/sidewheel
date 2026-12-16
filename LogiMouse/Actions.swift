// Performing actions: swipes, key presses, media keys, Mission Control.

import Cocoa

// MARK: Synthetic swipe
// Not public API. These values were worked out by the authors of
// SensibleSideButtons/SaneSideButtons: a gesture event (type 29) with
// subtype 16 (navigation swipe), sent twice. The first event has phase 1
// (began), and the second has phase 4 (ended) plus the direction.
private let gestureEventType = CGEventType(rawValue: 29)  // NSEventTypeGesture
private let fieldGestureSubtype = CGEventField(rawValue: 110)  // 0x6E
private let fieldSwipeDirection = CGEventField(rawValue: 115)  // 0x73
private let fieldGesturePhase = CGEventField(rawValue: 132)  // 0x84
private let swipeSubtype: Int64 = 16  // kIOHIDEventTypeNavigationSwipe
private let swipeLeft: Int64 = 4, swipeRight: Int64 = 8  // left = back, right = forward

/// Marks events this app posts, so the event tap lets them through untouched
let syntheticEventMarker: Int64 = 0x4D42_5453  // "MBTS"

func postSwipe(back: Bool) {
    guard let type = gestureEventType, let fSub = fieldGestureSubtype,
        let fDir = fieldSwipeDirection, let fPhase = fieldGesturePhase
    else { return }
    for phase: Int64 in [1, 4] {
        guard let e = CGEvent(source: nil) else { continue }
        e.type = type
        e.flags = CGEventFlags(rawValue: 0x100)
        e.setIntegerValueField(fSub, value: swipeSubtype)
        e.setIntegerValueField(fPhase, value: phase)
        if phase == 4 { e.setIntegerValueField(fDir, value: back ? swipeLeft : swipeRight) }
        e.post(tap: .cghidEventTap)
    }
}

// MARK: Keys

let kVKTab: CGKeyCode = 48, kVKEqual: CGKeyCode = 24, kVKMinus: CGKeyCode = 27
let kVKLeftArrow: CGKeyCode = 123, kVKRightArrow: CGKeyCode = 124
private let arrowFlags: CGEventFlags = [.maskNumericPad, .maskSecondaryFn]  // what real arrow keys carry

/// The modifier keys, in the order they're pressed
private let modifierKeys: [(flag: CGEventFlags, key: CGKeyCode)] = [
    (.maskControl, 59), (.maskAlternate, 58), (.maskShift, 56), (.maskCommand, 55),
]

/// Presses and releases a key with modifiers. The modifier keys themselves go down
/// before it and up after it, like a person typing: macOS's own shortcuts, such as
/// ⌘⇥ for the app switcher, ignore a key that only carries the modifier flags.
func sendKey(_ key: CGKeyCode, _ flags: CGEventFlags) {
    let src = CGEventSource(stateID: .hidSystemState)
    let mods = modifierKeys.filter { flags.contains($0.flag) }
    func post(_ code: CGKeyCode, down: Bool, flags: CGEventFlags, modifier: Bool) {
        guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { return }
        if modifier { e.type = .flagsChanged }
        e.flags = flags
        e.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        e.post(tap: .cghidEventTap)
    }
    var held: CGEventFlags = []
    for m in mods {
        held.insert(m.flag)
        post(m.key, down: true, flags: held, modifier: true)
    }
    var f = held
    if (123...126).contains(key) { f.formUnion(arrowFlags) }
    post(key, down: true, flags: f, modifier: false)
    post(key, down: false, flags: f, modifier: false)
    for m in mods.reversed() {
        held.remove(m.flag)
        post(m.key, down: false, flags: held, modifier: true)
    }
}

// Media keys (NX_KEYTYPE_* from IOKit/hidsystem/ev_keymap.h)
private func sendMediaKey(_ key: Int32) {
    for down in [true, false] {
        let data1 = Int((key << 16) | ((down ? 0xA : 0xB) << 8))
        let ev = NSEvent.otherEvent(
            with: .systemDefined, location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00),
            timestamp: 0, windowNumber: 0, context: nil,
            subtype: 8, data1: data1, data2: -1)
        ev?.cgEvent?.post(tap: .cghidEventTap)
    }
}

// Mission Control.app takes an argument: none = Mission Control, 1 = Show Desktop, 2 = App Exposé.
// Started from a background queue: actions run on the event tap's thread, which
// shouldn't wait for a process to launch.
private func missionControl(_ arg: String?) {
    DispatchQueue.global(qos: .userInitiated).async {
        let p = Process()
        p.executableURL = URL(
            fileURLWithPath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control")
        p.arguments = arg.map { [$0] } ?? []
        try? p.run()
    }
}

// MARK: Middle click

func postMiddleClick(down: Bool) {
    let loc = CGEvent(source: nil)?.location ?? .zero
    let e = CGEvent(
        mouseEventSource: nil, mouseType: down ? .otherMouseDown : .otherMouseUp,
        mouseCursorPosition: loc, mouseButton: .center)
    e?.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
    e?.post(tap: .cghidEventTap)
}

// MARK: Perform

/// Runs a one-shot action. (.systemDefault and .middleClick are handled by the caller,
/// since they need the button's down and up.)
func perform(_ action: ButtonAction) {
    switch action.kind {
    case .systemDefault, .none: break
    case .back: postSwipe(back: true)
    case .forward: postSwipe(back: false)
    case .middleClick: postMiddleClick(down: true); postMiddleClick(down: false)
    case .missionControl: missionControl(nil)
    case .appExpose: missionControl("2")
    case .showDesktop: missionControl("1")
    case .spaceLeft: sendKey(kVKLeftArrow, .maskControl)
    case .spaceRight: sendKey(kVKRightArrow, .maskControl)
    case .nextTab: sendKey(kVKTab, .maskControl)
    case .previousTab: sendKey(kVKTab, [.maskControl, .maskShift])
    case .zoomIn: sendKey(kVKEqual, .maskCommand)
    case .zoomOut: sendKey(kVKMinus, .maskCommand)
    case .volumeUp: sendMediaKey(0)
    case .volumeDown: sendMediaKey(1)
    case .mute: sendMediaKey(7)
    case .brightnessUp: sendMediaKey(2)
    case .brightnessDown: sendMediaKey(3)
    case .playPause: sendMediaKey(16)
    case .nextTrack: sendMediaKey(17)
    case .previousTrack: sendMediaKey(18)
    case .shortcut:
        if let s = action.shortcut { sendKey(CGKeyCode(s.keyCode), CGEventFlags(rawValue: s.modifiers)) }
    }
}
