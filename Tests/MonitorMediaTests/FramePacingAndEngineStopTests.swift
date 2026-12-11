import CoreMedia
import Foundation
import MonitorCore
import ScreenCaptureKit
import Testing
import WebRTC
@testable import MonitorMedia

// Frame pacing (repeat of the last frame, injectable clock) and MediaEngine stop invariants.
final class FrameBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [RTCVideoFrame] = []
    func add(_ f: RTCVideoFrame) { lock.withLock { items.append(f) } }
    var frames: [RTCVideoFrame] { lock.withLock { items } }
}

final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var ns: UInt64 = 5_000_000_000
    var now: UInt64 { lock.withLock { ns } }
    func advance(ms: UInt64) { lock.withLock { ns += ms * 1_000_000 } }
}

@Suite struct FramePacingTests {
    func make(_ box: FrameBox, _ clock: FakeClock) -> VideoPipeline {
        VideoPipeline(sink: { box.add($0) }, repeatIntervalNs: 1_000_000_000, clock: { clock.now }, startTimer: false)
    }

    @Test func staticScreenRepeatsTheLastFrameEverySecond() {
        let box = FrameBox(), clock = FakeClock()
        let pipeline = make(box, clock)
        let pb = Synthetic.pixelBuffer()
        pipeline.push(Synthetic.sampleBuffer(status: .complete, ptsSeconds: 2.0, pixelBuffer: pb))
        #expect(box.frames.count == 1)

        clock.advance(ms: 900)
        pipeline.tick(nowNs: clock.now)
        #expect(box.frames.count == 1, "antes de 1 s não repete")

        clock.advance(ms: 100)
        pipeline.tick(nowNs: clock.now)
        #expect(box.frames.count == 2)
        let repeated = box.frames[1]
        #expect((repeated.buffer as? RTCCVPixelBuffer)?.pixelBuffer === pb, "mesmo buffer, sem cópia")
        #expect(repeated.timeStampNs == 2_000_000_000 + 1_000_000_000, "timestamp avança com o relógio")

        clock.advance(ms: 1_000)
        pipeline.tick(nowNs: clock.now)
        #expect(box.frames.count == 3)
        #expect(box.frames[2].timeStampNs == 4_000_000_000)
        #expect(pipeline.snapshot == .init(delivered: 1, dropped: 0, repeated: 2))
    }

    @Test func freshFramesPostponeTheRepeat() {
        let box = FrameBox(), clock = FakeClock()
        let pipeline = make(box, clock)
        pipeline.push(Synthetic.sampleBuffer(status: .complete, ptsSeconds: 1))
        clock.advance(ms: 800)
        pipeline.push(Synthetic.sampleBuffer(status: .complete, ptsSeconds: 1.8))
        clock.advance(ms: 800)
        pipeline.tick(nowNs: clock.now)
        #expect(box.frames.count == 2, "o frame novo reiniciou a contagem")
        #expect(pipeline.snapshot.repeated == 0)
    }

    @Test func nothingToRepeatBeforeTheFirstFrameOrAfterStop() {
        let box = FrameBox(), clock = FakeClock()
        let pipeline = make(box, clock)
        clock.advance(ms: 5_000)
        pipeline.tick(nowNs: clock.now)
        #expect(box.frames.isEmpty)
        pipeline.push(Synthetic.sampleBuffer(status: .complete))
        pipeline.stop()
        clock.advance(ms: 5_000)
        pipeline.tick(nowNs: clock.now)
        pipeline.push(Synthetic.sampleBuffer(status: .complete))
        #expect(box.frames.count == 1)
    }

    @Test func incompleteFramesAreNeitherDeliveredNorRepeated() {
        let box = FrameBox(), clock = FakeClock()
        let pipeline = make(box, clock)
        pipeline.push(Synthetic.sampleBuffer(status: .idle))
        clock.advance(ms: 2_000)
        pipeline.tick(nowNs: clock.now)
        #expect(box.frames.isEmpty)
        #expect(pipeline.snapshot.dropped == 1)
    }

    @Test func realTimerRepeatsWithoutInjection() async throws {
        let box = FrameBox()
        let pipeline = VideoPipeline(sink: { box.add($0) }, repeatIntervalNs: 100_000_000)
        pipeline.push(Synthetic.sampleBuffer(status: .complete))
        try await Task.sleep(for: .milliseconds(700))
        pipeline.stop()
        #expect(box.frames.count >= 2)
    }
}

@Suite struct EngineStopTests {
    static let goodAnswer = FakeSdp.goodAnswer

    func make(_ peer: FakePeer, _ cap: any MediaCapture) -> MediaEngine {
        MediaEngine(allowedCandidateAddresses: ["192.168.1.33"], statsInterval: .milliseconds(10),
                    makePeer: { _, _ in peer }, capture: cap, log: { _, _ in }, onStats: { _ in })
    }

    @Test func stopAlwaysStopsTheCaptureEvenWhenIdle() async {
        let cap = FakeCapture()
        let engine = make(FakePeer(), cap)
        await engine.stop()
        await engine.stop()
        #expect(cap.lock.withLock { cap.stopped } == 2)
    }

    @Test func startCancelledDuringCaptureThrowsCancellationAndClosesThePeer() async throws {
        let peer = FakePeer(), cap = RealisticCapture()
        let engine = make(peer, cap)
        let start = Task { try await engine.start(displayID: 1) }
        while !cap.isWaiting { try await Task.sleep(for: .milliseconds(5)) }
        start.cancel()
        await engine.stop()
        cap.release()
        await #expect(throws: CancellationError.self) { _ = try await start.value }
        #expect(!cap.isRunning)
        #expect(peer.lock.withLock { peer.closed } >= 1)
        // O motor volta a poder iniciar.
        #expect(await !engine.isRunning)
    }

    @Test func staleStartDoesNotStopTheCaptureOfANewerStart() async throws {
        // stop() durante o start A e um start B já em andamento: A termina sem derrubar a captura de B.
        let cap = FakeCapture()
        let engine = make(FakePeer(), cap)
        _ = try await engine.start(displayID: 1)
        await engine.stop()
        _ = try await engine.start(displayID: 1)
        #expect(await engine.isRunning)
        await engine.stop()
    }

    @Test(arguments: [
        ("a=candidate:1 1 udp 1 8.8.8.8 5 typ host", "candidate fora da LAN"),
        ("a=candidate:1 1 tcp 1 192.168.1.50 5 typ host tcptype active", "candidate TCP"),
    ])
    func hostileCandidateIsFilteredBeforeLibwebrtc(candidate: String, why: String) async throws {
        let peer = FakePeer()
        let engine = make(peer, FakeCapture())
        _ = try await engine.start(displayID: 1)
        let bad = Self.goodAnswer + candidate + "\r\n"
        let n = try await engine.applyAnswer(bad)   // aceita: o candidate é removido, não recusa (F-RD2)
        #expect(n.profileLevelID == "42e01f", "\(why)")
        let sent = peer.lock.withLock { peer.answers }
        #expect(sent.count == 1)
        #expect(!(sent.first ?? "").contains("a=candidate"), "\(why)")
        await engine.stop()
    }

    @Test func failuresMapToTheRealProtocolCode() {
        #expect(MediaEngineError.offerInvalid(.sdpFailed).signalReason == .sdpFailed)
        #expect(MediaEngineError.offerInvalid(.codecUnavailable).signalReason == .codecUnavailable)
        #expect(MediaEngineError.answerInvalid(.sdpFailed).signalReason == .sdpFailed)
        #expect(MediaEngineError.capture("x").signalReason == .displayFailed)
        #expect(MediaEngineError.iceGatheringTimeout.signalReason == .iceFailed)
        #expect(MediaEngineError.webrtc("x").signalReason == .sdpFailed)
    }
}
