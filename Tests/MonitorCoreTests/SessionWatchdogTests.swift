import Testing
@testable import MonitorCore

/// All times are injected seconds on a monotonic clock: no real sleeping here.
@Suite struct SessionWatchdogTests {
    private func fresh(at t: Double = 0) -> SessionWatchdog { SessionWatchdog(startedAt: t) }

    @Test func healthySessionWithFlowingStatsNeverTerminates() {
        var w = fresh()
        for s in stride(from: 1.0, through: 120.0, by: 1.0) {
            w.statsReceived(bytesSent: s * 1_000, framesSent: s * 10, at: s)
            #expect(w.check(at: s) == .ok)
        }
    }

    @Test func reconnectingBeforeTenSecondsDoesNotTerminate() {
        var w = fresh()
        #expect(w.iceStateChanged(.disconnected, at: 5) == .ok)
        w.statsReceived(bytesSent: 9 * 1_000, framesSent: 9 * 10, at: 9)
        #expect(w.check(at: 14.9) == .ok)
        #expect(w.iceStateChanged(.healthy, at: 14.9) == .ok)
        // The disconnect timer was cleared: a new outage starts counting from zero.
        #expect(w.iceStateChanged(.disconnected, at: 15) == .ok)
        w.statsReceived(bytesSent: 20 * 1_000, framesSent: 20 * 10, at: 20)
        #expect(w.check(at: 24.9) == .ok)
    }

    @Test func disconnectedForExactlyTenSecondsIsStillOkAndTerminatesAfter() {
        var w = fresh()
        _ = w.iceStateChanged(.disconnected, at: 2)
        w.statsReceived(bytesSent: 11 * 1_000, framesSent: 11 * 10, at: 11)
        #expect(w.check(at: 12) == .ok)                       // exactly 10 s: the limit is "more than 10 s"
        #expect(w.check(at: 12.001) == .terminate(.iceTimeout))
    }

    @Test func terminationFiresOnlyOnce() {
        var w = fresh()
        _ = w.iceStateChanged(.disconnected, at: 0)
        #expect(w.check(at: 11) == .terminate(.iceTimeout))
        #expect(w.check(at: 12) == .ok)
        #expect(w.iceStateChanged(.failed, at: 13) == .ok)
    }

    @Test func repeatedDisconnectedEventsDoNotRestartTheTimer() {
        var w = fresh()
        _ = w.iceStateChanged(.disconnected, at: 1)
        w.statsReceived(bytesSent: 8 * 1_000, framesSent: 8 * 10, at: 8)
        _ = w.iceStateChanged(.disconnected, at: 8)
        #expect(w.check(at: 11.5) == .terminate(.iceTimeout))
    }

    @Test func failedTerminatesImmediately() {
        var w = fresh()
        #expect(w.iceStateChanged(.failed, at: 3) == .terminate(.iceFailed))
    }

    @Test func noStatsForMoreThanTwentySecondsTerminates() {
        var w = fresh()
        w.statsReceived(bytesSent: 1 * 1_000, framesSent: 1 * 10, at: 1)
        #expect(w.check(at: 21) == .ok)                       // exactly 20 s
        #expect(w.check(at: 21.001) == .terminate(.statsTimeout))
    }

    @Test func statsThatNeverStartCountFromTheStartOfTheSession() {
        var w = fresh(at: 100)
        #expect(w.check(at: 120) == .ok)
        #expect(w.check(at: 120.5) == .terminate(.statsTimeout))
    }

    @Test func statsComingBackResetTheTimer() {
        var w = fresh()
        w.statsReceived(bytesSent: 1 * 1_000, framesSent: 1 * 10, at: 1)
        #expect(w.check(at: 19) == .ok)
        w.statsReceived(bytesSent: 19 * 1_000, framesSent: 19 * 10, at: 19)
        #expect(w.check(at: 38) == .ok)
        #expect(w.check(at: 39.5) == .terminate(.statsTimeout))
    }

    /// R-M6 I2: a stalled sender still yields a fresh `getStats` timestamp every tick; only the counters count.
    @Test func reportsWithFlatCountersAreNotProgress() {
        var w = fresh()
        w.statsReceived(bytesSent: 5_000, framesSent: 50, at: 5)
        for s in stride(from: 6.0, through: 25.0, by: 1.0) {
            w.statsReceived(bytesSent: 5_000, framesSent: 50, at: s)     // new report, nothing sent
        }
        #expect(w.check(at: 25) == .ok)                                  // exactly 20 s after the last progress
        #expect(w.check(at: 25.5) == .terminate(.statsTimeout))
    }

    @Test func growingBytesOrFramesAloneCountAsProgress() {
        var w = fresh()
        w.statsReceived(bytesSent: 10, framesSent: 1, at: 1)
        w.statsReceived(bytesSent: 10, framesSent: 2, at: 15)            // frames only
        w.statsReceived(bytesSent: 20, framesSent: 2, at: 30)            // bytes only
        #expect(w.check(at: 49) == .ok)
        #expect(w.check(at: 50.5) == .terminate(.statsTimeout))
    }

    @Test func aCounterGoingBackwardsIsABaselineNotProgress() {
        var w = fresh()
        w.statsReceived(bytesSent: 9_000, framesSent: 90, at: 1)
        w.statsReceived(bytesSent: 10, framesSent: 1, at: 15)            // encoder restarted
        #expect(w.check(at: 21.5) == .terminate(.statsTimeout))
    }

    @Test func iceTimeoutWinsOverStatsTimeoutWhenBothExpire() {
        var w = fresh()
        _ = w.iceStateChanged(.disconnected, at: 0)
        #expect(w.check(at: 30) == .terminate(.iceTimeout))
    }

    @Test func stopWinsOverAConcurrentTimeout() {
        var w = fresh()
        _ = w.iceStateChanged(.disconnected, at: 0)
        w.stop()                                              // Parar arrives just before the tick
        #expect(w.check(at: 60) == .ok)
        #expect(w.iceStateChanged(.failed, at: 61) == .ok)
    }

    @Test func closedStateIsIgnored() {
        var w = fresh()
        _ = w.iceStateChanged(.disconnected, at: 0)
        #expect(w.iceStateChanged(.closed, at: 1) == .ok)
        #expect(w.check(at: 5) == .ok)
    }

    @Test func clockGoingBackwardsNeverTerminates() {
        var w = fresh(at: 50)
        _ = w.iceStateChanged(.disconnected, at: 60)
        #expect(w.check(at: 10) == .ok)
    }

    @Test func reasonsUseTheLogEventNames() {
        #expect(WatchdogReason.iceTimeout.rawValue == "ice-timeout")
        #expect(WatchdogReason.statsTimeout.rawValue == "stats-timeout")
        #expect(WatchdogReason.iceFailed.rawValue == "ice-failed")
    }
}
