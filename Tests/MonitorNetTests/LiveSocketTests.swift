import Foundation
import NIOConcurrencyHelpers
import NIOCore
import NIOPosix
import Testing
@testable import MonitorNet

/// Sockets reais em loopback, sem TLS: pega o que o EmbeddedChannel não pega (ordem real de
/// eventos/erros entre handlers). O TLS é coberto pela verificação real com curl/openssl.
@Suite struct LiveSocketTests {
    final class Collector: ChannelInboundHandler, Sendable {
        typealias InboundIn = ByteBuffer
        let bytes = NIOLockedValueBox<[UInt8]>([])
        let closed: EventLoopPromise<Void>
        init(closed: EventLoopPromise<Void>) { self.closed = closed }
        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            let b = unwrapInboundIn(data)
            bytes.withLockedValue { $0 += b.readableBytesView }
        }
        func channelInactive(context: ChannelHandlerContext) { closed.succeed(()) }
    }

    /// Sobe o servidor (sem TLS) em 127.0.0.1:0, manda `raw`, devolve o que voltou até o servidor fechar (ou 2 s).
    func exchange(_ raw: String, identityHost: String = "127.0.0.1") async throws -> String {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let identity = ServerIdentity(publicHost: identityHost, port: 8443)
        let env = PipelineEnvironment(
            routes: testRoutes(), identity: identity, limits: .default,
            unauthGate: SlotGate(max: 8), onText: { _, _ in })
        let server = try await ServerBootstrap(group: group)
            .childChannelInitializer { ch in
                ch.eventLoop.makeCompletedFuture { try ch.pipeline.syncOperations.configureMonitorPipeline(environment: env) }
            }
            .bind(host: "127.0.0.1", port: 0).get()
        let closed = group.next().makePromise(of: Void.self)
        let collector = Collector(closed: closed)
        let client = try await ClientBootstrap(group: group)
            .channelInitializer { ch in ch.pipeline.addHandler(collector) }
            .connect(to: server.localAddress!).get()
        var buf = client.allocator.buffer(capacity: raw.utf8.count)
        buf.writeString(raw)
        try await client.writeAndFlush(buf).get()
        let timeout = group.next().scheduleTask(in: .seconds(2)) { closed.succeed(()) }
        try await closed.futureResult.get()
        timeout.cancel()
        let text = String(decoding: collector.bytes.withLockedValue { $0 }, as: UTF8.self)
        try? await client.close()
        try await server.close()
        try await group.shutdownGracefully()
        return text
    }

    func upgrade(origin: String, path: String = "/signal") -> String {
        request("GET", path, host: "127.0.0.1:8443", extra: [
            "Upgrade: websocket", "Connection: Upgrade", "Origin: \(origin)",
            "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==", "Sec-WebSocket-Version: 13",
        ])
    }

    @Test func wrongOriginGets403OverRealSocket() async throws {
        let out = try await exchange(upgrade(origin: "https://evil.example"))
        #expect(try #require(ParsedResponse(out)).status == 403)
    }

    @Test func wrongRouteGets404OverRealSocket() async throws {
        let out = try await exchange(upgrade(origin: "https://127.0.0.1:8443", path: "/other"))
        #expect(try #require(ParsedResponse(out)).status == 404)
    }

    @Test func rootGets200OverRealSocket() async throws {
        let out = try await exchange(request("GET", "/", host: "127.0.0.1:8443", extra: ["Connection: close"]))
        #expect(try #require(ParsedResponse(out)).status == 200)
    }

    @Test func goodUpgradeGets101OverRealSocket() async throws {
        let out = try await exchange(upgrade(origin: "https://127.0.0.1:8443"))
        #expect(out.hasPrefix("HTTP/1.1 101"))
    }
}
