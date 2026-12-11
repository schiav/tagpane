import Foundation

/// R-M5 I3: when to re-read the monitor state. The menu bar icon must follow the HDMI being plugged or
/// unplugged without the menu being opened, and a fix to 1024 × 768 settles a moment after the CG call.
@MainActor
public final class MonitorRefreshCoordinator {
    /// Wait before the second `refresh()` that follows a resolution fix.
    public static let settleDelay: TimeInterval = 1.0

    private let invalidate: () -> Void
    private let refresh: () -> Void
    private let schedule: (TimeInterval, @escaping @MainActor () -> Void) -> Void

    public init(
        invalidate: @escaping () -> Void,
        refresh: @escaping () -> Void,
        schedule: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> Void
    ) {
        self.invalidate = invalidate
        self.refresh = refresh
        self.schedule = schedule
    }

    /// `NSApplication.didChangeScreenParametersNotification`.
    public func screenParametersDidChange() { reread() }

    /// After "Corrigir para 1024 × 768": now, and again once the display has settled.
    public func monitorFixApplied() {
        reread()
        schedule(Self.settleDelay) { [weak self] in self?.reread() }
    }

    private func reread() {
        invalidate()
        refresh()
    }
}
