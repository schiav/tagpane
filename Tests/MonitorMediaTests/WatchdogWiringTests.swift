import CoreMedia
import Foundation
import MonitorCore
import Testing
@testable import MonitorMedia

/// Manual clock shared with the engine (seconds).
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var t = 0.0
    var now: Double { lock.withLock { t } }
    func advance(_ s: Double) { lock.withLock { t += s } }
}

final class Failures: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [SignalReason] = []
    func add(_ r: SignalReason) { lock.withLock { items.append(r) } }
    var all: [SignalReason] { lock.withLock { items } }
}

/// P51: the watchdog is wired into the production `MediaEngine` (ICE handler + stats loop), and the frame
/// counters reach the periodic report.
@Suite struct WatchdogWiringTests {
    private func make(
        peer: FakePeer, clock: TestClock, events: Events, failures: Failures, reports: Reports = Reports()
    ) -> MediaEngine {
        MediaEngine(
            allowedCandidateAddresses: ["192.0.2.10"], statsInterval: .milliseconds(5),
            makePeer: { _, _ in peer }, capture: FakeCapture(),
            log: { events.add($0, $1) }, onStats: { reports.add($0) },
            onFailure: { failures.add($0) }, clock: { clock.now })
    }

    private func waitFor(_ cond: @Sendable () -> Bool) async throws {
        for _ in 0..<400 where !cond() { try await Task.sleep(for: .milliseconds(5)) }
    }

    private func sample(_ s: Double) -> SendStatsSample {
        SendStatsSample(timeMs: s * 1_000, bytesSent: s * 1_000, framesSent: s * 10, qualityLimitationReason: nil)
    }

    @Test func disconnectedForMoreThanTenSecondsEndsTheSessionWithIceTimeout() async throws {
        let peer = FakePeer(), clock = TestClock(), events = Events(), failures = Failures()
        let e = make(peer: peer, clock: clock, events: events, failures: failures)
        _ = try await e.start(displayID: 1)
        peer.fireIce(.disconnected)
        try await Task.sleep(for: .milliseconds(50))           // let the engine record the disconnect at t = 0
        clock.advance(10.5)
        peer.setSamples([sample(1)])                           // stats keep flowing; only ICE is down
        try await waitFor { failures.all.count == 1 }
        #expect(failures.all == [.iceFailed])
        #expect(events.names.contains("ice-timeout"))
        await e.stop()
    }

    @Test func recoveringBeforeTenSecondsKeepsTheSession() async throws {
        let peer = FakePeer(), clock = TestClock(), events = Events(), failures = Failures()
        let e = make(peer: peer, clock: clock, events: events, failures: failures)
        _ = try await e.start(displayID: 1)
        peer.fireIce(.disconnected)
        try await Task.sleep(for: .milliseconds(50))
        clock.advance(6)
        peer.fireIce(.healthy)
        try await Task.sleep(for: .milliseconds(50))
        clock.advance(6)
        try await Task.sleep(for: .milliseconds(60))
        #expect(failures.all.isEmpty)
        await e.stop()
    }

    @Test func iceFailedEndsTheSessionAtOnce() async throws {
        let peer = FakePeer(), clock = TestClock(), events = Events(), failures = Failures()
        let e = make(peer: peer, clock: clock, events: events, failures: failures)
        _ = try await e.start(displayID: 1)
        peer.fireIce(.failed)
        try await waitFor { failures.all.count == 1 }
        #expect(failures.all == [.iceFailed])
        #expect(events.names.contains("ice-failed"))
        await e.stop()
    }

    @Test func noStatsForMoreThanTwentySecondsEndsTheSessionWithStatsTimeout() async throws {
        let peer = FakePeer(), clock = TestClock(), events = Events(), failures = Failures()
        let e = make(peer: peer, clock: clock, events: events, failures: failures)
        _ = try await e.start(displayID: 1)
        clock.advance(20.5)                                    // the fake peer never produces a report
        try await waitFor { failures.all.count == 1 }
        #expect(failures.all == [.iceFailed])
        #expect(events.names.contains("stats-timeout"))
        await e.stop()
    }

    /// R-M6 I2: the sender is stalled (counters flat) but every report has a NEW timestamp.
    @Test func stalledSenderWithFreshTimestampsEndsTheSessionWithStatsTimeout() async throws {
        let peer = FakePeer(), clock = TestClock(), events = Events(), failures = Failures()
        let reports = Reports()
        let e = make(peer: peer, clock: clock, events: events, failures: failures, reports: reports)
        _ = try await e.start(displayID: 1)
        let stalled = (1...2_000).map {
            SendStatsSample(timeMs: Double($0) * 1_000, bytesSent: 5_000, framesSent: 50, qualityLimitationReason: nil)
        }
        peer.setSamples(stalled)
        // The first sample counts as progress (0 -> 5,000 bytes): the engine must consume it before the clock moves.
        try await waitFor { !reports.all.isEmpty }
        #expect(!reports.all.isEmpty)
        // Steps shorter than the limit, with samples consumed in between: if a fresh report counted as progress,
        // the deadline would keep moving and never expire.
        for _ in 0..<5 {
            clock.advance(5)
            let seen = reports.all.count
            try await waitFor { reports.all.count >= seen + 2 }
        }
        try await waitFor { failures.all.count == 1 }
        #expect(failures.all == [.iceFailed])
        #expect(events.names.contains("stats-timeout"))
        await e.stop()
    }

    @Test func growingBytesNeverTimeOut() async throws {
        let peer = FakePeer(), clock = TestClock(), events = Events(), failures = Failures()
        let e = make(peer: peer, clock: clock, events: events, failures: failures)
        _ = try await e.start(displayID: 1)
        peer.setSamples((1...2_000).map { sample(Double($0)) })
        for _ in 0..<12 { clock.advance(10); try await Task.sleep(for: .milliseconds(15)) }   // 120 s
        #expect(failures.all.isEmpty)
        await e.stop()
    }

    /// R-M6 I2: a `getStats` that never answers must not keep the watchdog from running.
    @Test func hangingGetStatsStillTimesOut() async throws {
        let peer = FakePeer(), clock = TestClock(), events = Events(), failures = Failures()
        peer.hangStats = true
        let e = make(peer: peer, clock: clock, events: events, failures: failures)
        _ = try await e.start(displayID: 1)
        clock.advance(20.5)
        try await waitFor { failures.all.count == 1 }
        #expect(events.names.contains("stats-timeout"))
        await e.stop()
    }

    @Test func stoppingTheEngineSilencesTheWatchdog() async throws {
        let peer = FakePeer(), clock = TestClock(), events = Events(), failures = Failures()
        let e = make(peer: peer, clock: clock, events: events, failures: failures)
        _ = try await e.start(displayID: 1)
        peer.fireIce(.disconnected)
        await e.stop()
        clock.advance(60)
        peer.fireIce(.failed)
        try await Task.sleep(for: .milliseconds(60))
        #expect(failures.all.isEmpty)
        #expect(!events.names.contains("ice-timeout"))
    }

    @Test func eachSessionStartsWithAFreshWatchdog() async throws {
        let peer = FakePeer(), clock = TestClock(), events = Events(), failures = Failures()
        let e = make(peer: peer, clock: clock, events: events, failures: failures)
        _ = try await e.start(displayID: 1)
        peer.fireIce(.disconnected)
        await e.stop()
        clock.advance(30)
        _ = try await e.start(displayID: 1)
        try await Task.sleep(for: .milliseconds(60))
        #expect(failures.all.isEmpty)
        await e.stop()
    }

    @Test func frameCountersReachThePeriodicReport() async throws {
        let peer = FakePeer(), clock = TestClock(), events = Events(), failures = Failures(), reports = Reports()
        peer.counters = (captured: 42, dropped: 3)
        peer.setSamples([sample(1), sample(2), sample(3)])
        let e = make(peer: peer, clock: clock, events: events, failures: failures, reports: reports)
        _ = try await e.start(displayID: 1)
        try await waitFor { !reports.all.isEmpty }
        #expect(reports.all.first?.capturedFrames == 42)
        #expect(reports.all.first?.droppedFrames == 3)
        await e.stop()
    }
}
