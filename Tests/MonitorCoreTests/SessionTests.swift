import Foundation
import Testing
@testable import MonitorCore

// Porte de tests/session.test.cjs da POC (parte unitária, com conexão falsa e relógio injetado).
// Fora do S07, e portanto não portados: offer/answer/playing/stats com SDP (S08), hostSuspended
// e a integração HTTPS/WSS do JS (aqui coberta por Scripts/tests/test-pairing-live.sh).

final class FakeConnection: SessionConnection, @unchecked Sendable {
    let id: String
    let ip: String
    private(set) var sent: [[String: Any]] = []
    private(set) var closed: SessionClose?
    private(set) var helloMarked = false
    private(set) var authMarked = false
    var onClose: (() -> Void)?

    init(_ id: String, ip: String = "192.168.1.20") { self.id = id; self.ip = ip }

    func send(text: String) {
        if let o = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] { sent.append(o) }
    }
    func close(_ kind: SessionClose) {
        guard closed == nil else { return }
        closed = kind
        onClose?()
    }
    func markHello() { helloMarked = true }
    func markAuthenticated() { authMarked = true }

    var last: [String: Any]? { sent.last }
    var lastCode: String? { last?["code"] as? String }
    var lastType: String? { last?["type"] as? String }
}

final class LogSink: @unchecked Sendable {
    var events: [SessionLogEvent] = []
    var lines: String { events.map { String(decoding: $0.jsonLine(), as: UTF8.self) }.joined() }
}

struct SessionFixture {
    let clock = Clock()
    let controller: SessionController
    let log = LogSink()
    let changes = ChangeSink()

    final class ChangeSink: @unchecked Sendable { var states: [SessionPublicState] = [] }

    init(pin: Int = 123_456, negotiationTimeoutMs: Int? = nil, receiverVersion: String? = nil) {
        let clock = self.clock, log = self.log, changes = self.changes
        let pairing = Pairing(now: { clock.ms }, randomPIN: { pin }, randomSessionID: { String(repeating: "c", count: 32) })
        controller = SessionController(
            pairing: pairing, now: { clock.ms }, negotiationTimeoutMs: negotiationTimeoutMs,
            receiverVersion: receiverVersion,
            log: { log.events.append($0) }, onChange: { changes.states.append($0) })
    }

    static let source = SessionSource(kind: "pairing-only", width: 1024, height: 768)

    /// Conexão registrada no controlador; `close` da conexão dispara `onClose` como o servidor real.
    func connect(_ id: String, ip: String = "192.168.1.20") -> FakeConnection {
        let c = FakeConnection(id, ip: ip)
        c.onClose = { [controller] in controller.onClose(c) }
        controller.onOpen(c)
        return c
    }

    func ready() { _ = controller.sourceReady(Self.source) }
}

@Suite struct SessionPairingFlowTests {
    @Test func rightPinGivesPairPendingWithSanitizedPublicState() throws {
        let f = SessionFixture(); f.ready()
        let a = f.connect("s1")
        let ua = "Mozilla/5.0 (iPad; CPU OS 12_5_8)\u{07}<b>x</b>".padding(toLength: 150, withPad: "z", startingAt: 0)
        f.controller.onText(pairRequest(pin: "\"123456\"", capabilities: caps(userAgent: ua.replacingOccurrences(of: "\u{07}", with: "\\u0007"))), from: a)
        #expect(a.sent.count == 1 && a.lastType == "pair-pending")
        #expect(a.helloMarked)
        let st = f.controller.publicState()
        #expect(st.pending?.ip == "192.168.1.20")
        let uaOut = try #require(st.pending?.userAgent)
        #expect(uaOut.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value <= 0x7e } && !uaOut.contains("<") && uaOut.count <= 120)
        #expect(f.changes.states.count >= 1)
    }

    @Test func wrongPinGivesAuthFailedClosesAndNeverEchoesPin() {
        let f = SessionFixture(); f.ready()
        let a = f.connect("s1")
        f.controller.onText(pairRequest(pin: "\"000000\""), from: a)
        #expect(a.lastType == "error" && a.lastCode == "AUTH_FAILED")
        #expect((a.last?["message"] as? String)?.count ?? 999 <= 200)
        #expect(a.closed == .policyViolation)
        #expect(!(String(describing: a.sent)).contains("123456"))
    }

    @Test func fiveFailuresRateLimitAndEvenTheRightPinIsRefused() {
        let f = SessionFixture(); f.ready()
        var last: String?
        for i in 0..<5 {
            let c = f.connect("f\(i)")
            f.controller.onText(pairRequest(pin: "\"000000\""), from: c)
            last = c.lastCode
        }
        #expect(last == "RATE_LIMITED")
        let ok = f.connect("ok")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: ok)
        #expect(ok.lastCode == "RATE_LIMITED")
    }

    @Test func secondRequestWhilePendingGetsBusy() {
        let f = SessionFixture(); f.ready()
        let a = f.connect("a"), b = f.connect("b", ip: "192.168.1.21")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        f.controller.onText(pairRequest(pin: "\"123456\""), from: b)
        #expect(b.lastCode == "BUSY" && b.closed != nil)
        #expect(a.closed == nil)
    }

    @Test func approveSendsPairedOnlyToThatSocketConsumesPinAndMarksAuthenticated() throws {
        let f = SessionFixture(); f.ready()
        let a = f.connect("a")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        try f.controller.approve().get()
        #expect(a.lastType == "paired")
        #expect((a.last?["sessionId"] as? String)?.count == 32)
        #expect(a.authMarked)
        #expect(f.controller.publicState().pending == nil)
        #expect(f.controller.publicState().pin == nil)
        #expect(f.controller.publicState().paired)
        #expect(f.controller.publicState().phase == .negotiating)
        #expect(failure(f.controller.approve()) == .authFailed)
    }

    @Test func rejectSendsUserRejectedClosesAndNeedsNewPin() throws {
        let f = SessionFixture(); f.ready()
        let a = f.connect("a")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        try f.controller.reject().get()
        #expect(a.lastCode == "USER_REJECTED" && a.closed != nil)
        #expect(f.controller.publicState().pending == nil)
        let b = f.connect("b")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: b)
        #expect(b.lastCode == "AUTH_FAILED", "PIN antigo não vale após recusa")
        #expect(f.controller.publicState().phase == .sourceReady, "recusar mantém a fonte pronta")
        #expect((try? f.controller.renewPin().get()) != nil)
    }

    @Test func approveRejectWithoutPendingFailWithoutEffect() {
        let f = SessionFixture(); f.ready()
        #expect(failure(f.controller.approve()) == .authFailed)
        #expect(failure(f.controller.reject()) == .authFailed)
    }

    @Test func approvalTimeoutSendsTimeoutAndFreesSlot() {
        let f = SessionFixture(); f.ready()
        let a = f.connect("a")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        f.clock.advance(PairingSettings.default.approvalTimeoutMs + 1)
        f.controller.tick()
        #expect(a.lastCode == "TIMEOUT" && a.closed != nil)
        #expect(f.controller.publicState().pending == nil)
    }

    @Test func pendingSocketThatClosesFreesTheSlot() {
        let f = SessionFixture(); f.ready()
        let a = f.connect("a")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        f.controller.onClose(a)
        #expect(f.controller.publicState().pending == nil)
    }

    @Test func invalidMessagesAreBadMessageAndClose() {
        let bad = [
            "{", msg("offer", #""sessionId":"\#(String(repeating: "a", count: 32))","sdp":"x""#),
            pairRequest(capabilities: caps(extra: #","extra":1"#)), pairRequest(pin: "123456"),
        ]
        for raw in bad {
            let f = SessionFixture(); f.ready()
            let a = f.connect("a")
            f.controller.onText(raw, from: a)
            #expect(a.lastCode == "BAD_MESSAGE", "\(raw)")
            #expect(a.closed != nil)
        }
    }

    @Test func sessionMessageBeforePairingAuthenticatesNobody() {
        let f = SessionFixture(); f.ready()
        let a = f.connect("a")
        f.controller.onText(msg("stop", #""sessionId":"\#(String(repeating: "c", count: 32))","reason":"USER_STOP""#), from: a)
        #expect(a.lastCode == "AUTH_FAILED" && a.closed != nil)
    }

    @Test func messagesAfterTheSocketWasClosedAreIgnored() {
        let f = SessionFixture()
        let a = f.connect("a")
        f.controller.onText("{", from: a)
        f.controller.onText("{", from: a)
        #expect(a.sent.count == 1 && a.lastCode == "BAD_MESSAGE" && a.closed == .policyViolation)
    }

    @Test func repeatedPairRequestOnSamePendingSocketIsOutOfOrder() {
        let f = SessionFixture(); f.ready()
        let a = f.connect("a")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        #expect(a.lastCode == "BAD_MESSAGE" && a.closed != nil)
        #expect(f.controller.publicState().pending == nil, "fechar o socket libera o slot")
    }

    @Test func pairRequestWithoutSourceReadyIsRefused() {
        let f = SessionFixture()
        let a = f.connect("a")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        #expect(a.lastCode == "AUTH_FAILED" && a.closed != nil)
    }
}

@Suite struct SessionLifecycleTests {
    func paired(_ f: SessionFixture, ip: String = "192.168.1.20") throws -> (FakeConnection, String) {
        f.ready()
        let a = f.connect("a", ip: ip)
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        try f.controller.approve().get()
        return (a, try #require(a.last?["sessionId"] as? String))
    }

    @Test func stopFromOwnSocketEndsSessionIdempotentlyAndOtherSocketCannotStopIt() throws {
        let f = SessionFixture()
        let (a, sessionID) = try paired(f)
        let thief = f.connect("t", ip: "192.168.1.99")
        f.controller.onText(msg("stop", #""sessionId":"\#(sessionID)","reason":"USER_STOP""#), from: thief)
        #expect(thief.lastCode == "AUTH_FAILED")
        #expect(f.controller.publicState().paired, "sessão original intacta")

        f.controller.onText(msg("stop", #""sessionId":"\#(sessionID)","reason":"USER_STOP""#), from: a)
        #expect(!f.controller.publicState().paired)
        #expect(a.closed == .normal)
        f.controller.onText(msg("stop", #""sessionId":"\#(sessionID)","reason":"USER_STOP""#), from: a)   // não lança
        #expect(f.controller.publicState().phase == .stopping)
    }

    @Test func socketDropEndsSessionAndInvalidatesPin() throws {
        let f = SessionFixture()
        let (a, _) = try paired(f)
        f.controller.onClose(a)
        let st = f.controller.publicState()
        #expect(!st.paired && st.pin == nil)
        #expect(st.lastError?.code == .connectionLost)
        #expect(st.phase == .stopping)
    }

    @Test func receiverReadyIsAcceptedOnceAndOutOfOrderAnswerDropsTheSocket() throws {
        let f = SessionFixture()
        let (a, sessionID) = try paired(f)
        f.controller.onText(msg("receiver-ready", #""sessionId":"\#(sessionID)""#), from: a)
        #expect(a.closed == nil)
        f.controller.onText(msg("receiver-ready", #""sessionId":"\#(sessionID)""#), from: a)
        #expect(a.lastCode == "BAD_MESSAGE" && a.closed != nil)

        let f2 = SessionFixture()
        let (b, sid2) = try paired(f2)
        f2.controller.onText(msg("answer", #""sessionId":"\#(sid2)","sdp":"v=0""#), from: b)
        #expect(b.lastCode == "BAD_MESSAGE" && b.closed != nil)
    }

    @Test func s07KeepsTheSessionPairedWithoutNegotiationTimeoutByDefault() throws {
        let f = SessionFixture()
        _ = try paired(f)
        f.clock.advance(10 * 60_000)
        f.controller.tick()
        #expect(f.controller.publicState().phase == .negotiating)
        #expect(f.controller.publicState().paired)
    }

    @Test func negotiationTimeoutWhenConfigured() throws {
        let f = SessionFixture(negotiationTimeoutMs: 20_000)
        let (a, _) = try paired(f)
        f.clock.advance(20_001)
        f.controller.tick()
        #expect(f.controller.publicState().phase == .stopping)
        #expect(f.controller.publicState().lastError?.code == .timeout)
        #expect(a.sent.contains { ($0["type"] as? String) == "stop" && ($0["reason"] as? String) == "TIMEOUT" })
    }

    @Test func phasesWalkIdleSourceReadyNegotiatingStoppingIdle() throws {
        let f = SessionFixture()
        #expect(f.controller.publicState().phase == .idle)
        f.ready()
        #expect(f.controller.publicState().phase == .sourceReady)
        let a = f.connect("a")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        try f.controller.approve().get()
        #expect(f.controller.publicState().phase == .negotiating)
        f.controller.stopSession()
        #expect(f.controller.publicState().phase == .stopping)
        #expect(a.sent.contains { ($0["type"] as? String) == "stop" && ($0["reason"] as? String) == "USER_STOP" })
        #expect(a.closed == .normal, "o host fecha o socket do receptor com 1000 ao encerrar")
        f.clock.advance(1001)
        f.controller.tick()
        #expect(f.controller.publicState().phase == .idle)
        #expect(f.controller.publicState().lastError == nil, "USER_STOP não é erro")
    }

    @Test func sourceReadyOnlyFromIdleAndShowsAPin() {
        let f = SessionFixture()
        #expect(f.controller.publicState().pin == nil)
        #expect((try? f.controller.sourceReady(SessionFixture.source).get()) != nil)
        #expect(f.controller.publicState().pin?.reveal() == "123456")
        #expect(failure(f.controller.sourceReady(SessionFixture.source)) == .busy)
    }

    @Test func renewPinOnlyInSourceReadyWithoutPendingAndShowsInPublicState() throws {
        let f = SessionFixture()
        #expect(failure(f.controller.renewPin()) == .busy, "sem fonte")
        f.ready()
        let pin = try f.controller.renewPin().get()
        #expect(pin.reveal().count == 6)
        #expect(f.controller.publicState().pin == pin)
        let a = f.connect("a")
        f.controller.onText(pairRequest(pin: "\"\(pin.reveal())\""), from: a)
        #expect(failure(f.controller.renewPin()) == .busy)
        try f.controller.approve().get()
        #expect(f.controller.publicState().pin == nil, "PIN some do estado público após a aprovação")
    }

    @Test func expiredPinIsNotShown() {
        let f = SessionFixture(); f.ready()
        f.clock.advance(PairingSettings.default.pinTTLms)
        #expect(f.controller.publicState().pin == nil)
    }

    @Test func logsNeverContainThePinNorTheRawRequest() throws {
        let f = SessionFixture(pin: 424_242); f.ready()
        let bad = f.connect("x")
        f.controller.onText(pairRequest(pin: "\"111111\""), from: bad)
        let a = f.connect("a")
        f.controller.onText(pairRequest(pin: "\"424242\"", capabilities: caps(userAgent: "UA-SECRETO")), from: a)
        try f.controller.approve().get()
        f.controller.stopSession()
        #expect(!f.log.events.isEmpty)
        let text = f.log.lines
        #expect(!text.contains("424242") && !text.contains("111111"))
        #expect(!text.contains("pair-request") && !text.contains("UA-SECRETO"))
    }

    @Test func publicStateDescriptionNeverHasThePin() {
        let f = SessionFixture(pin: 424_242); f.ready()
        #expect(!"\(f.controller.publicState())".contains("424242"))
    }
}

@Suite struct ServerStartIssueTests {
    @Test func portInUseMessageIsClearAndNamesThePortAndTheOtherApp() {
        let issue = ServerStartIssue.portInUse(8443)
        #expect(issue.code == "PORT_IN_USE")
        #expect(issue.message(.ptBR).contains("8443") && issue.message(.ptBR).contains("Outro app"))
    }

    @Test func otherIssuesHaveAMessage() {
        #expect(!ServerStartIssue.invalidBind("x").message(.ptBR).isEmpty)
        #expect(ServerStartIssue.tlsFiles("/p").message(.ptBR).contains("/p"))
        #expect(!ServerStartIssue.other("boom").message(.ptBR).isEmpty)
    }
}
