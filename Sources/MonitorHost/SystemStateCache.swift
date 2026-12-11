/// Seam over the two system lookups that are costly to repeat: the login-item status (`SMAppService`) and the
/// Screen Recording permission (`CGPreflightScreenCaptureAccess`, a TCC query).
public protocol SystemStateGateway {
    func loginState() -> LoginItemState
    func screenPermission() -> ScreenPermission
}

/// Caches the system state and re-reads it only when told to (`invalidate()`), never on a timer.
///
/// Callers invalidate at launch (the cache starts empty), when the menu opens, when Preferences opens or gains
/// focus, and after a user action that can change the state. The UI refresh that runs on every host tick calls
/// `snapshot()` and gets the cached value: zero queries between invalidations.
public final class SystemStateCache {
    public struct Snapshot: Equatable, Sendable {
        public let login: LoginItemState
        public let permission: ScreenPermission
    }

    private let gateway: SystemStateGateway
    private var cached: Snapshot?

    public init(gateway: SystemStateGateway) { self.gateway = gateway }

    /// Marks the cached value stale; the next `snapshot()` queries the system once.
    public func invalidate() { cached = nil }

    public func snapshot() -> Snapshot {
        if let cached { return cached }
        let fresh = Snapshot(login: gateway.loginState(), permission: gateway.screenPermission())
        cached = fresh
        return fresh
    }
}
