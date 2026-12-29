import Foundation
import Testing
@testable import MonitorCore

// SPIKE: touch control.
final class InputProbe: @unchecked Sendable { var got: [RemoteInput] = [] }

@Suite struct RemoteInputTests {
    private func input(_ kind: String, x: String = "0.5", y: String = "0.5", dx: String = "0", dy: String = "0", sid: String = MediaFixture.sid) -> String {
        msg("input", #""sessionId":"\#(sid)","kind":"\#(kind)","x":\#(x),"y":\#(y),"dx":\#(dx),"dy":\#(dy)"#)
    }

    /// Streaming session with an input probe.
    private func streaming(enabled: Bool) throws -> (SessionController, FakeConnection, Clock, InputProbe) {
        let clock = Clock(), probe = InputProbe(), conn = FakeConnection("a"), sid = MediaFixture.sid
        let c = SessionController(
            pairing: Pairing(now: { clock.ms }, randomPIN: { 123_456 }, randomSessionID: { sid }), now: { clock.ms },
            onInput: { probe.got.append($0) })
        _ = c.sourceReady(SessionFixture.source)
        conn.onClose = { [c, conn] in c.onClose(conn) }
        c.onOpen(conn)
        c.onText(pairRequest(pin: "\"123456\""), from: conn)
        try c.approve().get()
        c.setInputEnabled(enabled)
        c.onText(msg("receiver-ready", #""sessionId":"\#(sid)""#), from: conn)
        try c.sendOffer(sessionID: sid, sdp: SDPFixture.offer()).get()
        c.onText(msg("answer", #""sessionId":"\#(sid)","sdp":\#(jsonString(SDPFixture.answer([SDPFixture.cb])))"#), from: conn)
        c.onText(msg("playing", #""sessionId":"\#(sid)","width":1024,"height":768"#), from: conn)
        #expect(c.publicState().phase == .streaming)
        clock.advance(2_000)
        return (c, conn, clock, probe)
    }
    private func states(_ conn: FakeConnection) -> [Bool] {
        conn.sent.filter { $0["type"] as? String == "input-state" }.compactMap { $0["enabled"] as? Bool }
    }

    @Test func offByDefaultInputIsDroppedAndTheSessionSurvives() throws {
        let (c, conn, _, probe) = try streaming(enabled: false)
        c.onText(input("tap"), from: conn)
        #expect(probe.got.isEmpty && conn.closed == nil && states(conn).isEmpty)
    }

    @Test func enabledInputReachesTheHookAndTheReceiverIsToldEachChange() throws {
        let (c, conn, _, probe) = try streaming(enabled: true)
        c.onText(input("tap", x: "0.25", y: "1"), from: conn)
        c.onText(input("scroll", dy: "-12.5"), from: conn)
        #expect(probe.got == [.tap(x: 0.25, y: 1), .scroll(x: 0.5, y: 0.5, dx: 0, dy: -12.5)])
        c.setInputEnabled(false)
        c.onText(input("tap"), from: conn)
        #expect(probe.got.count == 2 && states(conn) == [true, false] && conn.closed == nil)
    }

    @Test func aBurstIsCappedWithoutEndingTheSessionOrUsingTheSignalingBudget() throws {
        let (c, conn, clock, probe) = try streaming(enabled: true)
        for _ in 0..<200 { c.onText(input("scroll", dy: "1"), from: conn) }
        #expect(probe.got.count == RemoteInput.ratePerSecond && conn.closed == nil)
        c.onText(msg("stats", #""sessionId":"\#(MediaFixture.sid)","sample":\#(MediaFixture.sample)"#), from: conn)
        #expect(conn.closed == nil)
        clock.advance(1_001)
        c.onText(input("tap"), from: conn)
        #expect(probe.got.last == .tap(x: 0.5, y: 0.5))
    }

    @Test func anotherSessionIdOrAnUnpairedSocketNeverInjects() throws {
        let (c, conn, _, probe) = try streaming(enabled: true)
        c.onText(input("tap", sid: String(repeating: "d", count: 32)), from: conn)
        let stranger = FakeConnection("b")
        c.onOpen(stranger)
        c.onText(input("tap"), from: stranger)
        #expect(probe.got.isEmpty && stranger.closed != nil)
    }

    @Test(arguments: [("tap", "1.01", "0"), ("tap", "-0.1", "0"), ("tap", "0.5", "3"), ("scroll", "0.5", "2001"), ("drag", "0.5", "0")])
    func outOfRangeOrUnknownIsBadMessage(kind: String, x: String, dy: String) {
        #expect(failure(SignalProtocol.parse(input(kind, x: x, dy: dy))) == .badMessage)
    }

    @Test func pointsStayInsideTheDisplay() {
        let d = DisplayRect(x: -1024, y: 100, width: 1024, height: 768)
        #expect(RemoteInput.point(x: 0, y: 0, in: d) == (-1024, 100))
        #expect(RemoteInput.point(x: 1, y: 1, in: d) == (-1, 867))
    }
}
