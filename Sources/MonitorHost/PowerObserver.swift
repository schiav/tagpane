import AppKit
import Foundation

/// Source of Mac sleep/wake signals; `NSWorkspace` in production, a double in tests.
public protocol PowerEventSource: Sendable {
    /// Replaces any previous handlers. Handlers are called on the main thread.
    func start(onSleep: @escaping @Sendable () -> Void, onWake: @escaping @Sendable () -> Void)
    func cancel()
}

public final class SystemPowerSource: PowerEventSource, @unchecked Sendable {
    // @unchecked Sendable: tokens are only touched by start/cancel, called from the main actor.
    private var tokens: [any NSObjectProtocol] = []

    public init() {}

    public func start(onSleep: @escaping @Sendable () -> Void, onWake: @escaping @Sendable () -> Void) {
        cancel()
        let center = NSWorkspace.shared.notificationCenter
        tokens = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in onSleep() },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in onWake() },
        ]
    }

    public func cancel() {
        let center = NSWorkspace.shared.notificationCenter
        for t in tokens { center.removeObserver(t) }
        tokens = []
    }
}

/// Plan §3.7: forwards sleep/wake to the host.
@MainActor
public final class PowerObserver {
    private let source: any PowerEventSource
    private let onSleep: @MainActor () -> Void
    private let onWake: @MainActor () async -> Void

    public init(
        source: any PowerEventSource = SystemPowerSource(),
        onSleep: @escaping @MainActor () -> Void, onWake: @escaping @MainActor () async -> Void
    ) {
        self.source = source
        self.onSleep = onSleep
        self.onWake = onWake
    }

    public func start() {
        source.start(
            onSleep: { [weak self] in Task { @MainActor in self?.onSleep() } },
            onWake: { [weak self] in Task { @MainActor in await self?.onWake() } })
    }

    public func stop() { source.cancel() }
}

/// Keeps the display awake while the iPad is receiving. `begin`/`end` are idempotent.
@MainActor
public protocol DisplayActivity: AnyObject {
    func begin()
    func end()
}

public final class NoDisplayActivity: DisplayActivity {
    public nonisolated init() {}
    public func begin() {}
    public func end() {}
}

/// `ProcessInfo.beginActivity(.idleDisplaySleepDisabled)`: "a flag to require the screen to stay powered on".
public final class SystemDisplayActivity: DisplayActivity {
    private var token: (any NSObjectProtocol)?

    public nonisolated init() {}

    public func begin() {
        guard token == nil else { return }
        token = ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Tagpane is streaming to an iPad")
    }

    public func end() {
        guard let t = token else { return }
        ProcessInfo.processInfo.endActivity(t)
        token = nil
    }
}
