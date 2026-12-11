import Foundation
import Testing
@testable import MonitorCore

// P23: resume without approval, credential after Approve, shared failure limiter, revocation,
// BUSY only for authenticated clients (R-C B5). All fixtures are synthetic.

final class DevicesBox: @unchecked Sendable {
    var saved: [DeviceRegistry] = []
}

struct ResumeFixture {
    let box = DevicesBox()
    let controller: SessionController
    let credential: DeviceCredential

    init(registry seed: DeviceRegistry? = nil) {
        let clock = Clock(), log = LogSink(), box = self.box
        var reg = seed ?? DeviceRegistry(randomBytes: { n in (0..<n).map { UInt8($0 &+ 7) } })
        let cred = (try? reg.issue(label: "iPad", ip: "192.0.2.10").get())!
        credential = cred
        let pairing = Pairing(now: { clock.ms }, randomPIN: { 123_456 }, randomSessionID: { String(repeating: "c", count: 32) })
        controller = SessionController(
            pairing: pairing, devices: reg, now: { clock.ms }, negotiationTimeoutMs: 20_000,
            log: { log.events.append($0) }, onDevicesChanged: { box.saved.append($0) })
        self.log = log
        self.clock = clock
    }
    let log: LogSink
    let clock: Clock

    func connect(_ id: String, ip: String = "192.0.2.20") -> FakeConnection {
        let c = FakeConnection(id, ip: ip)
        c.onClose = { [controller] in controller.onClose(c) }
        controller.onOpen(c)
        return c
    }

    func resume(_ id: String? = nil, token: String? = nil, ua: String = "SYNTHETIC-UA") -> String {
        msg("resume", #""deviceId":"\#(id ?? credential.deviceId)","token":"\#(token ?? credential.token.reveal())","capabilities":\#(caps(userAgent: ua))"#)
    }

    func ready() { _ = controller.sourceReady(SessionFixture.source) }
}

@Suite struct SessionResumeTests {
    @Test func validResumeGoesStraightToPairedWithoutApproval() {
        let r = ResumeFixture(); r.ready()
        let c = r.connect("a")
        r.controller.onText(r.resume(), from: c)
        #expect(c.lastType == "paired")
        #expect(c.authMarked && c.helloMarked)
        #expect(r.controller.publicState().phase == .negotiating)
        #expect(r.controller.publicState().paired)
        #expect(r.controller.publicState().pending == nil)
        #expect(r.box.saved.last?.list.first?.lastIP == "192.0.2.20")
    }

    @Test func resumeSessionAcceptsMediaMessages() {
        let r = ResumeFixture(); r.ready()
        let c = r.connect("a")
        r.controller.onText(r.resume(), from: c)
        let sid = c.last?["sessionId"] as? String ?? ""
        r.controller.onText(msg("receiver-ready", #""sessionId":"\#(sid)""#), from: c)
        #expect(c.closed == nil)
    }

    @Test func wrongTokenIsAuthFailedAndClosed() {
        let r = ResumeFixture(); r.ready()
        let c = r.connect("a")
        r.controller.onText(r.resume(token: String(repeating: "A", count: 43)), from: c)
        #expect(c.lastCode == "AUTH_FAILED" && c.closed == .policyViolation)
        #expect(r.controller.publicState().phase == .sourceReady)
    }

    @Test func unknownDeviceIsDeviceUnknown() {
        let r = ResumeFixture(); r.ready()
        let c = r.connect("a")
        r.controller.onText(r.resume(String(repeating: "0", count: 32)), from: c)
        #expect(c.lastCode == "DEVICE_UNKNOWN" && c.closed == .policyViolation)
    }

    @Test func resumeFailuresShareTheIPLimiterWithThePin() {
        let r = ResumeFixture(); r.ready()
        var last: String?
        for i in 0..<5 {
            let c = r.connect("f\(i)")
            r.controller.onText(r.resume(token: String(repeating: "B", count: 43)), from: c)
            last = c.lastCode
        }
        #expect(last == "RATE_LIMITED")
        // Even the valid credential is refused while the block lasts.
        let ok = r.connect("ok")
        r.controller.onText(r.resume(), from: ok)
        #expect(ok.lastCode == "RATE_LIMITED")
    }

    @Test func resumeWhileSessionActiveIsBusyOnlyForAuthenticated() {
        let r = ResumeFixture(); r.ready()
        let a = r.connect("a")
        r.controller.onText(r.resume(), from: a)
        // Same-device resume replaces the session (P24); BUSY for other devices is in SessionTakeoverTests.
        // An unauthenticated client learns nothing about the busy state.
        let evil = r.connect("e")
        r.controller.onText(r.resume(token: String(repeating: "C", count: 43)), from: evil)
        #expect(evil.lastCode == "AUTH_FAILED")
        let evilPin = r.connect("p")
        r.controller.onText(pairRequest(pin: "\"000000\""), from: evilPin)
        #expect(evilPin.lastCode == "AUTH_FAILED")
    }

    @Test func wrongPinWhilePendingIsAuthFailedNotBusy() {
        let f = SessionFixture(); f.ready()
        let a = f.connect("a")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        let b = f.connect("b")
        f.controller.onText(pairRequest(pin: "\"000000\""), from: b)
        #expect(b.lastCode == "AUTH_FAILED")
        let c = f.connect("c")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: c)
        #expect(c.lastCode == "BUSY")
    }

    @Test func resumeWithoutSourceIsBusyAfterAuthentication() {
        let r = ResumeFixture()
        let c = r.connect("a")
        r.controller.onText(r.resume(), from: c)
        #expect(c.lastCode == "BUSY")
    }

    @Test func revokingTheActiveDeviceStopsTheSession() {
        let r = ResumeFixture(); r.ready()
        let c = r.connect("a")
        r.controller.onText(r.resume(), from: c)
        #expect(r.controller.revokeDevice(deviceId: r.credential.deviceId))
        #expect(c.lastType == "stop" && c.last?["reason"] as? String == "DEVICE_REVOKED")
        #expect(c.closed == .normal)
        #expect(r.controller.publicState().phase == .stopping)
        #expect(r.controller.deviceList().isEmpty)
        #expect(r.box.saved.last?.list.isEmpty == true)
        // Later resume with the old credential is unknown.
        r.controller.confirmStopped()
        let d = r.connect("d")
        r.controller.onText(r.resume(), from: d)
        #expect(d.lastCode == "DEVICE_UNKNOWN")
    }

    @Test func revokingUnknownDeviceIsFalse() {
        let r = ResumeFixture()
        #expect(!r.controller.revokeDevice(deviceId: String(repeating: "9", count: 32)))
    }
}

@Suite struct SessionCredentialTests {
    private func pairRemember(_ c: SessionController, _ conn: FakeConnection, remember: Bool, ua: String = "SYNTHETIC-UA") {
        let fields = #""pin":"123456","capabilities":\#(caps(userAgent: ua))\#(remember ? #","remember":true"# : "")"#
        c.onText(msg("pair-request", fields), from: conn)
    }

    @Test func credentialFollowsPairedAfterApproveWhenRemember() throws {
        let box = DevicesBox()
        let clock = Clock()
        let pairing = Pairing(now: { clock.ms }, randomPIN: { 123_456 })
        let c = SessionController(pairing: pairing, now: { clock.ms }, onDevicesChanged: { box.saved.append($0) })
        _ = c.sourceReady(SessionFixture.source)
        let conn = FakeConnection("a", ip: "192.0.2.30")
        c.onOpen(conn)
        pairRemember(c, conn, remember: true, ua: "Mozilla/5.0 (iPad; CPU OS 12_5_8 like Mac OS X)")
        #expect(conn.lastType == "pair-pending")
        _ = c.approve()
        let types = conn.sent.compactMap { $0["type"] as? String }
        #expect(types == ["pair-pending", "paired", "credential"])
        let cred = try #require(conn.last)
        let deviceId = try #require(cred["deviceId"] as? String)
        #expect(deviceId.count == 32 && (cred["token"] as? String)?.count == 43)
        let rec = try #require(c.deviceList().first)
        #expect(rec.deviceId == deviceId && rec.label == "iPad · iOS 12.5.8" && rec.lastIP == "192.0.2.30")
        #expect(box.saved.count == 1)
    }

    @Test func noCredentialWithoutRemember() {
        let f = SessionFixture(); f.ready()
        let conn = f.connect("a")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: conn)
        _ = f.controller.approve()
        #expect(conn.sent.compactMap { $0["type"] as? String } == ["pair-pending", "paired"])
        #expect(f.controller.deviceList().isEmpty)
    }

    @Test func registryFullStillPairsButWithoutCredential() {
        let clock = Clock()
        let reg = DeviceRegistry(maxDevices: 0)  // limit 0: issue always fails
        let c = SessionController(
            pairing: Pairing(now: { clock.ms }, randomPIN: { 123_456 }), devices: reg, now: { clock.ms })
        _ = c.sourceReady(SessionFixture.source)
        let conn = FakeConnection("a"); c.onOpen(conn)
        pairRemember(c, conn, remember: true)
        _ = c.approve()
        #expect(conn.sent.compactMap { $0["type"] as? String } == ["pair-pending", "paired"])
        // F-RM4/S2: the iPad is told explicitly that it will not be remembered.
        #expect(conn.sent.first { $0["type"] as? String == "paired" }?["rememberLimit"] as? Bool == true)
    }

    @Test func pairedHasNoRememberLimitWhenTheCredentialIsIssuedOrNotRequested() {
        for remember in [true, false] {
            let clock = Clock()
            let c = SessionController(pairing: Pairing(now: { clock.ms }, randomPIN: { 123_456 }), now: { clock.ms })
            _ = c.sourceReady(SessionFixture.source)
            let conn = FakeConnection("a"); c.onOpen(conn)
            pairRemember(c, conn, remember: remember)
            _ = c.approve()
            #expect(conn.sent.first { $0["type"] as? String == "paired" }?["rememberLimit"] == nil)
        }
    }

    @Test func tokenNeverReachesLogsOrPublicState() throws {
        let clock = Clock(), log = LogSink(), changes = SessionFixture.ChangeSink()
        let c = SessionController(
            pairing: Pairing(now: { clock.ms }, randomPIN: { 123_456 }), now: { clock.ms },
            log: { log.events.append($0) }, onChange: { changes.states.append($0) })
        _ = c.sourceReady(SessionFixture.source)
        let conn = FakeConnection("a"); c.onOpen(conn)
        pairRemember(c, conn, remember: true)
        _ = c.approve()
        let token = try #require(conn.last?["token"] as? String)
        let deviceId = try #require(conn.last?["deviceId"] as? String)
        c.stopSession()
        // Reconnect with a wrong token and then the right one: neither may be logged.
        c.confirmStopped()
        _ = c.sourceReady(SessionFixture.source)
        let bad = FakeConnection("b"); c.onOpen(bad)
        let wrong = String(repeating: "Z", count: 43)
        c.onText(msg("resume", #""deviceId":"\#(deviceId)","token":"\#(wrong)","capabilities":\#(caps())"#), from: bad)
        let good = FakeConnection("g"); c.onOpen(good)
        c.onText(msg("resume", #""deviceId":"\#(deviceId)","token":"\#(token)","capabilities":\#(caps())"#), from: good)
        #expect(good.lastType == "paired")
        #expect(!log.lines.contains(token) && !log.lines.contains(wrong))
        #expect(!String(describing: changes.states).contains(token))
        #expect(!String(reflecting: c.deviceList()).contains(token))
        #expect(!(bad.sent.description).contains(token))
    }

    @Test func deviceLabelFallsBackToGenericText() {
        #expect(SessionController.deviceLabel(userAgent: "curl/8") == DeviceRegistry.fallbackLabel)
        #expect(SessionController.deviceLabel(userAgent: "") == DeviceRegistry.fallbackLabel)
    }
}
