import Foundation

/// ICE connection state reduced to what the watchdog cares about (no WebRTC types in MonitorCore).
public enum IceLinkState: Sendable, Equatable {
    /// new / checking / connected / completed.
    case healthy
    case disconnected
    case failed
    case closed
}

/// Why the watchdog ended the media session; the raw value is the media-log event name.
public enum WatchdogReason: String, Sendable, Equatable {
    case iceFailed = "ice-failed"
    case iceTimeout = "ice-timeout"
    case statsTimeout = "stats-timeout"
}

public enum WatchdogVerdict: Sendable, Equatable {
    case ok
    case terminate(WatchdogReason)
}

/// Pure decision machine for a media session (P51). Time is injected (monotonic seconds), so nothing here
/// sleeps. Rules:
/// - ICE `disconnected` for MORE than `disconnectedLimit` (10 s) → `iceTimeout`; `failed` → `iceFailed` at once.
/// - No send PROGRESS (bytesSent or framesSent grew) for MORE than `statsLimit` (20 s), counted from the session
///   start. A report timestamp is NOT progress: it is the instant of `getStats`, which keeps changing on a
///   stalled sender. → `statsTimeout`.
/// - A verdict other than `.ok` is returned once; after that, or after `stop()`, everything returns `.ok`.
public struct SessionWatchdog: Sendable {
    public static let defaultDisconnectedLimit = 10.0
    public static let defaultStatsLimit = 20.0

    private let disconnectedLimit: Double
    private let statsLimit: Double
    private var disconnectedSince: Double?
    private var lastStatsAt: Double
    private var lastBytes = 0.0
    private var lastFrames = 0.0
    private var finished = false

    public init(
        startedAt: Double, disconnectedLimit: Double = defaultDisconnectedLimit,
        statsLimit: Double = defaultStatsLimit
    ) {
        self.lastStatsAt = startedAt
        self.disconnectedLimit = disconnectedLimit
        self.statsLimit = statsLimit
    }

    public mutating func iceStateChanged(_ state: IceLinkState, at now: Double) -> WatchdogVerdict {
        guard !finished else { return .ok }
        switch state {
        case .healthy: disconnectedSince = nil
        case .disconnected: if disconnectedSince == nil { disconnectedSince = now }
        case .failed: return finish(.iceFailed)
        case .closed: break
        }
        return .ok
    }

    /// Feed every outbound-rtp report. Only growth of the counters refreshes the deadline; a counter that goes
    /// backwards (encoder restart) just becomes the new baseline.
    public mutating func statsReceived(bytesSent: Double, framesSent: Double, at now: Double) {
        guard !finished else { return }
        if bytesSent > lastBytes || framesSent > lastFrames { lastStatsAt = now }
        lastBytes = bytesSent
        lastFrames = framesSent
    }

    public mutating func check(at now: Double) -> WatchdogVerdict {
        guard !finished else { return .ok }
        if let since = disconnectedSince, now - since > disconnectedLimit { return finish(.iceTimeout) }
        if now - lastStatsAt > statsLimit { return finish(.statsTimeout) }
        return .ok
    }

    /// The session is being closed by the normal path (Parar): nothing may fire afterwards.
    public mutating func stop() { finished = true }

    private mutating func finish(_ reason: WatchdogReason) -> WatchdogVerdict {
        finished = true
        return .terminate(reason)
    }
}
