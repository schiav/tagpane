import Foundation
import MonitorCore
import NIOCore
import NIOEmbedded
import NIOSSL
import Testing
@testable import MonitorNet

// Per-IP connection limits, WebSocket masking and decoder error headers.

@Suite struct PerIPLimitTests {
    @Test func defaultsAreTwoUnauthSocketsAndEightConnectionsPerIP() {
        #expect(ServerLimits.default.maxUnauthSocketsPerIP == 2)
        #expect(ServerLimits.default.maxConnectionsPerIP == 8)
    }

    /// M1: um IP não passa de 2 sockets sem PIN, mesmo com vagas globais sobrando; outro IP segue passando.
    @Test func thirdUnauthSocketFromSameIPGets503ButOtherIPStillConnects() throws {
        let global = SlotGate(max: 8)
        let perIP = KeyedSlotGate(maxPerKey: 2)
        let a1 = try Harness(remoteIP: "192.168.1.60", perIP: perIP, gate: global)
        let a2 = try Harness(remoteIP: "192.168.1.60", perIP: perIP, gate: global)
        try openWebSocket(a1); try openWebSocket(a2)
        let a3 = try Harness(remoteIP: "192.168.1.60", perIP: perIP, gate: global)
        try a3.send(upgradeRequest())
        #expect(try #require(ParsedResponse(try a3.outboundText())).status == 503)
        #expect(global.count == 2, "a recusa não pode vazar vaga global")
        let other = try Harness(remoteIP: "192.168.1.61", perIP: perIP, gate: global)
        try openWebSocket(other)
        #expect(global.count == 3)
    }

    /// 8 IPs × 2 sockets esgotam o teto global (8): o iPad legítimo é recusado só pelo teto global,
    /// e um IP sozinho nunca consegue chegar lá (o ataque do Sentinel: 1 host ocupando todas as vagas).
    @Test func singleIPCannotExhaustTheGlobalPool() throws {
        let global = SlotGate(max: 8)
        let perIP = KeyedSlotGate(maxPerKey: 2)
        var opened = 0
        for _ in 0..<8 {
            let h = try Harness(remoteIP: "192.168.1.99", perIP: perIP, gate: global)
            try h.send(upgradeRequest())
            if try h.outboundText().hasPrefix("HTTP/1.1 101") { opened += 1 }
        }
        #expect(opened == 2)
        #expect(global.count == 2)
        let ipad = try Harness(remoteIP: "192.168.1.70", perIP: perIP, gate: global)
        try openWebSocket(ipad)
    }

    @Test func slotsAreReleasedPerIPOnCloseAndOnAuthentication() throws {
        let global = SlotGate(max: 8)
        let perIP = KeyedSlotGate(maxPerKey: 2)
        let a = try Harness(remoteIP: "192.168.1.60", perIP: perIP, gate: global)
        let b = try Harness(remoteIP: "192.168.1.60", perIP: perIP, gate: global)
        try openWebSocket(a); try openWebSocket(b)
        #expect(perIP.count("192.168.1.60") == 2)
        _ = try? a.channel.close().wait()
        a.loop.run()
        #expect(perIP.count("192.168.1.60") == 1)
        try b.channel.pipeline.syncOperations.handler(type: SignalSocketHandler.self).connection.markAuthenticated()
        #expect(perIP.count("192.168.1.60") == 0 && global.count == 0)
    }

    /// TCP: teto por IP (8) e global (64) com vários IPs simulados.
    @Test func connectionAdmissionAppliesPerIPAndGlobalCaps() {
        let adm = ConnectionAdmission(limits: .default)
        var tokens: [SlotToken] = []
        for _ in 0..<8 { tokens.append(adm.admit(ip: "10.0.0.1")!) }
        #expect(adm.admit(ip: "10.0.0.1") == nil, "9ª conexão do mesmo IP")
        #expect(adm.global.count == 8, "a recusa não vaza vaga global")
        for i in 2...8 { for _ in 0..<8 { tokens.append(adm.admit(ip: "10.0.0.\(i)")!) } }
        #expect(adm.global.count == 64)
        #expect(adm.admit(ip: "10.0.0.9") == nil, "teto global continua valendo")
        tokens[0].release(); tokens[0].release()   // idempotente
        #expect(adm.global.count == 63)
        #expect(adm.admit(ip: "10.0.0.9") != nil)
        #expect(adm.perIP.count("10.0.0.1") == 7)
    }
}

@Suite struct WebSocketMaskTests {
    /// B2 (RFC 6455 §5.1): frame de cliente sem máscara → close 1002 e o texto não chega ao handler.
    @Test func unmaskedClientFrameClosesWith1002() throws {
        let h = try Harness(markHelloOnText: true)
        try openWebSocket(h)
        try h.send(bytes: [0x81, 0x05] + Array("hello".utf8))   // FIN+text, sem bit de máscara
        let frames = parseServerFrames(try h.outboundBytes())
        #expect(frames.contains { $0.opcode == 8 && $0.closeCode == 1002 })
        #expect(h.received.texts.isEmpty)
        #expect(!h.channel.isActive)
    }

    @Test func unmaskedPingAlsoClosesWith1002() throws {
        let h = try Harness()
        try openWebSocket(h)
        try h.send(bytes: [0x89, 0x00])
        #expect(parseServerFrames(try h.outboundBytes()).contains { $0.opcode == 8 && $0.closeCode == 1002 })
    }

    @Test func maskedClientFrameStillWorks() throws {
        let h = try Harness(markHelloOnText: true)
        try openWebSocket(h)
        try h.send(bytes: try clientFrame(.text, payload: Array("ok".utf8)))
        #expect(h.received.texts == ["ok"])
    }
}

@Suite struct DecoderErrorHeadersTests {
    /// B6: 400 do decoder com os mesmos headers de segurança das outras respostas.
    @Test func malformedRequestGets400WithSecurityHeaders() throws {
        let h = try Harness()
        try h.send("GET / HTTP/1.1\r\nHost: \(testHostHeader)\r\nBad Header Line\r\n\r\n")
        let r = try #require(ParsedResponse(try h.outboundText()))
        #expect(r.status == 400)
        #expect(r.headers["x-content-type-options"] == "nosniff")
        #expect(r.headers["cache-control"] == "no-store")
        #expect(r.headers["referrer-policy"] == "no-referrer")
        #expect(r.headers["content-security-policy"] == testIdentity.contentSecurityPolicy)
        #expect(r.headers["connection"] == "close")
        #expect(!h.channel.isActive)
    }

    @Test func garbageBytesGet400WithSecurityHeaders() throws {
        let h = try Harness()
        try h.send("\u{01}\u{02}NOT HTTP AT ALL\r\n\r\n")
        let r = try #require(ParsedResponse(try h.outboundText()))
        #expect(r.status == 400)
        #expect(r.headers["content-security-policy"] != nil)
    }
}

@Suite struct TLSSuitesAndFilesTests {
    /// B1: TLS 1.2 só com ECDHE + AEAD; nada de CBC, SHA-1, RSA kex, RC4 ou 3DES.
    @Test func tls12SuitesAreEcdheAeadOnly() {
        let suites = MonitorServer.tls12CipherSuites.split(separator: ":").map(String.init)
        #expect(!suites.isEmpty)
        for s in suites {
            #expect(s.hasPrefix("ECDHE-"), "\(s): sem PFS")
            #expect(s.contains("GCM") || s.contains("CHACHA20-POLY1305"), "\(s): não é AEAD")
            #expect(!s.contains("CBC") && !s.contains("RC4") && !s.contains("3DES") && !s.hasSuffix("-SHA"))
        }
        #expect(suites.contains("ECDHE-RSA-AES128-GCM-SHA256"), "suíte que o Safari do iOS 12 usa")
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: localTLS("server.key"))))
    func serverConfigurationCarriesTheSuites() throws {
        let cfg = try MonitorServer.tlsConfiguration(certPath: localTLS("server.crt"), keyPath: localTLS("server.key"))
        #expect(cfg.cipherSuites == MonitorServer.tls12CipherSuites)
    }

    private func start(cert: String, key: String) async throws {
        _ = try await startServer(cert: cert, key: key)
    }

    private func startServer(cert: String, key: String) async throws -> MonitorServer {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("frc-tls-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(cert.utf8).write(to: dir.appendingPathComponent("server.crt"))
        try Data(key.utf8).write(to: dir.appendingPathComponent("server.key"))
        let config = try MonitorConfig(
            host: "127.0.0.1", port: 8445,
            certPath: dir.appendingPathComponent("server.crt").path,
            keyPath: dir.appendingPathComponent("server.key").path)
        return try await MonitorServer.start(config: config, receiverDirectory: receiverDirectory)
    }

    /// RC-M4: conteúdo inválido de certificado/chave vira `invalidTLS` (e não um erro cru do NIOSSL).
    @Test func garbageCertificateAndKeyBecomeInvalidTLS() async throws {
        await #expect(throws: MonitorServerError.self) {
            try await start(cert: "isto não é um certificado\n", key: "nem isto é uma chave\n")
        }
        do {
            try await start(cert: "lixo\n", key: "lixo\n")
            Issue.record("deveria falhar")
        } catch let e as MonitorServerError {
            guard case .invalidTLS = e else { Issue.record("esperava invalidTLS, veio \(e)"); return }
        }
    }

    /// Certificado válido + chave válida de OUTRO par (geradas na hora com o openssl do sistema; descartáveis).
    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/openssl")))
    func validCertificateWithMismatchedKeyBecomesInvalidTLS() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("frc-pair-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func make(_ name: String) throws -> (cert: String, key: String) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
            p.arguments = ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=frc-test",
                           "-keyout", dir.appendingPathComponent("\(name).key").path,
                           "-out", dir.appendingPathComponent("\(name).crt").path]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run(); p.waitUntilExit()
            return (try String(contentsOf: dir.appendingPathComponent("\(name).crt"), encoding: .utf8),
                    try String(contentsOf: dir.appendingPathComponent("\(name).key"), encoding: .utf8))
        }
        let a = try make("a"), b = try make("b")
        // controle: o par certo sobe
        let ok = try await startServer(cert: a.cert, key: a.key)
        try await ok.stop()
        do {
            _ = try await startServer(cert: a.cert, key: b.key)
            Issue.record("deveria falhar")
        } catch let e as MonitorServerError {
            guard case .invalidTLS = e else { Issue.record("esperava invalidTLS, veio \(e)"); return }
        }
    }
}
