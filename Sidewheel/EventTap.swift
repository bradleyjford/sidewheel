// The CGEvent tap, run on a thread of its own.
//
// A tap that can change events holds up every mouse event in the session until it
// answers, and macOS switches it off if it answers too slowly. On the main thread it
// would wait behind window layout, alerts and everything else the app does, so it
// gets a thread that does nothing but handle events.

import Cocoa

/// @unchecked Sendable: the tap and its state are protected by `lock`; `runLoop` is
/// only used through CFRunLoop calls, which are thread-safe.
final class EventTap: @unchecked Sendable {
    typealias Handler = @Sendable (CGEventType, CGEvent) -> Unmanaged<CGEvent>?

    private let handler: Handler
    private let runLoop: CFRunLoop
    private let lock = NSLock()
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var wantEnabled = false

    init(handler: @escaping Handler) {
        self.handler = handler
        let thread = RunLoopThread()
        thread.name = "Sidewheel event tap"
        thread.qualityOfService = .userInteractive
        runLoop = thread.startAndWait()
    }

    var isInstalled: Bool {
        lock.lock(); defer { lock.unlock() }
        return port != nil
    }

    /// Creates (or re-creates) the tap for these event types. False if macOS refuses,
    /// which means Sidewheel doesn't have permission (see ControlPermission).
    func install(_ types: [CGEventType]) -> Bool {
        uninstall()
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap,
                options: .defaultTap, eventsOfInterest: mask,
                callback: eventTapCallback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        else { return false }
        lock.lock()
        self.port = port
        self.source = source
        let enable = wantEnabled
        lock.unlock()
        CGEvent.tapEnable(tap: port, enable: enable)
        CFRunLoopAddSource(runLoop, source, .commonModes)
        CFRunLoopWakeUp(runLoop)
        return true
    }

    func uninstall() {
        lock.lock()
        let port = self.port, source = self.source
        self.port = nil
        self.source = nil
        lock.unlock()
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source { CFRunLoopRemoveSource(runLoop, source, .commonModes) }
    }

    /// While disabled, the tap doesn't see any events
    func setEnabled(_ on: Bool) {
        lock.lock()
        wantEnabled = on
        let port = self.port
        lock.unlock()
        if let port { CGEvent.tapEnable(tap: port, enable: on) }
    }

    /// Runs a block on the tap's thread, between events
    func perform(_ block: @escaping @Sendable () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue, block)
        CFRunLoopWakeUp(runLoop)
    }

    /// Like perform, but waits (briefly) for the block to finish. For quitting.
    func performAndWait(_ block: @escaping @Sendable () -> Void) {
        let done = DispatchSemaphore(value: 0)
        perform {
            block(); done.signal()
        }
        _ = done.wait(timeout: .now() + 0.5)
    }

    fileprivate func received(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let port = self.port, on = wantEnabled
            lock.unlock()
            if on, let port { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        return handler(type, event)
    }
}

/// A thread that runs its run loop forever.
/// @unchecked Sendable: `runLoop` is written on the new thread before `started` is
/// signalled, and only read after waiting for it.
private final class RunLoopThread: Thread, @unchecked Sendable {
    private let started = DispatchSemaphore(value: 0)
    private var runLoop: CFRunLoop?

    /// Starts the thread and returns its run loop once it's running
    func startAndWait() -> CFRunLoop {
        start()
        started.wait()
        return runLoop!
    }

    override func main() {
        runLoop = CFRunLoopGetCurrent()
        // A run loop with nothing to watch returns at once; this timer keeps it running
        let keepAlive = Timer(fire: .distantFuture, interval: 0, repeats: false) { _ in }
        RunLoop.current.add(keepAlive, forMode: .default)
        started.signal()
        while true { CFRunLoopRun() }
    }
}

private func eventTapCallback(
    _ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent,
    _ info: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let info else { return Unmanaged.passUnretained(event) }
    return Unmanaged<EventTap>.fromOpaque(info).takeUnretainedValue().received(type, event)
}
