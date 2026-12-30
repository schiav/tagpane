import Foundation

/// Delivers registry snapshots to the persistence hook in mutation order (F-RM4/D1). Snapshots carry a
/// version taken under the state lock. If a delivery is already running, the newest waiting snapshot is
/// parked and the running thread delivers it before returning, so an older snapshot is never written
/// after a newer one and the caller never blocks behind a slow write.
final class DeviceSnapshotDelivery: @unchecked Sendable {
    private let hook: @Sendable (DeviceRegistry) -> Void
    private let lock = NSLock()
    private var delivering = false
    private var delivered = 0
    private var waiting: (version: Int, registry: DeviceRegistry)?

    init(hook: @escaping @Sendable (DeviceRegistry) -> Void) { self.hook = hook }

    func deliver(version: Int, registry: DeviceRegistry) {
        lock.lock()
        if version <= delivered || (waiting.map { version <= $0.version } ?? false) { lock.unlock(); return }
        waiting = (version, registry)
        if delivering { lock.unlock(); return }
        delivering = true
        while let next = waiting {
            waiting = nil
            lock.unlock()
            hook(next.registry)
            lock.lock()
            delivered = max(delivered, next.version)
        }
        delivering = false
        lock.unlock()
    }
}
