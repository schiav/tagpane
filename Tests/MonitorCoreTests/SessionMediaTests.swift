import Foundation
import Testing
@testable import MonitorCore

// S08a: mensagens de mídia na Session (offer → answer → playing → stats → stop) com gerador de offer FALSO
// injetado por closure (`onReceiverReady`); a libwebrtc só entra no S08b.
//
// Portados da POC (tests/session.test.cjs, tests/protocol.test.cjs A02, tests/t03-sdp-protocol-log.test.cjs):
//   - "sessão: receiver-ready válido notifica; answer sem offer é fora de ordem e derruba o socket"
//     → receiverReadyTriggersTheInjectedOfferGenerator, answerBeforeOfferDropsTheSocket
//   - A02 checkOrder (ordem answer/playing/stats): já em ProtocolTests; aqui o mesmo contra a Session real
//     → playingBeforeAnswerDropsTheSocket, statsOnlyAfterPlaying
//   - summarizeSdp (answer sem H264 / áudio / application): SdpInfoTests + answerWithoutH264…/answerWithAudio…
//   - stats: log amostrado (createStatsGate) → statsAreLoggedAtMostOncePerInterval
//   - stop em NEGOTIATING/STREAMING → stopFromReceiverAndFromHostEndSessionInStreaming
// Não portados: hostSuspended e o gate `senderIce` (STREAMING só com ICE conectado do host); o S08a segue o
// cartão: NEGOTIATING → STREAMING ao receber `playing`.

final class MediaProbe: @unchecked Sendable {
    var readyIDs: [String] = []
    var answers: [(String, NegotiatedH264, String)] = []
}

struct MediaFixture {
    let clock = Clock()
    let controller: SessionController
    let log = LogSink()
    let probe = MediaProbe()
    let conn = FakeConnection("a")
    let sessionID: String

    static let sid = String(repeating: "c", count: 32)

    /// `autoOffer`: o gerador falso responde ao receiver-ready com um offer válido (como o S08b fará).
    init(negotiationTimeoutMs: Int? = nil, autoOffer: String? = nil) throws {
        let clock = self.clock, log = self.log, probe = self.probe
        let box = ControllerBox()
        let pairing = Pairing(now: { clock.ms }, randomPIN: { 123_456 }, randomSessionID: { Self.sid })
        controller = SessionController(
            pairing: pairing, now: { clock.ms }, negotiationTimeoutMs: negotiationTimeoutMs,
            onReceiverReady: { id in
                probe.readyIDs.append(id)
                if let autoOffer { _ = box.controller?.sendOffer(sessionID: id, sdp: autoOffer) }
            },
            onAnswer: { id, h264, sdp in probe.answers.append((id, h264, sdp)) },
            log: { log.events.append($0) })
        box.controller = controller
        sessionID = Self.sid
        _ = controller.sourceReady(SessionFixture.source)
        conn.onClose = { [controller, conn] in controller.onClose(conn) }
        controller.onOpen(conn)
        controller.onText(pairRequest(pin: "\"123456\""), from: conn)
        try controller.approve().get()
    }

    final class ControllerBox: @unchecked Sendable { var controller: SessionController? }

    var phase: SessionPhase { controller.publicState().phase }

    func send(_ type: String, _ fields: String) { controller.onText(msg(type, fields), from: conn) }
    func ready() { send("receiver-ready", #""sessionId":"\#(sessionID)""#) }
    func answer(_ sdp: String) {
        send("answer", #""sessionId":"\#(sessionID)","sdp":\#(jsonString(sdp))"#)
    }
    func playing(width: Int = 1024, height: Int = 768) {
        send("playing", #""sessionId":"\#(sessionID)","width":\#(width),"height":\#(height)"#)
    }
    func stats() { send("stats", #""sessionId":"\#(sessionID)","sample":\#(Self.sample)"#) }
    func stop(_ reason: String = "USER_STOP") { send("stop", #""sessionId":"\#(sessionID)","reason":"\#(reason)""#) }

    /// Caminho feliz até o offer enviado.
    func offered() throws {
        ready()
        try controller.sendOffer(sessionID: sessionID, sdp: SDPFixture.offer()).get()
    }

    static let sample = #"{"timestampMs":1,"videoWidth":1024,"videoHeight":768,"framesDecoded":10,"framesDropped":0,"bytesReceived":1000,"packetsLost":0,"fps":29.5,"currentTime":1.5,"codec":"video/H264","iceState":"connected"}"#
}

func jsonString(_ s: String) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: [s], options: [.withoutEscapingSlashes])) ?? Data()
    let arr = String(decoding: data, as: UTF8.self)
    return String(arr.dropFirst().dropLast())
}

@Suite struct SessionMediaTests {
    @Test func receiverReadyTriggersTheInjectedOfferGenerator() throws {
        let f = try MediaFixture(autoOffer: SDPFixture.offer())
        f.ready()
        #expect(f.probe.readyIDs == [f.sessionID])
        let offer = try #require(f.conn.sent.last)
        #expect(offer["type"] as? String == "offer" && offer["sessionId"] as? String == f.sessionID)
        #expect(offer["v"] as? Int == 1)
        #expect((offer["sdp"] as? String)?.hasPrefix("v=0") == true)
        #expect(Set(offer.keys) == ["v", "type", "sessionId", "sdp"])
    }

    @Test func offerWireFormatMatchesWhatReceiverJsExpects() throws {
        let line = SignalOutbound.offer(sessionId: sid, sdp: "v=0\r\na=x:/y\r\n")
        #expect(line == #"{"sdp":"v=0\r\na=x:/y\r\n","sessionId":"\#(sid)","type":"offer","v":1}"#)
    }

    @Test func sendOfferRespectsOrderAndSessionAndValidity() throws {
        let f = try MediaFixture()
        // antes do receiver-ready
        #expect(failure(f.controller.sendOffer(sessionID: f.sessionID, sdp: SDPFixture.offer())) == .badMessage)
        f.ready()
        // outro sessionId
        #expect(failure(f.controller.sendOffer(sessionID: String(repeating: "d", count: 32), sdp: SDPFixture.offer())) == .authFailed)
        #expect(failure(f.controller.sendOffer(sessionID: f.sessionID, sdp: SDPFixture.offer())) == nil)
        // segundo offer
        #expect(failure(f.controller.sendOffer(sessionID: f.sessionID, sdp: SDPFixture.offer())) == .badMessage)
        #expect(f.conn.sent.filter { $0["type"] as? String == "offer" }.count == 1)
    }

    @Test func invalidHostOfferIsNeverSentAndStopsTheSession() throws {
        let f = try MediaFixture()
        f.ready()
        let vp8 = SDPFixture.offer([(96, "VP8/90000", nil)])
        #expect(failure(f.controller.sendOffer(sessionID: f.sessionID, sdp: vp8)) == .codecUnavailable)
        #expect(!f.conn.sent.contains { $0["type"] as? String == "offer" })
        #expect(f.conn.sent.contains { $0["type"] as? String == "stop" && $0["reason"] as? String == "CODEC_UNAVAILABLE" })
        #expect(f.phase == .stopping)

        let g = try MediaFixture()
        g.ready()
        let mdns = SDPFixture.offer(candidates: ["a=candidate:1 1 udp 1 abc.local 5000 typ host"])
        #expect(failure(g.controller.sendOffer(sessionID: g.sessionID, sdp: mdns)) == .sdpFailed)
        #expect(g.conn.sent.contains { $0["reason"] as? String == "SDP_FAILED" })
    }

    @Test func sendOfferWithoutActiveSessionIsRefused() {
        let c = SessionController()
        #expect(failure(c.sendOffer(sessionID: MediaFixture.sid, sdp: SDPFixture.offer())) == .authFailed)
    }

    @Test func answerBeforeOfferDropsTheSocket() throws {
        let f = try MediaFixture()
        f.ready()
        f.answer(SDPFixture.answer([SDPFixture.cb]))
        #expect(f.conn.lastCode == "BAD_MESSAGE" && f.conn.closed != nil)
        #expect(f.probe.answers.isEmpty)
    }

    @Test func validAnswerReachesTheInjectedHandlerWithTheNegotiatedFmtp() throws {
        let f = try MediaFixture()
        try f.offered()
        let sdp = SDPFixture.answer([SDPFixture.cb])
        f.answer(sdp)
        #expect(f.probe.answers.count == 1)
        #expect(f.probe.answers[0].0 == f.sessionID && f.probe.answers[0].1.profileLevelID == "42e01f")
        #expect(f.probe.answers[0].2 == sdp)
        #expect(f.phase == .negotiating)
        f.answer(sdp)   // segunda answer: fora de ordem
        #expect(f.conn.lastCode == "BAD_MESSAGE")
        #expect(f.probe.answers.count == 1)
    }

    @Test func answerWithoutH264StopsWithCodecUnavailable() throws {
        let f = try MediaFixture()
        try f.offered()
        f.answer(SDPFixture.answer([(96, "VP8/90000", nil)]))
        #expect(f.conn.sent.contains { $0["type"] as? String == "stop" && $0["reason"] as? String == "CODEC_UNAVAILABLE" })
        #expect(f.phase == .stopping && f.controller.publicState().lastError?.code == .codecUnavailable)
        #expect(f.probe.answers.isEmpty)
    }

    @Test func answerWithAudioOrNoVideoStopsWithSdpFailed() throws {
        let audio = ["m=audio 9 UDP/TLS/RTP/SAVPF 111", "a=mid:1", "a=recvonly", "a=rtpmap:111 opus/48000/2"]
        let f = try MediaFixture()
        try f.offered()
        f.answer(SDPFixture.answer([SDPFixture.cb], extra: audio))
        #expect(f.conn.sent.contains { $0["reason"] as? String == "SDP_FAILED" })
        #expect(f.phase == .stopping)

        let g = try MediaFixture()
        try g.offered()
        g.answer(SDPFixture.join(SDPFixture.head()))
        #expect(g.controller.publicState().lastError?.code == .sdpFailed)
    }

    @Test func answerWithAProfileWeDidNotOfferIsCodecUnavailable() throws {
        let f = try MediaFixture()
        try f.offered()
        f.answer(SDPFixture.answer([(104, "H264/90000", "packetization-mode=1;profile-level-id=640c1f")]))
        #expect(f.controller.publicState().lastError?.code == .codecUnavailable)
    }

    @Test func playingBeforeAnswerDropsTheSocket() throws {
        let f = try MediaFixture()
        try f.offered()
        f.playing()
        #expect(f.conn.lastCode == "BAD_MESSAGE" && f.conn.closed != nil)
        #expect(f.phase == .stopping, "o socket caiu: a sessão encerra e nunca chega a STREAMING")
    }

    @Test func playingAfterAnswerMovesToStreamingAndCancelsTheNegotiationTimeout() throws {
        let f = try MediaFixture(negotiationTimeoutMs: 20_000)
        try f.offered()
        f.answer(SDPFixture.answer([SDPFixture.cb]))
        f.playing()
        #expect(f.phase == .streaming)
        f.playing(width: 640, height: 480)   // repetido: idempotente
        #expect(f.phase == .streaming && f.conn.closed == nil)
        f.clock.advance(60_000)
        f.controller.tick()
        #expect(f.phase == .streaming, "streaming não expira pelo timeout de negociação")
    }

    @Test func negotiationTimeoutRestartsWhenTheOfferIsSent() throws {
        let f = try MediaFixture(negotiationTimeoutMs: 20_000)
        f.clock.advance(15_000)
        try f.offered()
        f.clock.advance(15_000)   // 30 s desde o approve, 15 s desde o offer
        f.controller.tick()
        #expect(f.phase == .negotiating)
        f.clock.advance(5_001)
        f.controller.tick()
        #expect(f.phase == .stopping && f.controller.publicState().lastError?.code == .timeout)
    }

    @Test func statsOnlyAfterPlaying() throws {
        let f = try MediaFixture()
        try f.offered()
        f.answer(SDPFixture.answer([SDPFixture.cb]))
        f.stats()   // NEGOTIATING: o receptor só manda stats depois de `playing`
        #expect(f.conn.lastCode == "BAD_MESSAGE" && f.conn.closed != nil)

        let g = try MediaFixture()
        try g.offered()
        g.answer(SDPFixture.answer([SDPFixture.cb]))
        g.playing()
        g.stats()
        #expect(g.conn.closed == nil && g.phase == .streaming)
    }

    @Test func statsAreLoggedAtMostOncePerInterval() throws {
        let f = try MediaFixture()
        try f.offered()
        f.answer(SDPFixture.answer([SDPFixture.cb]))
        f.playing()
        f.stats()
        f.clock.advance(1_000)
        f.stats()
        #expect(f.log.events.filter { $0.event == "receiver-stats" }.count == 1)
        f.clock.advance(ProtocolLimits.statsIntervalMs)
        f.stats()
        #expect(f.log.events.filter { $0.event == "receiver-stats" }.count == 2)
    }

    @Test func stopFromReceiverAndFromHostEndSessionInStreaming() throws {
        let f = try MediaFixture()
        try f.offered()
        f.answer(SDPFixture.answer([SDPFixture.cb]))
        f.playing()
        f.stop("PLAYBACK_BLOCKED")
        #expect(f.phase == .stopping && f.controller.publicState().lastError?.code == .playbackBlocked)

        let g = try MediaFixture()
        try g.offered()
        g.answer(SDPFixture.answer([SDPFixture.cb]))
        g.playing()
        g.controller.stopSession()
        #expect(g.phase == .stopping)
        #expect(g.conn.sent.contains { $0["type"] as? String == "stop" && $0["reason"] as? String == "USER_STOP" })
    }

    @Test func stopDuringNegotiationBeforeAnswerWorks() throws {
        let f = try MediaFixture()
        try f.offered()
        f.stop()
        #expect(f.phase == .stopping)
    }

    @Test func logsNeverCarrySdpCandidatesFingerprintOrCredentials() throws {
        let f = try MediaFixture()
        try f.offered()
        f.answer(SDPFixture.answer([SDPFixture.cb]))
        f.playing()
        f.stats()
        let bad = try MediaFixture()
        try bad.offered()
        bad.answer(SDPFixture.answer([(96, "VP8/90000", nil)]))
        for text in [f.log.lines, bad.log.lines] {
            for needle in SDPFixture.fakeSecrets + ["192.0.2.10", "198.51.100.7", "v=0", "a=candidate", "fingerprint", "123456"] {
                #expect(!text.contains(needle), "log vazou \(needle)")
            }
        }
        #expect(f.log.events.contains { $0.event == "offer-sent" && $0.details["chars"] != nil && $0.details["fmtp"] != nil })
        #expect(f.log.events.contains { $0.event == "answer" && $0.details["fmtp"]?.contains("42e01f") == true })
    }
}
