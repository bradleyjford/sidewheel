// The decisions behind the mouse's buttons, thumb wheel and gestures, kept apart from
// the events themselves. Plain Swift, so the unit tests can build it on any platform.

import Foundation

extension Control {
    /// The control for a mouse event's button number, if it's one that can be remapped
    init?(buttonNumber: Int64) {
        switch buttonNumber {
        case 2: self = .middle
        case 3: self = .back
        case 4: self = .forward
        default: return nil
        }
    }
}

/// Remembers what each button-down became, so that the matching up and drags agree with
/// it even if the settings change while the button is held.
struct ButtonPresses {
    enum Outcome: Equatable {
        case pass  // let the event through
        case middleClick  // replace it with a middle button's
        case swallow  // drop it
        case run(ButtonAction)  // drop it, and run this action
    }

    private var passedThrough: Set<Int64> = []  // buttons whose down went to the app as-is
    private var middleHeld: Set<Int64> = []  // buttons acting as a middle button
    private var swallowed: Set<Int64> = []  // buttons whose down ran an action instead

    mutating func down(_ button: Int64, control: Control, action: ButtonAction) -> Outcome {
        switch action.kind {
        case .systemDefault:
            passedThrough.insert(button)
            return .pass
        case .middleClick:
            if control == .middle {
                passedThrough.insert(button)
                return .pass
            }
            middleHeld.insert(button)
            return .middleClick
        default:
            swallowed.insert(button)
            return .run(action)
        }
    }

    mutating func up(_ button: Int64) -> Outcome {
        if passedThrough.remove(button) != nil { return .pass }
        if middleHeld.remove(button) != nil { return .middleClick }
        if swallowed.remove(button) != nil { return .swallow }
        return .pass  // pressed before Sidewheel was watching: the app saw that press
    }

    /// What a drag with the button held should look like to the app
    func drag(_ button: Int64) -> Outcome {
        if middleHeld.contains(button) { return .middleClick }
        if swallowed.contains(button) { return .swallow }
        return .pass
    }

    /// Forgets every press. True if a middle button is down on the app's behalf, and
    /// needs letting go.
    mutating func releaseAll() -> Bool {
        let middleIsDown = !middleHeld.isEmpty
        self = ButtonPresses()
        return middleIsDown
    }
}

/// Decides once per press whether the left and right buttons are swapped, so a press
/// always ends as the button it started as.
struct SwappedPresses {
    enum Phase { case down, up, dragged }

    private var swapAtDown: [Int64: Bool] = [:]  // left (0) / right (1): swapped when pressed?

    mutating func isSwapped(_ button: Int64, _ phase: Phase, setting: Bool) -> Bool {
        switch phase {
        case .down:
            swapAtDown[button] = setting
            return setting
        case .up:
            return swapAtDown.removeValue(forKey: button) ?? false
        case .dragged:
            return swapAtDown[button] ?? false
        }
    }
}

/// Turns the thumb wheel's travel into repeated actions.
struct ThumbWheelRoll {
    /// A pause longer than this starts a new roll
    static let pause: TimeInterval = 0.4

    private var travel = 0.0
    private var last = Date.distantPast
    private var direction = 0

    /// How many times to run the action for this much travel (in lines). The first event
    /// of a roll fires at once, then one action per `step` of travel.
    mutating func turned(_ lines: Int64, direction newDirection: Int, step: Double, at now: Date) -> Int {
        if now.timeIntervalSince(last) > Self.pause || newDirection != direction { travel = 0 }
        last = now
        direction = newDirection
        var count = travel == 0 ? 1 : 0
        travel += Double(abs(lines))
        if travel >= step {
            count += 1
            travel = 1  // keep it non-zero so the roll doesn't fire again immediately
        }
        return count
    }

    mutating func reset() { travel = 0 }
}

/// Tells a click of the gesture button from holding it and moving.
struct GestureTracker {
    /// How far the mouse has to move, in its own units
    static let threshold = 60

    private var isDown = false
    private var fired = false
    private var dx = 0, dy = 0

    mutating func down() {
        isDown = true
        fired = false
        dx = 0
        dy = 0
    }

    /// The click, unless the press was already used for a movement
    mutating func up() -> Control? {
        isDown = false
        return fired ? nil : .gestureClick
    }

    /// The direction, once per press, when the mouse has moved far enough
    mutating func moved(_ x: Int, _ y: Int) -> Control? {
        guard isDown, !fired else { return nil }
        dx += x
        dy += y
        guard max(abs(dx), abs(dy)) >= Self.threshold else { return nil }
        fired = true
        if abs(dx) > abs(dy) { return dx > 0 ? .gestureRight : .gestureLeft }
        return dy > 0 ? .gestureDown : .gestureUp
    }

    /// For when the button's release will never come
    mutating func cancel() { isDown = false }
}
