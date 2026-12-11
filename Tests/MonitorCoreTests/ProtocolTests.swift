import Foundation
import Testing
@testable import MonitorCore

// Porte de tests/protocol.test.cjs da POC (commit c57e71d): A01 (entrada malformada), A02 (ordem),
// A07 (hello) e A08 (limites). O upgrade (A07: rota/Origin/Host) e o limite de sockets não
// autenticados ficam em MonitorNetTests (UpgradeCheck, SlotGate), onde já estão portados.
// Fixtures de SDP são sintéticas.

let sid = "0123456789abcdef0123456789abcdef"
let synthSDP = "v=0 SYNTHETIC-FIXTURE-NOT-NEGOTIATION-PROOF"

func caps(userAgent: String = "SYNTHETIC-UA", secureContext: String = "true", extra: String = "") -> String {
    #"{"userAgent":"\#(userAgent)","secureContext":\#(secureContext),"rtcPeerConnection":true,"mediaStream":true,"videoSrcObject":true,"promises":true,"getStats":true\#(extra)}"#
}

func pairRequest(pin: String = "\"000000\"", capabilities: String = caps()) -> String {
    #"{"v":1,"type":"pair-request","pin":\#(pin),"capabilities":\#(capabilities)}"#
}

func msg(_ type: String, _ fields: String = "", v: Int = 1) -> String {
    #"{"v":\#(v),"type":"\#(type)"\#(fields.isEmpty ? "" : "," + fields)}"#
}

func code(_ r: Result<SignalMessage, SignalReason>) -> SignalReason? {
    if case .failure(let c) = r { return c }
    return nil
}

@Suite struct ProtocolParseTests {
    @Test(arguments: ["{", "null", "[]", "\"x\"", "1", ""])
    func a01_malformedRootIsBadMessage(raw: String) {
        #expect(code(SignalProtocol.parse(raw)) == .badMessage)
    }

    @Test func a01_versionExtraFieldUnknownTypeAndMissingVersion() {
        #expect(code(SignalProtocol.parse(msg("receiver-ready", #""sessionId":"\#(sid)""#, v: 2))) == .badMessage)
        #expect(code(SignalProtocol.parse(msg("receiver-ready", #""sessionId":"\#(sid)","extra":1"#))) == .badMessage)
        #expect(code(SignalProtocol.parse(msg("inventado"))) == .badMessage)
        #expect(code(SignalProtocol.parse(#"{"type":"receiver-ready","sessionId":"\#(sid)"}"#)) == .badMessage)
        #expect(code(SignalProtocol.parse(msg("receiver-ready", #""sessionId":"\#(sid)""#, v: 1).replacingOccurrences(of: "\"v\":1", with: "\"v\":\"1\""))) == .badMessage)
    }

    @Test func a01_sdpAboveLimitAndEmptySdpAreRejected() {
        let big = String(repeating: "a", count: ProtocolLimits.maxSdpChars + 1)
        #expect(code(SignalProtocol.parse(msg("answer", #""sessionId":"\#(sid)","sdp":"\#(big)""#))) == .badMessage)
        #expect(code(SignalProtocol.parse(msg("answer", #""sessionId":"\#(sid)","sdp":"""#))) == .badMessage)
        let atLimit = String(repeating: "a", count: ProtocolLimits.maxSdpChars)
        #expect(code(SignalProtocol.parse(msg("answer", #""sessionId":"\#(sid)","sdp":"\#(atLimit)""#))) == nil)
    }

    @Test func a01_noPermissiveCoercion() {
        #expect(code(SignalProtocol.parse(msg("playing", #""sessionId":"\#(sid)","width":"1024","height":768"#))) == .badMessage)
        #expect(code(SignalProtocol.parse(msg("playing", #""sessionId":"\#(sid)","width":1024.5,"height":768"#))) == .badMessage)
        #expect(code(SignalProtocol.parse(msg("playing", #""sessionId":"\#(sid)","width":0,"height":768"#))) == .badMessage)
        #expect(code(SignalProtocol.parse(msg("playing", #""sessionId":"\#(sid)","width":true,"height":768"#))) == .badMessage)
        #expect(code(SignalProtocol.parse(pairRequest(pin: "123456"))) == .badMessage)
    }

    @Test func a01_validMessageReturnsTypedValue() throws {
        let m = try SignalProtocol.parse(msg("playing", #""sessionId":"\#(sid)","width":1024,"height":768"#)).get()
        #expect(m == .playing(sessionId: sid, width: 1024, height: 768))
    }

    @Test func a01_wrongDirectionOfferFromIPadIsBadMessage() {
        #expect(code(SignalProtocol.parse(msg("offer", #""sessionId":"\#(sid)","sdp":"\#(synthSDP)""#))) == .badMessage)
        for hostType in ["paired", "pair-pending", "error"] {
            #expect(code(SignalProtocol.parse(msg(hostType))) == .badMessage, "\(hostType)")
        }
    }

    @Test func a01_capabilitiesExtraKeyLongUserAgentAndMissingKey() {
        #expect(code(SignalProtocol.parse(pairRequest(capabilities: caps(extra: #","hack":true"#)))) == .badMessage)
        #expect(code(SignalProtocol.parse(pairRequest(capabilities: caps(userAgent: String(repeating: "x", count: 257))))) == .badMessage)
        #expect(code(SignalProtocol.parse(pairRequest(capabilities: caps(userAgent: String(repeating: "x", count: 256))))) == nil)
        let missing = #"{"userAgent":"u","secureContext":true,"rtcPeerConnection":true}"#
        #expect(code(SignalProtocol.parse(pairRequest(capabilities: missing))) == .badMessage)
    }

    @Test func a01_secureContextMustBeNullOrBool() throws {
        let ok = try SignalProtocol.parse(pairRequest(capabilities: caps(secureContext: "null"))).get()
        guard case .pairRequest(_, let c, _) = ok else { Issue.record("tipo errado"); return }
        #expect(c.secureContext == nil)
        #expect(code(SignalProtocol.parse(pairRequest(capabilities: caps(secureContext: "\"yes\"")))) == .badMessage)
    }

    @Test(arguments: ["ABCDEF0123456789abcdef0123456789", "xyz", "0123456789abcdef0123456789abcdef0", "null", "12"])
    func a01_sessionIdMustBe32LowercaseHex(sidJSON: String) {
        let json = sidJSON == "null" || sidJSON == "12" ? sidJSON : "\"\(sidJSON)\""
        #expect(code(SignalProtocol.parse(msg("receiver-ready", #""sessionId":\#(json)"#))) == .badMessage)
    }

    @Test(arguments: ["12345", "1234567", "12345a", "١٢٣٤٥٦", " 12345", "123456\n"])
    func pinMustBeExactlySixAsciiDigits(pin: String) {
        let escaped = pin.replacingOccurrences(of: "\n", with: "\\n")
        #expect(code(SignalProtocol.parse(pairRequest(pin: "\"\(escaped)\""))) == .badMessage)
    }

    @Test func stopReasonMustBeKnown() throws {
        #expect(code(SignalProtocol.parse(msg("stop", #""sessionId":"\#(sid)","reason":"NOPE""#))) == .badMessage)
        #expect(try SignalProtocol.parse(msg("stop", #""sessionId":"\#(sid)","reason":"USER_STOP""#)).get()
            == .stop(sessionId: sid, reason: .userStop))
    }

    @Test func reasonSetMatchesThePOC() {
        let poc: Set<String> = [
            "UNSUPPORTED_CLIENT", "BAD_MESSAGE", "AUTH_FAILED", "RATE_LIMITED", "BUSY", "USER_REJECTED",
            "TIMEOUT", "PERMISSION_REQUIRED", "SOURCE_GONE", "CODEC_UNAVAILABLE", "SDP_FAILED", "ICE_FAILED",
            "PLAYBACK_BLOCKED", "TLS_REQUIRED", "PORT_IN_USE", "DISPLAY_FAILED", "HELPER_EXITED", "USER_STOP",
            "CONNECTION_LOST", "INTERNAL_ERROR",
            // Added for remembered devices (plan §3.3, §3.7).
            "DEVICE_UNKNOWN", "DEVICE_REVOKED", "REPLACED", "HOST_SLEEP", "NETWORK_CHANGED",
            // P32: página do receptor desatualizada.
            "RECEIVER_OUTDATED",
        ]
        #expect(Set(SignalReason.allCases.map(\.rawValue)) == poc)
    }

    @Test func statsSampleHasExactShape() {
        let sample = #"{"timestampMs":1,"videoWidth":1024,"videoHeight":768,"framesDecoded":null,"framesDropped":null,"bytesReceived":10,"packetsLost":0,"fps":29.5,"currentTime":1.5,"codec":"video/H264","iceState":"connected"}"#
        #expect(code(SignalProtocol.parse(msg("stats", #""sessionId":"\#(sid)","sample":\#(sample)"#))) == nil)
        let extra = sample.dropLast() + #","x":1}"#
        #expect(code(SignalProtocol.parse(msg("stats", #""sessionId":"\#(sid)","sample":\#(extra)"#))) == .badMessage)
        #expect(code(SignalProtocol.parse(msg("stats", #""sessionId":"\#(sid)","sample":{}"#))) == .badMessage)
    }
}

@Suite struct ProtocolLimitsTests {
    @Test func a08_payloadAbove128KiBIsRejectedBeforeParsing() {
        let huge = msg("answer", #""sessionId":"\#(sid)","sdp":"\#(String(repeating: "a", count: ProtocolLimits.maxMessageBytes))""#)
        #expect(huge.utf8.count > ProtocolLimits.maxMessageBytes)
        #expect(code(SignalProtocol.parse(huge)) == .badMessage)
    }

    @Test func a08_limitIsInBytesNotCharacters() {
        // 'é' tem 2 bytes em UTF-8: 70000 caracteres passam de 128 KiB em bytes, mas não em caracteres.
        let ua = String(repeating: "é", count: 70_000)
        let raw = pairRequest(capabilities: caps(userAgent: ua))
        #expect(raw.count < ProtocolLimits.maxMessageBytes && raw.utf8.count > ProtocolLimits.maxMessageBytes)
        #expect(code(SignalProtocol.parse(raw)) == .badMessage)
    }

    @Test func a08_tenMessagesPerSecondSlidingWindow() {
        var rl = MessageRateLimiter(limit: 10, windowMs: 1000)
        for i in 0..<10 {
            let allowed = rl.allow(now: 0)
            #expect(allowed, "msg \(i)")
        }
        let eleventh = rl.allow(now: 0)
        #expect(!eleventh, "11ª no mesmo segundo deve ser negada")
        let afterWindow = rl.allow(now: 1001)
        #expect(afterWindow, "janela móvel libera após 1 s")
    }

    @Test func a08_statsAcceptedAtMostEvery5Seconds() {
        var g = StatsGate(intervalMs: ProtocolLimits.statsIntervalMs)
        let first = g.allow(now: 0)
        let tooSoon = g.allow(now: 4999)
        let onTime = g.allow(now: 5000)
        #expect(first && !tooSoon && onTime)
    }

    @Test func a07_helloExpiresOnlyWithoutHello() {
        #expect(!SignalProtocol.helloExpired(openedAt: 0, now: 4999, helloReceived: false))
        #expect(SignalProtocol.helloExpired(openedAt: 0, now: 5000, helloReceived: false))
        #expect(!SignalProtocol.helloExpired(openedAt: 0, now: 9000, helloReceived: true))
    }
}

@Suite struct SignalOrderTests {
    func ctx(
        _ phase: SessionPhase = .negotiating, session: String? = sid, offerSent: Bool = false,
        receiverReady: Bool = false, answered: Bool = false, stopped: [String] = []
    ) -> OrderContext {
        OrderContext(
            phase: phase, sessionId: session, offerSent: offerSent, receiverReady: receiverReady,
            answered: answered, stoppedSessions: stopped)
    }

    @Test func a02_answerBeforeOfferIsRejected() {
        let r = SignalProtocol.checkOrder(ctx(receiverReady: true), .answer(sessionId: sid, sdp: synthSDP))
        #expect(r == .failure(.badMessage))
    }

    @Test func a02_playingWithoutSessionIsRejected() {
        let r = SignalProtocol.checkOrder(ctx(.sourceReady, session: nil), .playing(sessionId: sid, width: 1024, height: 768))
        #expect(r == .failure(.authFailed))
    }

    @Test func a02_validSequenceReadyAnswerPlaying() {
        #expect(SignalProtocol.checkOrder(ctx(), .receiverReady(sessionId: sid)) == .success(.proceed))
        let afterOffer = ctx(offerSent: true, receiverReady: true)
        #expect(SignalProtocol.checkOrder(afterOffer, .answer(sessionId: sid, sdp: synthSDP)) == .success(.proceed))
        let afterAnswer = ctx(offerSent: true, receiverReady: true, answered: true)
        #expect(SignalProtocol.checkOrder(afterAnswer, .playing(sessionId: sid, width: 1024, height: 768)) == .success(.proceed))
    }

    @Test func a02_secondAnswerAndDuplicateReceiverReadyAreRejected() {
        let answered = ctx(offerSent: true, receiverReady: true, answered: true)
        #expect(SignalProtocol.checkOrder(answered, .answer(sessionId: sid, sdp: synthSDP)) == .failure(.badMessage))
        let ready = ctx(receiverReady: true)
        #expect(SignalProtocol.checkOrder(ready, .receiverReady(sessionId: sid)) == .failure(.badMessage))
    }

    @Test func a02_messageForAnotherSessionIsAuthFailed() {
        let other = String(repeating: "f", count: 32)
        #expect(SignalProtocol.checkOrder(ctx(), .receiverReady(sessionId: other)) == .failure(.authFailed))
        #expect(SignalProtocol.checkOrder(ctx(), .stop(sessionId: other, reason: .userStop)) == .failure(.authFailed))
    }

    @Test func a02_duplicateStopIsIdempotentAndDoesNotReopen() {
        let ended = ctx(.idle, session: nil, stopped: [sid])
        #expect(SignalProtocol.checkOrder(ended, .stop(sessionId: sid, reason: .userStop)) == .success(.idempotent))
        #expect(SignalProtocol.checkOrder(ended, .receiverReady(sessionId: sid)) == .failure(.authFailed))
    }

    @Test func statsOnlyWhileStreaming() {
        let sample = StatsSample.synthetic
        #expect(SignalProtocol.checkOrder(ctx(), .stats(sessionId: sid, sample: sample)) == .failure(.badMessage))
        #expect(SignalProtocol.checkOrder(ctx(.streaming, answered: true), .stats(sessionId: sid, sample: sample)) == .success(.proceed))
    }

    @Test func pairRequestIsNeverInOrderForASession() {
        let m = SignalMessage.pairRequest(pin: "123456", capabilities: .synthetic, remember: false)
        #expect(SignalProtocol.checkOrder(ctx(), m) == .failure(.badMessage))
    }
}

@Suite struct SignalOutboundTests {
    func object(_ s: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
    }

    @Test func shapesMatchWhatTheEmbeddedReceiverExpects() throws {
        let p = try object(SignalOutbound.pairPending())
        #expect(p["v"] as? Int == 1 && p["type"] as? String == "pair-pending" && p.count == 2)

        let paired = try object(SignalOutbound.paired(sessionId: sid))
        #expect(paired["type"] as? String == "paired" && paired["sessionId"] as? String == sid && paired.count == 3)

        let err = try object(SignalOutbound.error(.authFailed))
        #expect(err["type"] as? String == "error" && err["code"] as? String == "AUTH_FAILED")
        #expect((err["message"] as? String)?.isEmpty == false && (err["message"] as? String)!.count <= 200)

        let stop = try object(SignalOutbound.stop(sessionId: sid, reason: .userStop))
        #expect(stop["type"] as? String == "stop" && stop["reason"] as? String == "USER_STOP")
    }

    @Test func publicMessagesNeverEchoSecrets() {
        for r in SignalReason.allCases { #expect(SignalOutbound.publicMessage(r).count <= 200) }
    }
}

extension ReceiverCapabilities {
    static let synthetic = ReceiverCapabilities(
        userAgent: "SYNTHETIC-UA", secureContext: true, rtcPeerConnection: true, mediaStream: true,
        videoSrcObject: true, promises: true, getStats: true)
}

extension StatsSample {
    static let synthetic = StatsSample(
        timestampMs: 1, videoWidth: 1024, videoHeight: 768, framesDecoded: nil, framesDropped: nil,
        bytesReceived: 10, packetsLost: 0, fps: 29.5, currentTime: 1.5, codec: "video/H264", iceState: "connected")
}
