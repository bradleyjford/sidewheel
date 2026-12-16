// Secure Event Input: while an app has it on (Terminal with Secure Keyboard Entry
// while it's in front, a password field, the lock screen), macOS blocks the gesture
// button over Bluetooth. The menu bar icon shows when it's on, and the Settings window
// lists the apps that have had it on recently.

import Cocoa

@MainActor
final class SecureInputMonitor: ObservableObject {
    static let shared = SecureInputMonitor()

    struct Holder: Equatable {
        let name: String
        let bundleID: String?
    }

    struct Entry: Identifiable {
        let holder: Holder
        let icon: NSImage?
        var lastSeen: Date
        var id: String { holder.bundleID ?? holder.name }
    }

    /// The app with Secure Event Input on now, if any
    @Published private(set) var current: Holder?
    /// Apps seen with it on since LogiMouse started, most recent first
    @Published private(set) var recent: [Entry] = []
    private static let maxRecent = 10
    /// macOS doesn't announce changes, so they're checked for when the frontmost app
    /// changes (when Terminal and the like turn it on and off) and every few seconds
    /// otherwise (password fields within an app)
    private static let interval: TimeInterval = 5
    private var timer: Timer?
    private var paused = false
    /// The process last seen with it on, and what it resolved to
    private var lastPID: pid_t = 0
    private var lastHolder: (holder: Holder, icon: NSImage?)?
    /// Called when `current` changes (SwiftUI views observe the published properties)
    var onChange: (() -> Void)?

    func start() {
        guard timer == nil else { return }
        let ws = NSWorkspace.shared.notificationCenter
        // An app turns it on as it becomes active, so look a moment later
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) {
            [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                self?.check()
            }
        }
        // Not while the screen is asleep or locked, when the lock screen holds it
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setPaused(true) }
            }
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setPaused(false) }
            }
        }
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setPaused(true) }
        }
        dnc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setPaused(false) }
        }
        startTimer()
        check()
    }

    private func startTimer() {
        // On the main run loop in common modes, so it also runs while a menu or popover
        // is tracking. The tolerance lets macOS run it together with other work.
        let t = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func setPaused(_ p: Bool) {
        guard p != paused else { return }
        paused = p
        if p {
            timer?.invalidate()
            timer = nil
        } else {
            startTimer()
            check()
        }
    }

    /// Forgets every app except the one with it on now
    func clearRecent() {
        recent.removeAll { $0.holder != current }
    }

    private func check() {
        guard !paused else { return }
        let now = holder()
        if let now {
            recent.removeAll { $0.holder == now.holder }
            recent.insert(Entry(holder: now.holder, icon: now.icon, lastSeen: Date()), at: 0)
            if recent.count > Self.maxRecent { recent.removeLast() }
        }
        if now?.holder != current {
            current = now?.holder
            onChange?()
        }
    }

    /// The process with Secure Event Input on. The key is undocumented: it's what
    /// `ioreg -l -w 0 -d 1 | grep kCGSSessionSecureInputPID` shows. Its name and icon
    /// are only looked up when it's a different process from last time.
    private func holder() -> (holder: Holder, icon: NSImage?)? {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
            let n = session["kCGSSessionSecureInputPID"] as? Int, n > 0
        else { return nil }
        let pid = pid_t(n)
        if pid == lastPID, let lastHolder { return lastHolder }
        let app = NSRunningApplication(processIdentifier: pid)
        let name = app?.localizedName ?? Self.processName(pid) ?? "Process \(pid)"
        let resolved = (Holder(name: name, bundleID: app?.bundleIdentifier), app?.icon)
        lastPID = pid
        lastHolder = resolved
        return resolved
    }

    private static func processName(_ pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }
}

extension SecureInputMonitor.Entry {
    /// When it last had secure input on: "Now", the time of day, or the date and time
    /// if it wasn't today
    func lastSeenText(current: SecureInputMonitor.Holder?) -> String {
        if holder == current { return "Now" }
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = Calendar.current.isDateInToday(lastSeen) ? .none : .short
        return f.string(from: lastSeen)
    }
}

/// An SF Symbol with a small lock in its lower right corner, cut out from the symbol
/// so it stays legible. A template image, like the plain menu bar icons.
func lockBadged(_ symbol: String, accessibilityDescription: String) -> NSImage? {
    guard let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil),
        let lock = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .bold))
    else { return nil }
    let size = base.size
    let img = NSImage(size: size, flipped: false) { rect in
        base.draw(in: rect)
        let l = NSRect(x: rect.maxX - lock.size.width, y: rect.minY, width: lock.size.width, height: lock.size.height)
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        NSBezierPath(roundedRect: l.insetBy(dx: -1.5, dy: -1.5), xRadius: 2, yRadius: 2).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        lock.draw(in: l)
        return true
    }
    img.isTemplate = true
    img.accessibilityDescription = accessibilityDescription
    return img
}
