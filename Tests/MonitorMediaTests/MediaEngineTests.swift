import CoreMedia
import Foundation
import MonitorCore
import Testing
@testable import MonitorMedia

final class FakePeer: MediaPeer, @unchecked Sendable {
    let lock = NSLock()
    var offer: String
    var failOffer: MediaEngineError?
    var closed = 0
    var pushed = 0
    var answers: [String] = []
    var samples: [SendStatsSample] = []
    var offerDelay: Duration = .zero
    var counters: (captured: Int, dropped: Int) = (0, 0)
    var hangStats = false
    var iceHandler: (@Sendable (IceLinkState) -> Void)?

    init(offer: String = FakeSdp.goodOffer) { self.offer = offer }

    func makeOffer() async throws -> String {
        try await Task.sleep(for: offerDelay)
        if let failOffer { throw failOffer }
        return offer
    }
    func applyAnswer(_ sdp: String) async throws { lock.withLock { answers.append(sdp) } }
    func sendStats() async -> SendStatsSample? {
        if lock.withLock({ hangStats }) { try? await Task.sleep(for: .seconds(3600)); return nil }
        return lock.withLock { samples.isEmpty ? nil : samples.removeFirst() }
    }
    func push(_ sampleBuffer: CMSampleBuffer) { lock.withLock { pushed += 1 } }
    func close() { lock.withLock { closed += 1 } }
    var frameCounters: (captured: Int, dropped: Int) { lock.withLock { counters } }
    func setIceStateHandler(_ handler: @escaping @Sendable (IceLinkState) -> Void) { lock.withLock { iceHandler = handler } }
    func fireIce(_ s: IceLinkState) { lock.withLock { iceHandler }?(s) }
    func setSamples(_ s: [SendStatsSample]) { lock.withLock { samples = s } }
}

final class FakeCapture: MediaCapture, @unchecked Sendable {
    let lock = NSLock()
    var started: [UInt32] = []
    var stopped = 0
    var failStart: MediaEngineError?
    var onFrame: (@Sendable (CMSampleBuffer) -> Void)?

    func start(displayID: UInt32, onFrame: @escaping @Sendable (CMSampleBuffer) -> Void) async throws {
        if let failStart { throw failStart }
        lock.withLock { started.append(displayID); self.onFrame = onFrame }
    }
    func stop() async { lock.withLock { stopped += 1 } }
}

final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(String, [String: String])] = []
    func add(_ e: String, _ d: [String: String]) { lock.withLock { items.append((e, d)) } }
    var names: [String] { lock.withLock { items.map(\.0) } }
    var all: [(String, [String: String])] { lock.withLock { items } }
}

final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [MediaStatsReport] = []
    func add(_ r: MediaStatsReport) { lock.withLock { items.append(r) } }
    var all: [MediaStatsReport] { lock.withLock { items } }
}

@Suite struct MediaEngineTests {
    func engine(
        peer: FakePeer, capture: FakeCapture, events: Events = Events(), reports: Reports = Reports()
    ) -> MediaEngine {
        MediaEngine(
            allowedCandidateAddresses: ["192.0.2.10"], statsInterval: .milliseconds(10),
            makePeer: { _, _ in peer }, capture: capture,
            log: { events.add($0, $1) }, onStats: { reports.add($0) })
    }

    @Test func startCapturesTheDisplayAndReturnsTheValidatedOffer() async throws {
        let peer = FakePeer(), capture = FakeCapture(), events = Events()
        let e = engine(peer: peer, capture: capture, events: events)
        let sdp = try await e.start(displayID: 3)
        #expect(sdp == FakeSdp.goodOffer)
        #expect(capture.started == [3])
        #expect(await e.isRunning)
        #expect(events.names.contains("offer-summary"))
        await e.stop()
    }

    @Test func framesFromTheCaptureReachThePeer() async throws {
        let peer = FakePeer(), capture = FakeCapture()
        let e = engine(peer: peer, capture: capture)
        _ = try await e.start(displayID: 3)
        capture.onFrame?(Synthetic.sampleBuffer(status: .complete))
        capture.onFrame?(Synthetic.sampleBuffer(status: .complete))
        #expect(peer.pushed == 2)
        await e.stop()
    }

    @Test func invalidOfferIsNeverReturnedAndEverythingIsTornDown() async {
        let peer = FakePeer(offer: FakeSdp.ipv6Offer), capture = FakeCapture()
        let e = engine(peer: peer, capture: capture)
        await #expect(throws: MediaEngineError.offerInvalid(.sdpFailed)) { try await e.start(displayID: 3) }
        #expect(peer.closed == 1)
        #expect(capture.stopped == 1)
        #expect(await !e.isRunning)
    }

    @Test func captureFailureClosesThePeer() async {
        let peer = FakePeer(), capture = FakeCapture()
        capture.failStart = .capture("sem permissão")
        let e = engine(peer: peer, capture: capture)
        await #expect(throws: MediaEngineError.capture("sem permissão")) { try await e.start(displayID: 3) }
        #expect(peer.closed == 1)
        #expect(await !e.isRunning)
    }

    @Test func iceTimeoutPropagatesAndTearsDown() async {
        let peer = FakePeer(), capture = FakeCapture()
        peer.failOffer = .iceGatheringTimeout
        let e = engine(peer: peer, capture: capture)
        await #expect(throws: MediaEngineError.iceGatheringTimeout) { try await e.start(displayID: 3) }
        #expect(peer.closed == 1 && capture.stopped == 1)
    }

    @Test func secondStartIsRefused() async throws {
        let e = engine(peer: FakePeer(), capture: FakeCapture())
        _ = try await e.start(displayID: 3)
        await #expect(throws: MediaEngineError.alreadyRunning) { try await e.start(displayID: 3) }
        await e.stop()
    }

    @Test func answerIsValidatedThenApplied() async throws {
        let peer = FakePeer(), capture = FakeCapture(), events = Events()
        let e = engine(peer: peer, capture: capture, events: events)
        _ = try await e.start(displayID: 3)
        let n = try await e.applyAnswer(FakeSdp.goodAnswer)
        #expect(n.profileLevelID == "42e01f" && n.packetizationMode == 1)
        #expect(peer.answers == [FakeSdp.goodAnswer])
        let applied = events.all.first { $0.0 == "answer-applied" }
        #expect(applied?.1["fmtp"]?.contains("profile-level-id=42e01f") == true)
        await e.stop()
    }

    @Test func answerWithAnotherProfileIsRefusedAndNotApplied() async throws {
        let peer = FakePeer(), capture = FakeCapture()
        let e = engine(peer: peer, capture: capture)
        _ = try await e.start(displayID: 3)
        await #expect(throws: MediaEngineError.answerInvalid(.codecUnavailable)) {
            try await e.applyAnswer(FakeSdp.highAnswer)
        }
        #expect(peer.answers.isEmpty)
        await e.stop()
    }

    @Test func answerBeforeStartIsRefused() async {
        let e = engine(peer: FakePeer(), capture: FakeCapture())
        await #expect(throws: MediaEngineError.notRunning) { try await e.applyAnswer(FakeSdp.goodAnswer) }
    }

    @Test func stopIsCleanAndIdempotent() async throws {
        let peer = FakePeer(), capture = FakeCapture()
        let e = engine(peer: peer, capture: capture)
        _ = try await e.start(displayID: 3)
        await e.stop()
        await e.stop()
        #expect(peer.closed == 1)
        // F-RD/I1: o teardown sempre chama `capture.stop()` (idempotente na captura real); o peer fecha uma vez só.
        #expect(capture.stopped == 2)
        #expect(await !e.isRunning)
    }

    @Test func canStartAgainAfterStop() async throws {
        let capture = FakeCapture()
        let e = engine(peer: FakePeer(), capture: capture)
        _ = try await e.start(displayID: 3)
        await e.stop()
        _ = try await e.start(displayID: 3)
        #expect(capture.started.count == 2)
        await e.stop()
    }

    @Test func cancelledStartTearsDown() async throws {
        let peer = FakePeer(), capture = FakeCapture()
        peer.offerDelay = .seconds(5)
        let e = engine(peer: peer, capture: capture)
        let task = Task { try await e.start(displayID: 3) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        _ = try? await task.value
        #expect(peer.closed == 1 && capture.stopped == 1)
        #expect(await !e.isRunning)
    }

    @Test func statsAreReportedFromCounterDeltas() async throws {
        let peer = FakePeer(), capture = FakeCapture(), reports = Reports()
        peer.samples = (0..<200).map {
            SendStatsSample(timeMs: Double($0) * 1_000, bytesSent: Double($0) * 250_000, framesSent: Double($0) * 30,
                            qualityLimitationReason: "none")
        }
        let e = engine(peer: peer, capture: capture, reports: reports)
        _ = try await e.start(displayID: 3)
        try await Task.sleep(for: .milliseconds(300))
        await e.stop()
        let first = try #require(reports.all.first)
        #expect(first.fps == 30 && first.kbps == 2_000 && first.qualityLimitationReason == "none")
    }
}
