// Performing actions: swipes and key presses.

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

let kVKMinus: CGKeyCode = 27

func sendKey(_ key: CGKeyCode, _ flags: CGEventFlags) {
    let src = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down)
        e?.flags = flags
        e?.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        e?.post(tap: .cghidEventTap)
    }
}
