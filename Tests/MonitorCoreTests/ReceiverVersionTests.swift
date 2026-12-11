import Foundation
import Testing
@testable import MonitorCore

/// P32: o iPad pode continuar com a página antiga depois de atualizar o Tagpane. O receptor manda a
/// sua versão em `capabilities`; o host recusa com `RECEIVER_OUTDATED` se ela não for a que ele serve.
@Suite struct ReceiverVersionTests {
    func versioned(_ v: String) -> String { caps(extra: #","receiverVersion":"\#(v)""#) }

    // MARK: parser

    @Test func capabilitiesCarryTheOptionalVersion() throws {
        guard case .pairRequest(_, let c, _) = try SignalProtocol.parse(pairRequest(capabilities: versioned("abc-123.4_5"))).get()
        else { Issue.record("não é pair-request"); return }
        #expect(c.receiverVersion == "abc-123.4_5")
        guard case .pairRequest(_, let old, _) = try SignalProtocol.parse(pairRequest()).get()
        else { Issue.record("não é pair-request"); return }
        #expect(old.receiverVersion == nil)
    }

    @Test(arguments: [
        #""""#, #""has space""#, #""a/b""#, #""é""#, #"123"#, "null", "true",
        "\"" + String(repeating: "a", count: 65) + "\"",
    ])
    func malformedVersionIsBadMessage(value: String) {
        let c = caps(extra: #","receiverVersion":\#(value)"#)
        #expect(code(SignalProtocol.parse(pairRequest(capabilities: c))) == .badMessage)
    }

    @Test func versionAtTheLimitIsAccepted() throws {
        let v = String(repeating: "a", count: ReceiverVersion.maxLength)
        _ = try SignalProtocol.parse(pairRequest(capabilities: versioned(v))).get()
    }

    @Test func resumeCarriesTheVersionToo() throws {
        let token = String(repeating: "A", count: 43)
        let raw = msg("resume", #""deviceId":"\#(String(repeating: "a", count: 32))","token":"\#(token)","capabilities":\#(versioned("v1"))"#)
        guard case .resume(_, _, let c) = try SignalProtocol.parse(raw).get() else { Issue.record("não é resume"); return }
        #expect(c.receiverVersion == "v1")
    }

    // MARK: leitura da versão servida

    @Test func extractReadsTheConstantFromReceiverJS() {
        #expect(ReceiverVersion.extract(from: "  var RECEIVER_VERSION = 'dev';\n") == "dev")
        #expect(ReceiverVersion.extract(from: "var RECEIVER_VERSION = '0123abcd';") == "0123abcd")
        #expect(ReceiverVersion.extract(from: "var OTHER = 'x';") == nil)
        #expect(ReceiverVersion.extract(from: "var RECEIVER_VERSION = 'a b';") == nil)
        #expect(ReceiverVersion.extract(from: "var RECEIVER_VERSION = '';") == nil)
    }

    @Test func shippedReceiverDeclaresAVersion() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/receiver")
        #expect(ReceiverVersion.read(fromReceiverDirectory: url) != nil)
    }

    @Test func missingReceiverFileGivesNil() {
        #expect(ReceiverVersion.read(fromReceiverDirectory: URL(fileURLWithPath: "/nonexistent-dir")) == nil)
    }

    // MARK: sessão

    func fixture(expected: String?) -> SessionFixture {
        let f = SessionFixture(receiverVersion: expected); f.ready(); return f
    }

    @Test func differentOrMissingVersionIsOutdatedAndDoesNotBurnThePIN() {
        for c in [caps(), versioned("old")] {
            let f = fixture(expected: "new")
            let a = f.connect("a")
            f.controller.onText(pairRequest(pin: "\"123456\"", capabilities: c), from: a)
            #expect(a.lastType == "error")
            #expect(a.sent.last?["code"] as? String == "RECEIVER_OUTDATED")
            #expect(a.closed == .policyViolation)
            #expect(f.controller.publicState().pending == nil)
            #expect(f.controller.publicState().pin != nil)
            // O PIN continua valendo: um receptor atualizado pareia em seguida.
            let b = f.connect("b")
            f.controller.onText(pairRequest(pin: "\"123456\"", capabilities: versioned("new")), from: b)
            #expect(b.lastType == "pair-pending")
        }
    }

    @Test func outdatedResumeIsRefusedBeforeTouchingTheCredential() {
        let f = fixture(expected: "new")
        let a = f.connect("a")
        let raw = msg("resume", #""deviceId":"\#(String(repeating: "a", count: 32))","token":"\#(String(repeating: "A", count: 43))","capabilities":\#(versioned("old"))"#)
        f.controller.onText(raw, from: a)
        #expect(a.sent.last?["code"] as? String == "RECEIVER_OUTDATED")
        #expect(a.closed == .policyViolation)
        // Não conta como falha de autenticação (limitador de PIN).
        #expect(f.log.events.contains { $0.event == "receiver-outdated" })
        #expect(!f.log.events.contains { $0.event == "resume-failed" })
    }

    @Test func noExpectedVersionMeansNoCheck() {
        let f = fixture(expected: nil)
        let a = f.connect("a")
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        #expect(a.lastType == "pair-pending")
    }

    @Test func pairPendingLogRecordsRememberAndVersionButNeverATokenOrPIN() throws {
        let f = fixture(expected: "new")
        let a = f.connect("a")
        let raw = #"{"v":1,"type":"pair-request","pin":"123456","capabilities":\#(versioned("new")),"remember":true}"#
        f.controller.onText(raw, from: a)
        let e = try #require(f.log.events.first { $0.event == "pair-pending" })
        #expect(e.details["remember"] == "true")
        #expect(e.details["receiverVersion"] == "new")
        #expect(!String(decoding: e.jsonLine(), as: UTF8.self).contains("123456"))
        let g = fixture(expected: "new")
        let c = g.connect("c")
        g.controller.onText(pairRequest(pin: "\"123456\"", capabilities: versioned("new")), from: c)
        let e2 = try #require(g.log.events.first { $0.event == "pair-pending" })
        #expect(e2.details["remember"] == "false")
    }

    @Test func outdatedErrorHasAPublicMessage() {
        #expect(SignalOutbound.publicMessage(.receiverOutdated) != SignalOutbound.publicMessage(.internalError))
    }
}
