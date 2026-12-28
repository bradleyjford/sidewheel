// The Settings window.

import Carbon.HIToolbox
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// MARK: Sidebar

struct SettingsSidebar: View {
    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var navigation: SettingsNavigation
    @ObservedObject private var status = SetupStatus.shared

    var body: some View {
        List(selection: $navigation.page) {
            HStack {
                Label("General", systemImage: "gearshape")
                if status.control != .allowed {
                    Spacer()
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .accessibilityLabel("Needs your permission")
                }
            }
            .tag(SettingsPage.general)
            Label("Buttons", systemImage: "computermouse").tag(SettingsPage.buttons)
            Label("Pointer & Scrolling", systemImage: "cursorarrow.motionlines").tag(SettingsPage.pointer)
            Section {
                ForEach(store.settings.apps) { app in
                    Label {
                        Text(app.name)
                    } icon: {
                        Image(nsImage: appIcon(for: app.bundleID)).resizable().frame(width: 18, height: 18)
                    }
                    .tag(SettingsPage.app(app.bundleID))
                    .contextMenu {
                        Button("Remove") { navigation.removeApp(app.bundleID, from: store) }
                    }
                }
            } header: {
                HStack {
                    Text("App Overrides")
                    Spacer()
                    Button {
                        addApp()
                    } label: {
                        Label("Add App…", systemImage: "plus").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .help("Give an app its own actions")
                }
            }
            Section {
                Label("About", systemImage: "info.circle").tag(SettingsPage.about)
            }
        }
        .listStyle(.sidebar)
        .onDeleteCommand {
            if case .app(let bundleID) = navigation.page { navigation.removeApp(bundleID, from: store) }
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let id = Bundle(url: url)?.bundleIdentifier else { continue }
            if !store.settings.apps.contains(where: { $0.bundleID == id }) {
                let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
                store.settings.apps.append(AppProfile(bundleID: id, name: name))
            }
            navigation.page = .app(id)
        }
    }
}

@MainActor
private func appIcon(for bundleID: String) -> NSImage {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
        return NSWorkspace.shared.icon(forFile: url.path)
    }
    return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
}

// MARK: Pages

struct SettingsDetail: View {
    @EnvironmentObject var navigation: SettingsNavigation

    var body: some View {
        Group {
            switch navigation.page {
            case .general: GeneralPage()
            case .buttons: ProfileEditor(bundleID: nil)
            case .pointer: PointerPage()
            case .app(let bundleID): ProfileEditor(bundleID: bundleID)
            case .about: AboutPage()
            }
        }
        // Each page starts at its top, and leaving one stops its shortcut recorder
        .id(navigation.page)
    }
}

struct GeneralPage: View {
    @EnvironmentObject var store: SettingsStore
    @ObservedObject private var loginItem = LoginItem.shared
    @ObservedObject private var status = SetupStatus.shared

    var body: some View {
        Form {
            Section {
                Toggle(
                    "Launch at login",
                    isOn: Binding(get: { loginItem.status == .enabled }, set: { loginItem.set($0) }))
            } footer: {
                if loginItem.status == .requiresApproval {
                    Text("To finish turning this on, allow Sidewheel in System Settings → General → Login Items.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Permissions") {
                LabeledContent(ControlPermission.current.name) {
                    if status.control == .allowed {
                        allowed
                    } else {
                        needed("Needed for Sidewheel to work")
                        Button("Set Up…") {
                            NSApp.sendAction(#selector(AppDelegate.showSetup), to: nil, from: nil)
                        }
                    }
                }
                LabeledContent("Input Monitoring") {
                    if status.inputMonitoring {
                        allowed
                    } else if store.settings.usesGestureButton {
                        needed("Needed for the gesture button")
                        Button("Open Settings…") { status.openInputMonitoringSettings() }
                    } else {
                        Text("Only needed for the gesture button")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { refresh() }
        // Back from System Settings, for example
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func refresh() {
        loginItem.refresh()
        status.refresh()
    }

    private var allowed: some View {
        Label {
            Text("Allowed")
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
    }

    private func needed(_ why: String) -> some View {
        Label {
            Text(why)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

struct AboutPage: View {
    private func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
                        .accessibilityHidden(true)
                    Text("Sidewheel").font(.title.bold())
                    Text(info("NSHumanReadableCopyright")).font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section {
                LabeledContent("Version") {
                    Text(info("CFBundleShortVersionString")).textSelection(.enabled)
                    Button("Check for Updates…") { NSWorkspace.shared.open(Links.latestRelease) }
                }
            } footer: {
                Text("Opens the latest release on GitHub in your browser.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Source code") { Link("Sidewheel on GitHub", destination: Links.repository) }
                LabeledContent("Privacy and security") {
                    Link("What Sidewheel can access", destination: Links.security)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct ProfileEditor: View {
    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var navigation: SettingsNavigation
    let bundleID: String?

    private var app: AppProfile? {
        store.settings.apps.first { $0.bundleID == bundleID }
    }

    var body: some View {
        Form {
            if let app {
                Section {
                    HStack(spacing: 12) {
                        Image(nsImage: appIcon(for: app.bundleID)).resizable().frame(width: 40, height: 40)
                            .accessibilityHidden(true)
                        Text("These actions apply while \(app.name) is in front. “Same as All Apps” follows Buttons.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section("Buttons") {
                ForEach([Control.middle, .back, .forward]) { ActionRow(control: $0, bundleID: bundleID) }
            }
            Section {
                ForEach([Control.thumbLeft, .thumbRight]) { ActionRow(control: $0, bundleID: bundleID) }
            } header: {
                Text("Thumb wheel")
            } footer: {
                Text(
                    "Choose an action to replace horizontal scrolling in that direction. Sensitivity is under Pointer & Scrolling."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach([Control.gestureClick, .gestureUp, .gestureDown, .gestureLeft, .gestureRight]) {
                    ActionRow(control: $0, bundleID: bundleID)
                }
            } header: {
                HStack(spacing: 4) {
                    Text("Gesture button")
                    SecureInputInfoButton()
                }
            } footer: {
                Text(
                    "Needs Input Monitoring permission. If macOS won't let Sidewheel take the button over Bluetooth, only the click can be changed (on its own, it switches apps); hold + move then needs the Logitech USB receiver. Status: \(store.gestureButtonStatus)"
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            if let app {
                Section {
                    Button("Remove \(app.name)", role: .destructive) {
                        navigation.removeApp(app.bundleID, from: store)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct ActionRow: View {
    @EnvironmentObject var store: SettingsStore
    let control: Control
    let bundleID: String?

    private static let inheritTag = "inherit"

    private var current: ButtonAction? {
        if let bundleID {
            return store.settings.apps.first(where: { $0.bundleID == bundleID })?.actions[control.rawValue]
        }
        return store.settings.actions[control.rawValue] ?? .systemDefault
    }

    private func set(_ a: ButtonAction?) {
        if let bundleID, let i = store.settings.apps.firstIndex(where: { $0.bundleID == bundleID }) {
            store.settings.apps[i].actions[control.rawValue] = a
        } else if bundleID == nil {
            store.settings.actions[control.rawValue] = a
        }
    }

    private var tagBinding: Binding<String> {
        Binding(
            get: { current?.kind.rawValue ?? Self.inheritTag },
            set: { tag in
                if tag == Self.inheritTag { set(nil); return }
                guard let kind = ActionKind(rawValue: tag) else { return }
                set(ButtonAction(kind: kind, shortcut: kind == .shortcut ? current?.shortcut : nil))
            })
    }

    private func label(_ kind: ActionKind) -> String {
        kind == .systemDefault ? control.defaultDescription : kind.title
    }

    // The menu stays at the trailing edge, where the other rows have theirs, and the
    // shortcut recorder goes before it
    var body: some View {
        LabeledContent(control.title) {
            HStack {
                if current?.kind == .shortcut {
                    ShortcutRecorder(
                        shortcut: Binding(
                            get: { current?.shortcut },
                            set: { set(ButtonAction(kind: .shortcut, shortcut: $0)) }))
                }
                picker
            }
        }
    }

    private var picker: some View {
        Picker(control.title, selection: tagBinding) {
            if bundleID != nil {
                let inherited = store.settings.actions[control.rawValue] ?? .systemDefault
                Text("Same as All Apps (\(inherited.kind == .systemDefault ? control.defaultShort : inherited.title))")
                    .tag(Self.inheritTag)
                Divider()
            }
            ForEach(Array(ActionKind.groups.enumerated()), id: \.offset) { i, group in
                if i > 0 { Divider() }
                ForEach(group) { Text(label($0)).tag($0.rawValue) }
            }
        }
        .labelsHidden()
        .fixedSize()
    }
}

struct ShortcutRecorder: View {
    @Binding var shortcut: KeyShortcut?
    @State private var recording = false
    @State private var monitor: Any?
    /// Held while recording: macOS's own shortcuts are off
    @State private var hotKeyMode: UnsafeMutableRawPointer?

    var body: some View {
        // Clicking again while recording keeps recording: Esc cancels
        Button(recording ? "Type shortcut…" : (shortcut?.display ?? "Record")) {
            if !recording { start() }
        }
        .frame(minWidth: 110)
        .onDisappear { stop() }
        // Never leave the system's shortcuts off while the user is elsewhere
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func start() {
        recording = true
        // Turns off system-wide shortcuts (⌘⇥, ⌘Space, Mission Control…) until stop(), so
        // they arrive here as ordinary key presses and can be recorded. Needs the
        // Accessibility permission the app already has; macOS ends the mode if the app quits.
        if hotKeyMode == nil { hotKeyMode = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabled)) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 && e.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {  // Esc cancels
                stop(); return nil
            }
            shortcut = KeyShortcut(
                keyCode: e.keyCode, modifiers: cgFlags(e.modifierFlags).rawValue,
                display: modifierSymbols(e.modifierFlags) + keyName(e))
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let mode = hotKeyMode {
            PopSymbolicHotKeyMode(mode)
            hotKeyMode = nil
        }
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
    }
}

private func cgFlags(_ f: NSEvent.ModifierFlags) -> CGEventFlags {
    var r: CGEventFlags = []
    if f.contains(.command) { r.insert(.maskCommand) }
    if f.contains(.shift) { r.insert(.maskShift) }
    if f.contains(.option) { r.insert(.maskAlternate) }
    if f.contains(.control) { r.insert(.maskControl) }
    return r
}

private func modifierSymbols(_ f: NSEvent.ModifierFlags) -> String {
    (f.contains(.control) ? "⌃" : "") + (f.contains(.option) ? "⌥" : "") + (f.contains(.shift) ? "⇧" : "")
        + (f.contains(.command) ? "⌘" : "")
}

private func keyName(_ e: NSEvent) -> String {
    let special: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "PgUp", 121: "PgDn",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
    if let s = special[e.keyCode] { return s }
    return (e.charactersIgnoringModifiers ?? "?").uppercased()
}

// MARK: Pointer & Scrolling

struct PointerPage: View {
    @EnvironmentObject var store: SettingsStore

    var body: some View {
        Form {
            Section {
                Toggle("Use custom pointer settings for this mouse", isOn: $store.settings.pointer.custom)
                if store.settings.pointer.custom {
                    Toggle("Pointer acceleration", isOn: $store.settings.pointer.acceleration)
                    if store.settings.pointer.acceleration {
                        LabeledSlider(
                            title: "Tracking speed", value: $store.settings.pointer.speed,
                            range: PointerSettings.speedRange,
                            format: { String(format: "%.2f", $0) })
                    } else {
                        LabeledSlider(
                            title: "Speed", value: $store.settings.pointer.linearSpeed,
                            range: PointerSettings.linearSpeedRange,
                            format: { String(format: "%.2f×", $0) })
                    }
                }
            } header: {
                Text("Pointer")
            } footer: {
                Text("Only affects the Logitech mouse. Your trackpad and other mice keep their System Settings.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Scroll wheel") {
                Toggle("Reverse scroll direction", isOn: $store.settings.scroll.reverse)
                LabeledSlider(
                    title: "Scroll speed", value: $store.settings.scroll.speed, range: ScrollSettings.speedRange,
                    format: { String(format: "%.2f×", $0) })
                Toggle("Smooth scrolling", isOn: $store.settings.scroll.smooth)
            }

            Section("Thumb wheel") {
                Toggle("Reverse thumb wheel direction", isOn: $store.settings.scroll.reverseThumbWheel)
                LabeledSlider(
                    title: "Travel per repeated action", value: $store.settings.scroll.thumbWheelStep,
                    range: ScrollSettings.thumbWheelStepRange, format: { "\(Int($0))" })
            }

            Section("Buttons") {
                Toggle("Swap left and right buttons", isOn: $store.settings.swapButtons)
            }
        }
        .formStyle(.grouped)
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String

    var body: some View {
        HStack {
            Slider(value: $value, in: range) { Text(title) }
            Text(format(value)).monospacedDigit().frame(width: 50, alignment: .trailing)
        }
    }
}

/// An info button that explains secure keyboard entry and lists the apps that recently
/// had it on. Shows a lock instead while one has it on now.
struct SecureInputInfoButton: View {
    @ObservedObject private var monitor = SecureInputMonitor.shared
    @State private var showing = false

    var body: some View {
        Button {
            showing.toggle()
        } label: {
            Image(systemName: monitor.current == nil ? "info.circle" : "lock.fill")
        }
        .buttonStyle(.borderless)
        .help(monitor.current.map { "\($0.name) has secure keyboard entry on" } ?? "Secure keyboard entry")
        .popover(isPresented: $showing, arrowEdge: .bottom) { SecureInputInfo(monitor: monitor) }
    }
}

struct SecureInputInfo: View {
    @ObservedObject var monitor: SecureInputMonitor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Secure keyboard entry").font(.headline)
            Text(
                "While an app has secure keyboard entry on, macOS blocks the gesture button over Bluetooth: Sidewheel can't take the button over, and its presses don't arrive. Apps turn it on while you type in a password field. Terminal and iTerm2 keep it on while they're in front if Secure Keyboard Entry is checked in their app menu. The Logitech USB receiver isn't affected."
            )
            .fixedSize(horizontal: false, vertical: true)
            Text("The menu bar icon shows a lock while an app has it on.")
                .foregroundStyle(.secondary)
            Divider()
            Text("Recent apps").font(.subheadline.bold())
            if monitor.recent.isEmpty {
                Text("None since Sidewheel started.").foregroundStyle(.secondary)
            } else {
                ForEach(monitor.recent) { entry in
                    HStack {
                        if let icon = entry.icon {
                            Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                        }
                        Text(entry.holder.name)
                        Spacer()
                        Text(entry.lastSeenText(current: monitor.current))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Button("Clear List") { monitor.clearRecent() }
            }
        }
        .padding()
        .frame(width: 360)
    }
}
