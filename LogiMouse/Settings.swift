// Settings model, saved as JSON in UserDefaults (see SettingsStore).
// Plain Foundation, so the unit tests can build it on any platform.

import Foundation

#if canImport(CoreGraphics)
    import CoreGraphics
#else
    /// Just enough of CoreGraphics to build the settings model's tests where it doesn't exist
    struct CGEventFlags: OptionSet {
        let rawValue: UInt64
        static let maskShift = CGEventFlags(rawValue: 0x20000)
        static let maskControl = CGEventFlags(rawValue: 0x40000)
        static let maskAlternate = CGEventFlags(rawValue: 0x80000)
        static let maskCommand = CGEventFlags(rawValue: 0x100000)
    }
#endif

/// Every mouse control the app can remap.
enum Control: String, Codable, CaseIterable, Identifiable {
    case middle, back, forward
    case thumbLeft, thumbRight
    case gestureClick, gestureUp, gestureDown, gestureLeft, gestureRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .middle: return "Middle button (wheel click)"
        case .back: return "Back button"
        case .forward: return "Forward button"
        case .thumbLeft: return "Thumb wheel: scroll left"
        case .thumbRight: return "Thumb wheel: scroll right"
        case .gestureClick: return "Gesture button: click"
        case .gestureUp: return "Gesture button: hold + move up"
        case .gestureDown: return "Gesture button: hold + move down"
        case .gestureLeft: return "Gesture button: hold + move left"
        case .gestureRight: return "Gesture button: hold + move right"
        }
    }

    /// What "Default" does for this control
    var defaultDescription: String {
        switch self {
        case .middle: return "Default (middle click)"
        case .back: return "Default (mouse button 4)"
        case .forward: return "Default (mouse button 5)"
        case .thumbLeft, .thumbRight: return "Default (scroll horizontally)"
        default: return "Default (nothing)"
        }
    }

    /// Short form for "Same as All Apps (…)"
    var defaultShort: String {
        switch self {
        case .middle: return "Middle click"
        case .back: return "Mouse button 4"
        case .forward: return "Mouse button 5"
        case .thumbLeft, .thumbRight: return "Scroll horizontally"
        default: return "Nothing"
        }
    }

    var isGesture: Bool { rawValue.hasPrefix("gesture") }
    var isThumbWheel: Bool { self == .thumbLeft || self == .thumbRight }
}

enum ActionKind: String, Codable, CaseIterable, Identifiable {
    case systemDefault
    case none
    case back, forward
    case middleClick
    case missionControl, appExpose, showDesktop
    case spaceLeft, spaceRight
    case nextTab, previousTab
    case zoomIn, zoomOut
    case volumeUp, volumeDown, mute
    case playPause, nextTrack, previousTrack
    case brightnessUp, brightnessDown
    case shortcut

    var id: String { rawValue }

    var title: String {
        switch self {
        case .systemDefault: return "Default"
        case .none: return "Do nothing"
        case .back: return "Back (swipe)"
        case .forward: return "Forward (swipe)"
        case .middleClick: return "Middle click"
        case .missionControl: return "Mission Control"
        case .appExpose: return "App Exposé"
        case .showDesktop: return "Show Desktop"
        case .spaceLeft: return "Space left"
        case .spaceRight: return "Space right"
        case .nextTab: return "Next tab (⌃⇥)"
        case .previousTab: return "Previous tab (⌃⇧⇥)"
        case .zoomIn: return "Zoom in (⌘+)"
        case .zoomOut: return "Zoom out (⌘−)"
        case .volumeUp: return "Volume up"
        case .volumeDown: return "Volume down"
        case .mute: return "Mute"
        case .playPause: return "Play / Pause"
        case .nextTrack: return "Next track"
        case .previousTrack: return "Previous track"
        case .brightnessUp: return "Brightness up"
        case .brightnessDown: return "Brightness down"
        case .shortcut: return "Keyboard shortcut…"
        }
    }

    /// Menu grouping for the picker
    static let groups: [[ActionKind]] = [
        [.systemDefault, .none],
        [.back, .forward, .middleClick],
        [.missionControl, .appExpose, .showDesktop, .spaceLeft, .spaceRight],
        [.nextTab, .previousTab, .zoomIn, .zoomOut],
        [.volumeUp, .volumeDown, .mute, .playPause, .nextTrack, .previousTrack, .brightnessUp, .brightnessDown],
        [.shortcut],
    ]
}

struct KeyShortcut: Codable, Equatable {
    var keyCode: UInt16
    var modifiers: UInt64  // CGEventFlags raw value (device-independent bits only)
    var display: String  // e.g. "⌃⇧-"

    /// The only modifiers the shortcut recorder produces
    static let allowedModifiers = CGEventFlags([.maskCommand, .maskShift, .maskAlternate, .maskControl]).rawValue

    /// nil if the key code isn't a real virtual key code
    func validated() -> KeyShortcut? {
        guard keyCode <= 127 else { return nil }
        return KeyShortcut(
            keyCode: keyCode, modifiers: modifiers & Self.allowedModifiers,
            display: String(display.prefix(32)))
    }
}

struct ButtonAction: Codable, Equatable {
    var kind: ActionKind
    var shortcut: KeyShortcut? = nil

    static let systemDefault = ButtonAction(kind: .systemDefault)

    var title: String {
        if kind == .shortcut, let s = shortcut { return s.display }
        return kind.title
    }

    func validated() -> ButtonAction {
        // A shortcut that fails validation is kept as an unrecorded shortcut, which does nothing
        ButtonAction(kind: kind, shortcut: kind == .shortcut ? shortcut?.validated() : nil)
    }
}

struct AppProfile: Codable, Equatable, Identifiable {
    var bundleID: String
    var name: String
    /// Only the controls overridden for this app; the rest follow "All Apps"
    var actions: [String: ButtonAction] = [:]
    var id: String { bundleID }
}

struct PointerSettings: Codable, Equatable {
    var custom = false  // false = leave it to System Settings
    var speed = 1.0  // same scale as System Settings' Tracking speed
    var acceleration = true
    var linearSpeed = 1.0  // multiplier used when acceleration is off

    static let speedRange = 0.0...3.0
    static let linearSpeedRange = 0.25...4.0

    /// System Settings' own tracking speed (com.apple.mouse.scaling): -1 means acceleration is off.
    /// Anything that isn't a finite number gets the macOS default.
    static func systemScaling(_ value: Double?) -> Double {
        guard let value, value.isFinite else { return 0.6875 }
        return min(max(value, -1), 3)
    }
}

struct ScrollSettings: Codable, Equatable {
    var reverse = false  // reverse the main wheel (mouse only)
    var speed = 1.0  // multiplier
    var smooth = false
    var reverseThumbWheel = false
    var thumbWheelStep = 15.0  // thumb wheel travel (lines) per repeat, when the thumb wheel runs actions

    static let speedRange = 0.25...4.0
    static let thumbWheelStepRange = 5.0...40.0
}

struct Settings: Codable, Equatable {
    var actions: [String: ButtonAction] = [:]
    var apps: [AppProfile] = []
    var pointer = PointerSettings()
    var scroll = ScrollSettings()
    var swapButtons = false

    static var initial: Settings {
        var s = Settings()
        s.actions[Control.back.rawValue] = ButtonAction(kind: .back)
        s.actions[Control.forward.rawValue] = ButtonAction(kind: .forward)
        // Browsers understand mouse buttons 4/5 themselves
        for (id, name) in [
            ("com.google.Chrome", "Google Chrome"), ("org.mozilla.firefox", "Firefox"),
            ("com.microsoft.edgemac", "Microsoft Edge"), ("com.brave.Browser", "Brave Browser"),
            ("company.thebrowser.Browser", "Arc"),
        ] {
            s.apps.append(
                AppProfile(
                    bundleID: id, name: name,
                    actions: [
                        Control.back.rawValue: .systemDefault, Control.forward.rawValue: .systemDefault,
                    ]))
        }
        // Editors that don't navigate on swipes: their own back/forward shortcuts (⌃- / ⌃⇧-)
        let back = ButtonAction(
            kind: .shortcut,
            shortcut: KeyShortcut(keyCode: 27, modifiers: CGEventFlags.maskControl.rawValue, display: "⌃-"))
        let fwd = ButtonAction(
            kind: .shortcut,
            shortcut: KeyShortcut(
                keyCode: 27, modifiers: CGEventFlags([.maskControl, .maskShift]).rawValue, display: "⌃⇧-"))
        for (id, name) in [("com.microsoft.VSCode", "Visual Studio Code"), ("com.sublimetext.4", "Sublime Text")] {
            s.apps.append(
                AppProfile(
                    bundleID: id, name: name, actions: [Control.back.rawValue: back, Control.forward.rawValue: fwd]))
        }
        return s
    }

    /// The action for a control in an app, falling back to "All Apps"
    func action(for control: Control, app bundleID: String?) -> ButtonAction {
        if let bundleID, let profile = apps.first(where: { $0.bundleID == bundleID }),
            let a = profile.actions[control.rawValue]
        {
            return a
        }
        return actions[control.rawValue] ?? .systemDefault
    }

    /// True if any profile gives the gesture button something to do
    var usesGestureButton: Bool {
        let all = [actions] + apps.map(\.actions)
        return all.contains { dict in
            Control.allCases.filter(\.isGesture).contains {
                (dict[$0.rawValue]?.kind ?? .systemDefault) != .systemDefault
            }
        }
    }

    /// True if any profile gives a click of the gesture button something to do
    var usesGestureClick: Bool {
        ([actions] + apps.map(\.actions)).contains {
            ($0[Control.gestureClick.rawValue]?.kind ?? .systemDefault) != .systemDefault
        }
    }

    var usesGestureMovement: Bool {
        let all = [actions] + apps.map(\.actions)
        return all.contains { dict in
            [Control.gestureUp, .gestureDown, .gestureLeft, .gestureRight].contains {
                (dict[$0.rawValue]?.kind ?? .systemDefault) != .systemDefault
            }
        }
    }

    /// Any process running as the user can rewrite the stored settings (`defaults write`).
    /// Since this app acts on them with Accessibility permission, keep every value within
    /// what the Settings window can produce: numbers in their slider ranges (an infinite
    /// speed would crash the app), and shortcuts limited to real keys and ⌘⌥⌃⇧.
    func validated() -> Settings {
        func clamp(_ v: Double, _ r: ClosedRange<Double>, _ fallback: Double) -> Double {
            v.isFinite ? min(max(v, r.lowerBound), r.upperBound) : fallback
        }
        func clean(_ a: [String: ButtonAction]) -> [String: ButtonAction] {
            a.filter { Control(rawValue: $0.key) != nil }.mapValues { $0.validated() }
        }
        let d = Settings()
        var s = self
        s.actions = clean(actions)
        var seen = Set<String>()
        s.apps = apps.compactMap { app in
            guard !app.bundleID.isEmpty, seen.insert(app.bundleID).inserted else { return nil }
            var a = app
            a.name = String((app.name.isEmpty ? app.bundleID : app.name).prefix(100))
            a.actions = clean(app.actions)
            return a
        }
        s.pointer.speed = clamp(pointer.speed, PointerSettings.speedRange, d.pointer.speed)
        s.pointer.linearSpeed = clamp(pointer.linearSpeed, PointerSettings.linearSpeedRange, d.pointer.linearSpeed)
        s.scroll.speed = clamp(scroll.speed, ScrollSettings.speedRange, d.scroll.speed)
        s.scroll.thumbWheelStep = clamp(
            scroll.thumbWheelStep, ScrollSettings.thumbWheelStepRange, d.scroll.thumbWheelStep)
        return s
    }
}

// MARK: Decoding
// The synthesized Decodable fails on any missing key or unknown value, which would
// throw away all saved settings whenever a field is added or an action renamed. These
// decoders use the default for a missing or unreadable field, and drop only the entry
// that can't be read.

/// Decodes a value, or nil if it can't be read
private struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

private extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, default d: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? d
    }

    func lenientDictionary<T: Decodable>(_ key: Key) -> [String: T] {
        value(key, default: [String: Lenient<T>]()).compactMapValues(\.value)
    }

    func lenientArray<T: Decodable>(_ key: Key) -> [T] {
        value(key, default: [Lenient<T>]()).compactMap(\.value)
    }
}

extension Settings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        actions = c.lenientDictionary(.actions)
        apps = c.lenientArray(.apps)
        pointer = c.value(.pointer, default: d.pointer)
        scroll = c.value(.scroll, default: d.scroll)
        swapButtons = c.value(.swapButtons, default: d.swapButtons)
    }
}

extension AppProfile {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try c.decode(String.self, forKey: .bundleID)  // required: an entry without one is dropped
        name = c.value(.name, default: bundleID)
        actions = c.lenientDictionary(.actions)
    }
}

extension ButtonAction {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(ActionKind.self, forKey: .kind)  // required: an unknown action is dropped
        shortcut = c.value(.shortcut, default: nil)
    }
}

extension PointerSettings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PointerSettings()
        custom = c.value(.custom, default: d.custom)
        speed = c.value(.speed, default: d.speed)
        acceleration = c.value(.acceleration, default: d.acceleration)
        linearSpeed = c.value(.linearSpeed, default: d.linearSpeed)
    }
}

extension ScrollSettings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ScrollSettings()
        reverse = c.value(.reverse, default: d.reverse)
        speed = c.value(.speed, default: d.speed)
        smooth = c.value(.smooth, default: d.smooth)
        reverseThumbWheel = c.value(.reverseThumbWheel, default: d.reverseThumbWheel)
        thumbWheelStep = c.value(.thumbWheelStep, default: d.thumbWheelStep)
    }
}
