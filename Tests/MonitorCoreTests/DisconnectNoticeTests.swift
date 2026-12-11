import Foundation
import Testing
@testable import MonitorCore

@Suite struct DisconnectNoticeTests {
    let t0: TimeInterval = 1_000_000      // monotonic seconds (no sleep time)
    func at(_ s: TimeInterval) -> TimeInterval { t0 + s }

    /// A notice that went through streaming and dropped at t0.
    func dropped() -> DisconnectNotice {
        var n = DisconnectNotice()
        n.observe(streaming: true, now: at(-60))
        n.observe(streaming: false, now: t0)
        return n
    }

    /// `#expect` cannot call a mutating member directly.
    func due(_ n: inout DisconnectNotice, _ now: TimeInterval) -> Bool { n.due(now: now) }

    @Test func thresholdIsThirtySeconds() { #expect(DisconnectNotice.threshold == 30) }

    @Test func noNoticeBeforeThreshold() {
        var n = dropped()
        #expect(!due(&n, at(29.9)))
    }

    @Test func noticeAtThresholdOnlyOnce() {
        var n = dropped()
        #expect(due(&n, at(30)))
        #expect(!due(&n, at(31)))
        #expect(!due(&n, at(300)))
    }

    @Test func reconnectBeforeThresholdCancels() {
        var n = dropped()
        n.observe(streaming: true, now: at(10))
        #expect(!due(&n, at(45)))
    }

    @Test func secondDropGetsItsOwnNoticeAndClock() {
        var n = dropped()
        #expect(due(&n, at(30)))
        n.observe(streaming: true, now: at(100))
        n.observe(streaming: false, now: at(200))
        #expect(!due(&n, at(229)))      // the clock restarted at the second drop
        #expect(due(&n, at(230)))
    }

    @Test func neverStreamedNeverNotifies() {
        var n = DisconnectNotice()
        n.observe(streaming: false, now: t0)
        #expect(!due(&n, at(120)))
    }

    @Test func voluntaryStopNeverNotifies() {
        var n = DisconnectNotice()
        n.observe(streaming: true, now: at(-60))
        n.voluntaryStop()
        n.observe(streaming: false, now: t0)
        #expect(!due(&n, at(120)))
    }

    @Test func voluntaryStopAfterDropCancels() {
        var n = dropped()
        n.voluntaryStop()
        #expect(!due(&n, at(120)))
    }

    @Test func voluntaryStopDoesNotSilenceTheNextDrop() {
        var n = DisconnectNotice()
        n.observe(streaming: true, now: at(-60))
        n.voluntaryStop()
        n.observe(streaming: false, now: at(-50))
        n.observe(streaming: true, now: at(-10))
        n.observe(streaming: false, now: t0)
        #expect(due(&n, at(30)))
    }

    /// R-M6 I1: with a monotonic clock the sleep never shows up as elapsed time; `voluntaryStop` (sleep/wake) clears a drop.
    @Test func sleepResetsAPendingDrop() {
        var n = dropped()
        n.voluntaryStop()                               // systemWillSleep / systemDidWake
        #expect(!due(&n, at(8 * 3600)))
    }
}
