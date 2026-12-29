import Foundation
import Testing
@testable import MonitorCore

// Touch control.
final class InputProbe: @unchecked Sendable {
    var got: [RemoteInput] = []
    var discards = 0
    var available = true
    var logs: [SessionLogEvent] = []
}

@Suite struct RemoteInputTests {
    private func input(_ kind: String, x: String = "0.5", y: String = "0.5", dx: String = "0", dy: String = "0", sid: String = MediaFixture.sid) -> String {
        msg("input", #""sessionId":"\#(sid)","kind":"\#(kind)","x":\#(x),"y":\#(y),"dx":\#(dx),"dy":\#(dy)"#)
    }

    private func controller(_ probe: InputProbe, clock: Clock, devices: DeviceRegistry = DeviceRegistry()) -> SessionController {
        SessionController(
            pairing: Pairing(now: { clock.ms }, randomPIN: { 123_456 }, randomSessionID: { MediaFixture.sid }),
            devices: devices, now: { clock.ms },
            onInput: { probe.got.append($0) }, inputAvailable: { probe.available },
            onInputDiscarded: { probe.discards += 1 }, log: { probe.logs.append($0) })
    }

    private func play(_ c: SessionController, _ conn: FakeConnection) throws {
        let sid = MediaFixture.sid
        c.onText(msg("receiver-ready", #""sessionId":"\#(sid)""#), from: conn)
        try c.sendOffer(sessionID: sid, sdp: SDPFixture.offer()).get()
        c.onText(msg("answer", #""sessionId":"\#(sid)","sdp":\#(jsonString(SDPFixture.answer([SDPFixture.cb])))"#), from: conn)
        c.onText(msg("playing", #""sessionId":"\#(sid)","width":1024,"height":768"#), from: conn)
        #expect(c.publicState().phase == .streaming)
    }

    /// Streaming session of a freshly remembered device (or, with `remember: false`, of no device at all).
    private func streaming(
        enabled: Bool, remember: Bool = true, available: Bool = true
    ) throws -> (SessionController, FakeConnection, Clock, InputProbe) {
        let clock = Clock(), probe = InputProbe(), conn = FakeConnection("a")
        probe.available = available
        let c = controller(probe, clock: clock)
        _ = c.sourceReady(SessionFixture.source)
        conn.onClose = { [c, conn] in c.onClose(conn) }
        c.onOpen(conn)
        c.onText(msg("pair-request", #""pin":"123456","capabilities":\#(caps()),"remember":\#(remember)"#), from: conn)
        try c.approve().get()
        if enabled, let id = c.deviceList().first?.deviceId { #expect(c.setTouchControl(deviceId: id, allowed: true)) }
        try play(c, conn)
        clock.advance(2_000)
        return (c, conn, clock, probe)
    }
    private func deviceId(_ c: SessionController) throws -> String { try #require(c.deviceList().first).deviceId }
    private func states(_ conn: FakeConnection) -> [Bool] {
        conn.sent.filter { $0["type"] as? String == "input-state" }.compactMap { $0["enabled"] as? Bool }
    }

    @Test func offByDefaultInputIsDroppedAndTheSessionSurvives() throws {
        let (c, conn, _, probe) = try streaming(enabled: false)
        c.onText(input("tap"), from: conn)
        #expect(probe.got.isEmpty && conn.closed == nil && states(conn).isEmpty)
        #expect(c.deviceList().first?.allowsTouch == false)
    }

    @Test func enabledInputReachesTheHookAndTheReceiverIsToldEachChange() throws {
        let (c, conn, _, probe) = try streaming(enabled: true)
        c.onText(input("tap", x: "0.25", y: "1"), from: conn)
        c.onText(input("scroll", dy: "-12.5"), from: conn)
        #expect(probe.got == [.tap(x: 0.25, y: 1), .scroll(x: 0.5, y: 0.5, dx: 0, dy: -12.5)])
        #expect(c.setTouchControl(deviceId: try deviceId(c), allowed: false))
        c.onText(input("tap"), from: conn)
        #expect(probe.got.count == 2 && states(conn) == [true, false] && conn.closed == nil)
        #expect(probe.discards == 1)
    }

    @Test func aRightClickReachesTheHook() throws {
        let (c, conn, _, probe) = try streaming(enabled: true)
        c.onText(input("right-click", x: "0.25", y: "0.75"), from: conn)
        #expect(probe.got == [.rightClick(x: 0.25, y: 0.75)] && conn.closed == nil)
    }

    @Test func aRightClickWithSidewaysDeltaIsBadMessage() {
        #expect(failure(SignalProtocol.parse(input("right-click", dx: "1"))) == .badMessage)
    }

    @Test func turningOnDuringTheStreamTakesEffectAtOnce() throws {
        let (c, conn, _, probe) = try streaming(enabled: false)
        #expect(c.setTouchControl(deviceId: try deviceId(c), allowed: true))
        c.onText(input("tap"), from: conn)
        #expect(states(conn) == [true] && probe.got.count == 1)
    }

    @Test func aSessionWithoutARememberedDeviceNeverControls() throws {
        let (c, conn, _, probe) = try streaming(enabled: true, remember: false)
        c.onText(input("tap"), from: conn)
        #expect(probe.got.isEmpty && states(conn).isEmpty && conn.closed == nil)
        #expect(!c.setTouchControl(deviceId: "unknown", allowed: true))
    }

    @Test func forgettingTheDeviceEndsThePermission() throws {
        let (c, conn, _, probe) = try streaming(enabled: true)
        let id = try deviceId(c)
        #expect(c.revokeDevice(deviceId: id))
        c.onText(input("tap"), from: conn)
        #expect(probe.got.isEmpty && probe.discards >= 1 && !c.setTouchControl(deviceId: id, allowed: true))
    }

    @Test func withoutAccessibilityAtStreamStartTheReceiverIsNotTold() throws {
        let (c, conn, _, _) = try streaming(enabled: true, available: false)
        #expect(states(conn).isEmpty)
        #expect(c.deviceList().first?.allowsTouch == true)
    }

    @Test func logsHaveNoCoordinatesAndCountTheSessionGestures() throws {
        let (c, conn, _, probe) = try streaming(enabled: true)
        let id = try deviceId(c)
        c.onText(input("tap", x: "0.25", y: "0.75"), from: conn)
        c.onText(input("scroll", dy: "3"), from: conn)
        c.stopSession()
        #expect(!probe.logs.contains { $0.event == "input-tap" || $0.details["x"] != nil || $0.details["y"] != nil })
        #expect(probe.logs.last { $0.event == "stop" }?.details["gestures"] == "2")
        #expect(probe.logs.first { $0.event == "input-control" }?.details == ["deviceId": String(id.prefix(8)), "enabled": "true"])
        #expect(probe.discards == 1)
    }

    /// Permission belongs to the device: B connecting after A was allowed starts off, and A keeps its choice.
    @Test func anotherDeviceDoesNotInheritThePermission() throws {
        var registry = DeviceRegistry()
        let a = try registry.issue(label: "A", ip: "192.168.1.2").get()
        let b = try registry.issue(label: "B", ip: "192.168.1.3").get()
        let probe = InputProbe(), conn = FakeConnection("b")
        let c = controller(probe, clock: Clock(), devices: registry)
        #expect(c.setTouchControl(deviceId: a.deviceId, allowed: true))
        _ = c.sourceReady(SessionFixture.source)
        c.onOpen(conn)
        c.onText(msg("resume", #""deviceId":"\#(b.deviceId)","token":"\#(b.token.reveal())","capabilities":\#(caps())"#), from: conn)
        try play(c, conn)
        c.onText(input("tap"), from: conn)
        #expect(probe.got.isEmpty && states(conn).isEmpty)
        #expect(c.deviceList().map(\.allowsTouch) == [true, false])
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

    @Test(arguments: [("tap", "1.01", "0"), ("tap", "-0.1", "0"), ("tap", "0.5", "3"), ("scroll", "0.5", "2001"), ("drag", "0.5", "0"),
        ("right-click", "1.01", "0"), ("right-click", "0.5", "3")])
    func outOfRangeOrUnknownIsBadMessage(kind: String, x: String, dy: String) {
        #expect(failure(SignalProtocol.parse(input(kind, x: x, dy: dy))) == .badMessage)
    }

    /// Bug Hunter: the input shortcut must not exempt a device without permission from the signaling limit
    /// (1.1.2 closed any socket above 10 messages/s).
    @Test func aDeviceWithoutPermissionCannotFloodPastTheSignalingLimit() throws {
        let (c, conn, _, probe) = try streaming(enabled: false)
        for _ in 0..<1_000 { c.onText(input("tap"), from: conn) }
        #expect(probe.got.isEmpty)
        #expect(conn.closed != nil)
    }

    @Test func gesturesInFlightAfterTurningOffNeverEndTheSession() throws {
        let (c, conn, _, probe) = try streaming(enabled: true)
        #expect(c.setTouchControl(deviceId: try deviceId(c), allowed: false))
        for _ in 0..<200 { c.onText(input("scroll", dy: "1"), from: conn) }
        #expect(probe.got.isEmpty && conn.closed == nil)
    }

    /// Sentinel C3: neither a revoked nor an allowed device may flood without a ceiling.
    @Test(arguments: [true, false])
    func aFloodEndsTheSession(stillAllowed: Bool) throws {
        let (c, conn, _, probe) = try streaming(enabled: true)
        if !stillAllowed { #expect(c.setTouchControl(deviceId: try deviceId(c), allowed: false)) }
        for _ in 0..<RemoteInput.floodPerSecond { c.onText(input("scroll", dy: "1"), from: conn) }
        #expect(conn.closed == nil)
        c.onText(input("scroll", dy: "1"), from: conn)
        #expect(conn.closed != nil && conn.lastCode == "RATE_LIMITED")
        #expect(probe.got.count == (stillAllowed ? RemoteInput.ratePerSecond : 0))
    }

    /// Nothing legitimate sends input before `playing`, permitted device or not.
    @Test(arguments: [true, false])
    func aNegotiatingSessionCannotFloodPastTheSignalingLimit(allowed: Bool) throws {
        let clock = Clock(), probe = InputProbe(), conn = FakeConnection("a")
        let c = controller(probe, clock: clock)
        _ = c.sourceReady(SessionFixture.source)
        conn.onClose = { [c, conn] in c.onClose(conn) }
        c.onOpen(conn)
        c.onText(msg("pair-request", #""pin":"123456","capabilities":\#(caps()),"remember":true"#), from: conn)
        try c.approve().get()
        if allowed { #expect(c.setTouchControl(deviceId: try deviceId(c), allowed: true)) }
        for _ in 0..<50 { c.onText(input("tap"), from: conn) }
        #expect(probe.got.isEmpty && conn.closed != nil)
    }

    @Test func removedAccessibilityIsReportedOnceAndNothingIsInjected() throws {
        let (c, conn, _, probe) = try streaming(enabled: true)
        probe.available = false
        c.onText(input("tap"), from: conn)
        c.onText(input("scroll", dy: "3"), from: conn)
        #expect(probe.got.isEmpty && states(conn) == [true, false] && conn.closed == nil)
        // Granting it again mid-session still needs the menu (or a reconnection).
        probe.available = true
        c.onText(input("tap"), from: conn)
        #expect(probe.got.isEmpty && states(conn) == [true, false])
        let id = try deviceId(c)
        #expect(c.setTouchControl(deviceId: id, allowed: false))
        #expect(c.setTouchControl(deviceId: id, allowed: true))
        c.onText(input("tap"), from: conn)
        #expect(probe.got == [.tap(x: 0.5, y: 0.5)])
    }

    @Test func pointsStayInsideTheDisplay() {
        let d = DisplayRect(x: -1024, y: 100, width: 1024, height: 768)
        #expect(RemoteInput.point(x: 0, y: 0, in: d) == (-1024, 100))
        #expect(RemoteInput.point(x: 1, y: 1, in: d) == (-1, 867))
    }
}
