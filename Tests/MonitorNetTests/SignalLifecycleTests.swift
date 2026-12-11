import Foundation
import NIOConcurrencyHelpers
import NIOCore
import NIOPosix
import Testing
import MonitorCore
@testable import MonitorNet

/// S07: o servidor avisa o protocolo quando um socket `/signal` abre e fecha, e o SignalConnection
/// serve de `SessionConnection` (id único, IP do par).
@Suite struct SignalLifecycleTests {
    final class Events: Sendable {
        private let box = NIOLockedValueBox<[String]>([])
        private let conns = NIOLockedValueBox<[SignalConnection]>([])
        var log: [String] { box.withLockedValue { $0 } }
        var connections: [SignalConnection] { conns.withLockedValue { $0 } }
        func add(_ s: String) { box.withLockedValue { $0.append(s) } }
        func add(_ c: SignalConnection) { conns.withLockedValue { $0.append(c) } }
    }

    func harness(_ e: Events) throws -> Harness {
        try Harness(
            onOpen: { c in e.add("open"); e.add(c) },
            onClose: { _ in e.add("close") })
    }

    @Test func openIsReportedOnceAfterUpgradeWithIPAndUniqueID() throws {
        let e = Events()
        let h = try harness(e)
        try openWebSocket(h)
        #expect(e.log == ["open"])
        let c = try #require(e.connections.first)
        #expect(c.ip == "192.168.1.50")
        #expect(!c.id.isEmpty)
        let h2 = try harness(e)
        try openWebSocket(h2)
        #expect(Set(e.connections.map(\.id)).count == 2)
    }

    @Test func noOpenWhenTheUpgradeIsRefused() throws {
        let e = Events()
        let h = try harness(e)
        try h.send(upgradeRequest(origin: "https://evil.example"))
        #expect(e.log.isEmpty)
    }

    @Test func textIsDeliveredAndCloseIsReportedExactlyOnce() throws {
        let e = Events()
        let h = try harness(e)
        try openWebSocket(h)
        try h.send(bytes: clientFrame(.text, payload: Array("oi".utf8)))
        #expect(h.received.texts == ["oi"])
        try h.channel.close().wait()
        h.loop.run()
        #expect(e.log == ["open", "close"])
    }

    @Test func protocolCanCloseTheConnectionWithACloseFrame() throws {
        let e = Events()
        let h = try harness(e)
        try openWebSocket(h)
        let c = try #require(e.connections.first)
        c.sendText("{\"v\":1}")
        c.close(.policyViolation)
        h.loop.run()
        let frames = parseServerFrames(try h.outboundBytes())
        #expect(frames.first?.opcode == 0x1)
        #expect(frames.contains { $0.opcode == 0x8 && $0.closeCode == 1008 })
    }
}

@Suite struct PortInUseTests {
    /// R11: porta ocupada vira `portInUse` (o app mostra PORT_IN_USE). Precisa do certificado real do S10
    /// só para o TLS carregar; o bind falha antes de aceitar qualquer conexão.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: localTLS("server.key"))))
    func secondServerOnTheSamePortThrowsPortInUse() async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let occupant = try await ServerBootstrap(group: group).bind(host: "127.0.0.1", port: 0).get()
        let port = try #require(occupant.localAddress?.port)
        let config = try MonitorConfig(
            host: "127.0.0.1", port: port, certPath: localTLS("server.crt"), keyPath: localTLS("server.key"))
        do {
            _ = try await MonitorServer.start(config: config, receiverDirectory: receiverDirectory)
            Issue.record("devia falhar com portInUse")
        } catch let e as MonitorServerError {
            #expect(e == .portInUse(port))
        }
        try await occupant.close()
        try await group.shutdownGracefully()
    }
}
