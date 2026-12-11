import Foundation
import Testing
@testable import MonitorCore

// P22: remembered-device messages (plan §3.3, §3.7). Fixtures are synthetic.

private let devId = "0123456789abcdef0123456789abcdef"
private let tok43 = String(repeating: "Ab-_09xyZ", count: 4) + "Abcdefg"  // 36 + 7 = 43 chars

private func q(_ s: String) -> String { "\"" + s + "\"" }

private func resumeMsg(
    deviceId: String? = nil, token: String? = nil, capabilities: String = caps(), extra: String = ""
) -> String {
    msg(
        "resume",
        #""deviceId":\#(deviceId ?? q(devId)),"token":\#(token ?? q(tok43)),"capabilities":\#(capabilities)\#(extra)"#)
}

@Suite struct RememberedDeviceProtocolTests {
    @Test func pairRequestRememberIsOptionalAndBoolean() throws {
        let plain = try SignalProtocol.parse(pairRequest()).get()
        guard case .pairRequest(_, _, let r0) = plain else { Issue.record("wrong type"); return }
        #expect(r0 == false)
        let yes = try SignalProtocol.parse(
            msg("pair-request", #""pin":"000000","capabilities":\#(caps()),"remember":true"#)
        ).get()
        guard case .pairRequest(_, _, let r1) = yes else { Issue.record("wrong type"); return }
        #expect(r1 == true)
        for bad in ["\"true\"", "1", "null", "[]", "{}"] {
            let raw = msg("pair-request", #""pin":"000000","capabilities":\#(caps()),"remember":\#(bad)"#)
            #expect(code(SignalProtocol.parse(raw)) == .badMessage)
        }
    }

    @Test func resumeParsesWithExactShape() throws {
        let m = try SignalProtocol.parse(resumeMsg()).get()
        guard case .resume(let d, let t, let c) = m else { Issue.record("wrong type"); return }
        #expect(d == devId && t == tok43 && c.userAgent == "SYNTHETIC-UA")
        #expect(m.sessionId == nil)
    }

    @Test func resumeRejectsHostileFields() {
        let hostile: [String] = [
            resumeMsg(extra: #","remember":true"#),
            resumeMsg(deviceId: q(devId.uppercased())),
            resumeMsg(deviceId: q(String(devId.dropLast()))),
            resumeMsg(deviceId: q(devId + "0")),
            resumeMsg(deviceId: "123"),
            resumeMsg(deviceId: "null"),
            resumeMsg(token: q(String(tok43.dropLast()))),
            resumeMsg(token: q(tok43 + "A")),
            resumeMsg(token: q(String(tok43.dropLast()) + "=")),
            resumeMsg(token: q(String(tok43.dropLast()) + "+")),
            resumeMsg(token: q(String(repeating: "A", count: 100_000))),
            resumeMsg(token: q("")),
            resumeMsg(token: "42"),
            resumeMsg(capabilities: caps(extra: #","hack":1"#)),
            resumeMsg(capabilities: "null"),
            msg("resume", #""deviceId":"\#(devId)","token":"\#(tok43)""#),
            msg("resume", #""token":"\#(tok43)","capabilities":\#(caps())"#),
            msg("resume", #""deviceId":"\#(devId)","capabilities":\#(caps())"#),
            resumeMsg().replacingOccurrences(of: "\"v\":1", with: "\"v\":2"),
        ]
        for raw in hostile { #expect(code(SignalProtocol.parse(raw)) == .badMessage) }
    }

    @Test func oversizedResumeIsBadMessage() {
        let ua = String(repeating: "x", count: ProtocolLimits.maxMessageBytes)
        #expect(code(SignalProtocol.parse(resumeMsg(capabilities: caps(userAgent: ua)))) == .badMessage)
    }

    @Test func resumeIsNeverInOrderForASession() {
        let m = SignalMessage.resume(deviceId: devId, token: tok43, capabilities: .synthetic)
        let ctx = OrderContext(phase: .negotiating, sessionId: sid)
        #expect(SignalProtocol.checkOrder(ctx, m) == .failure(.badMessage))
    }

    @Test func credentialOutboundHasExactShape() throws {
        let raw = SignalOutbound.credential(deviceId: devId, token: tok43)
        let o = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]
        #expect(o?["v"] as? Int == 1 && o?["type"] as? String == "credential")
        #expect(o?["deviceId"] as? String == devId && o?["token"] as? String == tok43)
        #expect(o?.count == 4)
    }

    @Test func newReasonsHaveFixedPublicMessagesAndAreValidStopReasons() throws {
        for r in [SignalReason.deviceUnknown, .deviceRevoked, .replaced, .hostSleep, .networkChanged] {
            #expect(SignalOutbound.publicMessage(r) != SignalOutbound.publicMessage(.internalError))
            let e = try JSONSerialization.jsonObject(with: Data(SignalOutbound.error(r).utf8)) as? [String: Any]
            #expect(e?["code"] as? String == r.rawValue)
            let stop = msg("stop", #""sessionId":"\#(sid)","reason":"\#(r.rawValue)""#)
            #expect(try SignalProtocol.parse(stop).get() == .stop(sessionId: sid, reason: r))
        }
    }
}
