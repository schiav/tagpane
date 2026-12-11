import Foundation

/// Decides when to offer "Trazer janelas" after the iPad drops. Pure: the caller supplies a MONOTONIC clock (`now`, seconds that do not
/// count Mac sleep, e.g. `ProcessInfo.systemUptime`); a wall clock would count a night of sleep as a drop.
///
/// Rule: a session that was streaming and then ends without the user asking for it raises ONE notice once the
/// drop has lasted `threshold` seconds without a new streaming session. A user stop never notices. When the
/// windows probe says nothing is on the iPad display, the drop is dropped silently (one decision per drop).
public struct DisconnectNotice: Sendable {
    /// Continuous time without streaming before the notice (decided with the user, P53b).
    public static let threshold: TimeInterval = 30

    private enum State: Sendable {
        case idle
        case streaming
        case down(since: TimeInterval)
    }
    private var state: State = .idle

    public init() {}

    /// Feed with every session update. Reaching streaming cancels a pending drop.
    public mutating func observe(streaming: Bool, now: TimeInterval) {
        if streaming {
            state = .streaming
        } else if case .streaming = state {
            state = .down(since: now)
        }
    }

    /// The user ended the session (Parar, replace, forget): call BEFORE the phase leaves streaming.
    public mutating func voluntaryStop() { state = .idle }

    /// True exactly once per drop, when `threshold` has elapsed. The caller then decides (off the main thread, see
    /// `HostController.tick`) whether there is anything to bring back; the drop is consumed either way.
    public mutating func due(now: TimeInterval) -> Bool {
        guard case .down(let since) = state, now - since >= Self.threshold else { return false }
        state = .idle
        return true
    }
}
