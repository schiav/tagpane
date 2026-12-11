import Foundation
import NIOCore
import NIOEmbedded
import NIOWebSocket
import Testing
@testable import MonitorNet

@Suite struct UpgradeTests {
    @Test func upgradeOnSignalWithExactOriginAndHost() throws {
        let h = try Harness()
        try h.send(upgradeRequest())
        let text = try h.outboundText()
        #expect(text.hasPrefix("HTTP/1.1 101"))
        #expect(text.lowercased().contains("sec-websocket-accept: s3pplmbitxaq9kygzzhzrbk+xoo="))
        #expect(h.gate.count == 1)
    }

    @Test(arguments: [
        "https://evil.example:8443", "http://192.168.1.33:8443", "https://192.168.1.33",
        "https://192.168.1.33:8443/", "HTTPS://192.168.1.33:8443", "null", "",
    ])
    func wrongOriginIs403(origin: String) throws {
        let h = try Harness()
        try h.send(upgradeRequest(origin: origin))
        let r = try #require(ParsedResponse(try h.outboundText()))
        #expect(r.status == 403)
        #expect(h.gate.count == 0)
    }

    @Test func missingOriginIs403() throws {
        let h = try Harness()
        try h.send(upgradeRequest(origin: nil))
        #expect(try #require(ParsedResponse(try h.outboundText())).status == 403)
    }

    @Test(arguments: ["evil.example:8443", "192.168.1.33", "192.168.1.33:1"])
    func wrongHostIs403(host: String) throws {
        let h = try Harness()
        try h.send(upgradeRequest(host: host))
        #expect(try #require(ParsedResponse(try h.outboundText())).status == 403)
    }

    @Test(arguments: ["/", "/signal/", "/healthz", "/Signal", "/other", "/signal%2f"])
    func wrongRouteIs404(path: String) throws {
        let h = try Harness()
        try h.send(upgradeRequest(path: path))
        let text = try h.outboundText()
        #expect(!text.hasPrefix("HTTP/1.1 101"))
        #expect(try #require(ParsedResponse(text)).status == 404)
    }

    @Test func verdictOrderMatchesPOC() {
        // rota (404) antes de Origin (403) antes de Host (403), como em protocol.cjs checkUpgrade.
        #expect(UpgradeCheck.verify(path: "/x", origin: "bad", host: "bad", identity: testIdentity) == .notFound)
        #expect(UpgradeCheck.verify(path: "/signal", origin: "bad", host: "bad", identity: testIdentity) == .forbidden(.origin))
        #expect(UpgradeCheck.verify(path: "/signal", origin: testOrigin, host: "bad", identity: testIdentity) == .forbidden(.host))
        #expect(UpgradeCheck.verify(path: "/signal", origin: testOrigin, host: testHostHeader, identity: testIdentity) == .allowed)
    }

    @Test func unauthenticatedSocketLimitGives503() throws {
        let a = try Harness(unauthMax: 1)
        try a.send(upgradeRequest())
        #expect(try a.outboundText().hasPrefix("HTTP/1.1 101"))
        // outro canal compartilhando o mesmo portão
        let env = PipelineEnvironment(routes: testRoutes(), identity: testIdentity, limits: .default,
                                      unauthGate: a.gate, onText: { _, _ in })
        let b = EmbeddedChannel()
        try b.pipeline.syncOperations.configureMonitorPipeline(environment: env)
        try b.connect(to: SocketAddress(ipAddress: "192.168.1.51", port: 1)).wait()
        var buf = b.allocator.buffer(capacity: 0)
        buf.writeString(upgradeRequest())
        try b.writeInbound(buf)
        b.embeddedEventLoop.run()
        var out = ""
        while let x = try b.readOutbound(as: ByteBuffer.self) { out += String(buffer: x) }
        #expect(try #require(ParsedResponse(out)).status == 503)
    }

    @Test func slotIsReleasedOnClose() throws {
        let h = try Harness(unauthMax: 1)
        try openWebSocket(h)
        #expect(h.gate.count == 1)
        _ = try? h.channel.close().wait()
        h.loop.run()
        #expect(h.gate.count == 0)
    }

    @Test func slotIsReleasedWhenAuthenticated() throws {
        let h = try Harness(unauthMax: 1)
        try openWebSocket(h)
        let handler = try h.channel.pipeline.syncOperations.handler(type: SignalSocketHandler.self)
        handler.connection.markAuthenticated()
        #expect(h.gate.count == 0)
    }
}

@Suite struct WebSocketLimitsTests {
    @Test func maxFrameSizeEqualsPOC() {
        #expect(ServerLimits.default.maxWsMessageBytes == 131_072)  // CONFIG.maxWsMessageBytes da POC
    }

    @Test func textFrameAtLimitIsDelivered() throws {
        let h = try Harness(markHelloOnText: true)
        try openWebSocket(h)
        let payload = [UInt8](repeating: 0x61, count: 131_072)
        try h.send(bytes: try clientFrame(.text, payload: payload))
        #expect(h.received.texts.count == 1)
        #expect(h.received.texts[0].utf8.count == 131_072)
        #expect(h.channel.isActive)
    }

    @Test func oversizedFrameClosesConnection() throws {
        let h = try Harness(markHelloOnText: true)
        try openWebSocket(h)
        let payload = [UInt8](repeating: 0x61, count: 131_073)
        _ = try? h.send(bytes: try clientFrame(.text, payload: payload))
        h.loop.run()
        #expect(h.received.texts.isEmpty)
        #expect(!h.channel.isActive)
    }

    @Test func fragmentedMessageOverLimitClosesConnection() throws {
        let h = try Harness(markHelloOnText: true)
        try openWebSocket(h)
        let part = [UInt8](repeating: 0x61, count: 100_000)
        _ = try? h.send(bytes: try clientFrame(.text, payload: part, fin: false))
        _ = try? h.send(bytes: try clientFrame(.continuation, payload: part, fin: true))
        h.loop.run()
        #expect(h.received.texts.isEmpty)
        #expect(!h.channel.isActive)
    }

    @Test func helloTimeoutClosesWith1008() throws {
        let h = try Harness()
        try openWebSocket(h)
        h.advance(.milliseconds(4_900))
        #expect(h.channel.isActive)
        h.advance(.milliseconds(200))
        let frames = parseServerFrames(try h.outboundBytes())
        #expect(frames.contains { $0.opcode == 8 && $0.closeCode == 1008 })
        h.advance(.seconds(2))   // fecha à força se o cliente não responder
        #expect(!h.channel.isActive)
    }

    @Test func markHelloCancelsTimeout() throws {
        let h = try Harness(markHelloOnText: true)
        try openWebSocket(h)
        try h.send(bytes: try clientFrame(.text, payload: Array("hi".utf8)))
        h.advance(.seconds(6))
        #expect(h.channel.isActive)
        #expect(h.received.texts == ["hi"])
    }

    @Test func missingPongTerminatesConnection() throws {
        let h = try Harness(markHelloOnText: true)
        try openWebSocket(h)
        try h.send(bytes: try clientFrame(.text, payload: Array("hi".utf8)))
        h.advance(.seconds(10))
        let frames = parseServerFrames(try h.outboundBytes())
        #expect(frames.contains { $0.opcode == 9 })          // ping
        #expect(h.channel.isActive)
        h.advance(.seconds(10))
        h.advance(.seconds(10))
        #expect(!h.channel.isActive)
    }

    @Test func pongKeepsConnectionAlive() throws {
        let h = try Harness(markHelloOnText: true)
        try openWebSocket(h)
        try h.send(bytes: try clientFrame(.text, payload: Array("hi".utf8)))
        for _ in 0..<5 {
            h.advance(.seconds(10))
            try h.send(bytes: try clientFrame(.pong, payload: []))
        }
        #expect(h.channel.isActive)
    }

    @Test func binaryFrameClosesWith1003() throws {
        let h = try Harness(markHelloOnText: true)
        try openWebSocket(h)
        try h.send(bytes: try clientFrame(.binary, payload: [1, 2, 3]))
        let frames = parseServerFrames(try h.outboundBytes())
        #expect(frames.contains { $0.opcode == 8 && $0.closeCode == 1003 })
    }

    @Test func pingIsAnsweredWithPong() throws {
        let h = try Harness(markHelloOnText: true)
        try openWebSocket(h)
        try h.send(bytes: try clientFrame(.ping, payload: [9]))
        let frames = parseServerFrames(try h.outboundBytes())
        #expect(frames.contains { $0.opcode == 10 && $0.payload == [9] })
    }
}

@Suite struct HTTPLimitsTests {
    @Test func hugeHeaderIsRejectedAndClosed() throws {
        let h = try Harness()
        let big = String(repeating: "a", count: 20_000)
        _ = try? h.send(request("GET", "/", extra: ["X-Big: \(big)"]))
        h.loop.run()
        #expect(!(try h.outboundText()).contains("HTTP/1.1 200"))
        #expect(!h.channel.isActive)
    }

    @Test func tooManyHeadersAreRejected() throws {
        let h = try Harness()
        let extra = (0..<200).map { "X-H\($0): v" }
        _ = try? h.send(request("GET", "/", extra: extra))
        h.loop.run()
        #expect(!(try h.outboundText()).contains("HTTP/1.1 200"))
        #expect(!h.channel.isActive)
    }

    @Test func endlessHeaderWithoutNewlineIsClosed() throws {
        let h = try Harness()
        try h.send("GET / HTTP/1.1\r\nHost: \(testHostHeader)\r\nX: ")
        for _ in 0..<40 where h.channel.isActive {
            _ = try? h.send(bytes: [UInt8](repeating: 0x61, count: 1_000))
        }
        h.loop.run()
        #expect(!h.channel.isActive)
    }

    @Test func endlessURIWithoutNewlineIsClosed() throws {
        let h = try Harness()
        try h.send("GET /")
        var sent = 0
        while h.channel.isActive && sent < 4_000_000 {
            _ = try? h.send(bytes: [UInt8](repeating: 0x61, count: 8_192))
            sent += 8_192
        }
        #expect(sent <= 64 * 1024, "o servidor aceitou \(sent) bytes de URI sem fechar")
        #expect(!h.channel.isActive)
    }

    @Test func longURIGives414AndCloses() throws {
        let h = try Harness()
        try h.send(request("GET", "/" + String(repeating: "a", count: 5_000)))
        let r = try #require(ParsedResponse(try h.outboundText()))
        #expect(r.status == 414)
        #expect(!h.channel.isActive)
    }

    @Test func declaredBodyOverLimitGives413() throws {
        let h = try Harness()
        try h.send(request("POST", "/", extra: ["Content-Length: 100000"]))
        let r = try #require(ParsedResponse(try h.outboundText()))
        #expect(r.status == 413)
        #expect(!h.channel.isActive)
    }

    @Test func chunkedBodyOverLimitGives413() throws {
        let h = try Harness()
        try h.send(request("POST", "/", extra: ["Transfer-Encoding: chunked"]))
        let chunk = String(repeating: "a", count: 512)
        for _ in 0..<8 where h.channel.isActive {
            try h.send("200\r\n\(chunk)\r\n")
        }
        #expect(try h.outboundText().contains("HTTP/1.1 413"))
        #expect(!h.channel.isActive)
    }

    @Test func smallBodyIsAcceptedThen405() throws {
        let h = try Harness()
        try h.send(request("POST", "/", body: "abc"))
        #expect(try #require(ParsedResponse(try h.outboundText())).status == 405)
        #expect(h.channel.isActive)
    }

    @Test func idleConnectionIsClosedAfterRequestTimeout() throws {
        let h = try Harness()
        h.advance(.seconds(9))
        #expect(h.channel.isActive)
        h.advance(.seconds(2))
        #expect(!h.channel.isActive)
    }

    @Test func slowlorisDripDoesNotExtendTheDeadline() throws {
        let h = try Harness()
        try h.send("GET / HTTP/1.1\r\n")
        for _ in 0..<12 where h.channel.isActive {
            h.advance(.seconds(1))
            _ = try? h.send("X-a: b\r\n")
        }
        #expect(!h.channel.isActive)
    }

    @Test func keepAliveRestartsTheIdleClock() throws {
        let h = try Harness()
        h.advance(.seconds(8))
        try h.send(request("GET", "/"))
        _ = try h.outboundBytes()
        h.advance(.seconds(8))
        #expect(h.channel.isActive)
        h.advance(.seconds(3))
        #expect(!h.channel.isActive)
    }
}

@Suite struct GateTests {
    @Test func gateEnforcesMaxAndReleaseIsIdempotent() {
        let g = SlotGate(max: 2)
        let a = g.acquire()
        let b = g.acquire()
        let c = g.acquire()
        #expect(a != nil && b != nil && c == nil)
        a?.release()
        a?.release()
        #expect(g.count == 1)
        #expect(g.acquire() != nil)
    }

    @Test func defaultsMatchPOCLimits() {
        #expect(ServerLimits.default.maxUnauthSockets == 8)
        #expect(ServerLimits.default.helloTimeout == .milliseconds(5_000))
        #expect(ServerLimits.default.pingInterval == .milliseconds(10_000))
        #expect(ServerLimits.default.pongTimeout == .milliseconds(20_000))
    }
}
