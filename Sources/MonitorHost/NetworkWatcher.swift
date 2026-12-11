import Foundation
import Network

/// Source of "the network path changed" signals; `NWPathMonitor` in production, a double in tests.
public protocol NetworkPathSource: Sendable {
    /// Calls `handler` for every path update (including the first). Replaces any previous handler.
    func start(_ handler: @escaping @Sendable () -> Void)
    func cancel()
}

public final class SystemPathSource: NetworkPathSource, @unchecked Sendable {
    // @unchecked Sendable: `monitor` is only touched by start/cancel, called from the main actor.
    private var monitor: NWPathMonitor?
    private let queue = DispatchQueue(label: "com.schiav.tagpane.network-path", qos: .utility)

    public init() {}

    public func start(_ handler: @escaping @Sendable () -> Void) {
        monitor?.cancel()
        let m = NWPathMonitor()
        m.pathUpdateHandler = { _ in handler() }
        m.start(queue: queue)
        monitor = m
    }

    public func cancel() { monitor?.cancel(); monitor = nil }
}

/// Plan §3.5: watches the network path and tells the `HostController` to re-pick the LAN address. The
/// address choice itself lives in `InterfacePicker`/`LANDiscovery`; the rebind logic in `HostController`.
/// Bursts of path updates are coalesced by `debounce`.
@MainActor
public final class NetworkWatcher {
    private let source: any NetworkPathSource
    private let debounce: Duration
    private let onChange: @MainActor () async -> Void
    private var pending: Task<Void, Never>?
    private var stopped = false

    public init(
        source: any NetworkPathSource = SystemPathSource(), debounce: Duration = .milliseconds(750),
        onChange: @escaping @MainActor () async -> Void
    ) {
        self.source = source
        self.debounce = debounce
        self.onChange = onChange
    }

    public func start() {
        stopped = false
        source.start { [weak self] in Task { @MainActor in self?.pathUpdated() } }
    }

    public func stop() {
        stopped = true
        source.cancel()
        pending?.cancel()
        pending = nil
    }

    private func pathUpdated() {
        guard !stopped else { return }
        pending?.cancel()
        let wait = debounce
        pending = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self else { return }
            await self.onChange()
        }
    }
}
