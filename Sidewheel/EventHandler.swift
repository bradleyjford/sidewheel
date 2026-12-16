// Decides what to do with each mouse event. Runs on the event tap's own thread (see
// EventTap); Engine publishes what it needs to know from the main actor.

import Cocoa
import os

/// What event handling needs to know, published by the main actor
struct EngineState: Sendable {
    var active = false
    /// Registry IDs of the Logitech mouse's HID services (matched against senderIDField)
    var mouseIDs: Set<UInt64> = []
    var settings = Settings()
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

    /// (Re)creates the tap for the events the settings need. Left and right clicks
    /// only matter for swapping them.
    func installTap() -> Bool {
        var types: [CGEventType] = [.otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel]
        if current.settings.swapButtons {
            types += [
                .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            ]
        }
        return tap.install(types)
    }

    func setActive(_ active: Bool) {
        let was = state.withLock { s in
            let was = s.active
            s.active = active
            return was
        }
        if was && !active { tap.perform { [unowned self] in self.releaseHeld() } }
        tap.setEnabled(active)
    }

    func shutdown() {
        tap.performAndWait { [unowned self] in self.releaseHeld() }
        tap.uninstall()
    }

    private let smooth = SmoothScroller()
    private var presses = ButtonPresses()
    private var swappedPresses = SwappedPresses()
    private var thumbRoll = ThumbWheelRoll()

    /// Only events from the Logitech mouse are changed. If its services can't be
    /// identified, nothing is, rather than every mouse and trackpad.
    private func fromMouse(_ e: CGEvent, _ ids: Set<UInt64>) -> Bool {
        if e.getIntegerValueField(.eventSourceUserData) == syntheticEventMarker { return false }
        return ids.contains(UInt64(bitPattern: e.getIntegerValueField(senderIDField)))
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let pass = Unmanaged.passUnretained(event)
        let s = current
        guard s.active, fromMouse(event, s.mouseIDs) else { return pass }

        switch type {
        case .otherMouseDown, .otherMouseUp:
            return handleButton(type == .otherMouseDown, event, s) ? pass : nil
        case .otherMouseDragged:
            dragged(event)
            return pass
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged:
            swap(type, event, s.settings.swapButtons)
            return pass
        case .scrollWheel:
            return handleScroll(event, s) ? pass : nil
        default:
            return pass
        }
    }

    /// Returns true to let the event through
    private func handleButton(_ down: Bool, _ event: CGEvent, _ s: EngineState) -> Bool {
        let btn = event.getIntegerValueField(.mouseEventButtonNumber)
        guard let control = Control(buttonNumber: btn) else { return true }
        if debugLogging { logger.info("button \(btn) \(down ? "down" : "up", privacy: .public)") }

        let outcome =
            down
            ? presses.down(btn, control: control, action: s.settings.action(for: control, app: s.frontBundleID))
            : presses.up(btn)
        switch outcome {
        case .pass: return true
        case .middleClick: postMiddleClick(down: down)
        case .swallow: break
        case .run(let action): perform(action)
        }
        return false
    }

    /// While a button is held, the mouse sends "dragged" events for it. Make them match
    /// what the app was told: a middle-button drag, or no button at all.
    private func dragged(_ e: CGEvent) {
        let btn = e.getIntegerValueField(.mouseEventButtonNumber)
        switch presses.drag(btn) {
        case .middleClick: e.setIntegerValueField(.mouseEventButtonNumber, value: 2)
        case .swallow: e.type = .mouseMoved
        case .pass, .run: break
        }
    }

    private func swap(_ type: CGEventType, _ event: CGEvent, _ setting: Bool) {
        let button: Int64 = (type == .leftMouseDown || type == .leftMouseUp || type == .leftMouseDragged) ? 0 : 1
        let phase: SwappedPresses.Phase
        switch type {
        case .leftMouseDown, .rightMouseDown: phase = .down
        case .leftMouseUp, .rightMouseUp: phase = .up
        default: phase = .dragged
        }
        guard swappedPresses.isSwapped(button, phase, setting: setting) else { return }
        let map: [CGEventType: CGEventType] = [
            .leftMouseDown: .rightMouseDown, .leftMouseUp: .rightMouseUp, .leftMouseDragged: .rightMouseDragged,
            .rightMouseDown: .leftMouseDown, .rightMouseUp: .leftMouseUp, .rightMouseDragged: .leftMouseDragged,
        ]
        guard let t = map[type] else { return }
        event.type = t
        event.setIntegerValueField(.mouseEventButtonNumber, value: button == 0 ? 1 : 0)
    }

    /// Returns true to let the event through
    private func handleScroll(_ e: CGEvent, _ st: EngineState) -> Bool {
        if e.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 { return true }
        let s = st.settings.scroll
        let a1 = e.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let a2 = e.getIntegerValueField(.scrollWheelEventDeltaAxis2)

        if a1 != 0 {
            // Main wheel
            let sign: Double = s.reverse ? -1 : 1
            if s.smooth {
                let pt = Double(e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
                let px = abs(pt) > abs(Double(a1)) * 12 ? pt : Double(a1) * 12
                smooth.add(px * sign * s.speed, flags: e.flags)
                return false
            }
            if sign != 1 || s.speed != 1 { scale(e, axis: 1, by: sign * s.speed) }
            return true
        }
        guard a2 != 0 else { return true }

        // Thumb wheel (horizontal)
        let sign: Int64 = s.reverseThumbWheel ? -1 : 1
        let dir = (a2 * sign) > 0 ? 1 : -1  // +1 = scroll left
        let a = st.settings.action(for: dir > 0 ? .thumbLeft : .thumbRight, app: st.frontBundleID)
        if a.kind == .systemDefault {
            if sign != 1 { scale(e, axis: 2, by: -1) }
            return true
        }
        if a.kind == .none { return false }
        for _ in 0..<thumbRoll.turned(a2, direction: dir, step: s.thumbWheelStep, at: Date()) { perform(a) }
        return false
    }

    private func scale(_ e: CGEvent, axis: Int, by k: Double) {
        let (lines, point, fixed): (CGEventField, CGEventField, CGEventField) =
            axis == 1
            ? (.scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1)
            : (.scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2)
        let l = Double(e.getIntegerValueField(lines)) * k
        e.setIntegerValueField(lines, value: Int64(l < 0 ? min(-1, l.rounded()) : max(1, l.rounded())))
        e.setIntegerValueField(point, value: Int64((Double(e.getIntegerValueField(point)) * k).rounded()))
        e.setDoubleValueField(fixed, value: e.getDoubleValueField(fixed) * k)
    }

    /// Lets go of anything still held down on the app's behalf, before the tap stops
    /// seeing the mouse (pause, disconnect, quit). Otherwise a synthetic middle button
    /// could stay down with no release ever coming.
    private func releaseHeld() {
        if presses.releaseAll() { postMiddleClick(down: false) }
        swappedPresses = SwappedPresses()
        thumbRoll.reset()
        smooth.stop()
    }
}
