import Foundation
import MonitorCore
import NIOCore
import NIOPosix
import NIOSSL

public enum MonitorServerError: Error, Equatable {
    case tooManyConnections
    case portInUse(Int)
    /// Certificado ou chave existem mas não carregam (conteúdo inválido ou par que não casa).
    case invalidTLS(String)
}

/// Servidor HTTPS + WSS (SwiftNIO) na mesma porta. Bind só no IP do `MonitorConfig`.
public final class MonitorServer: Sendable {
    /// TLS mínimo 1.2 (o padrão do NIOSSL seria 1.0).
    public static let minimumTLSVersion: TLSVersion = .tlsv12

    /// B1: em TLS 1.2 só ECDHE (sigilo adiante) com AEAD (GCM/ChaCha20); nada de CBC nem troca de chave RSA.
    /// O iOS 12 (Safari) negocia ECDHE-*-AES{128,256}-GCM; ver reports/fra-rc.md no tag spike-encerrado. TLS 1.3 tem suítes próprias, todas AEAD.
    public static let tls12CipherSuites = [
        "ECDHE-ECDSA-AES128-GCM-SHA256", "ECDHE-RSA-AES128-GCM-SHA256",
        "ECDHE-ECDSA-AES256-GCM-SHA384", "ECDHE-RSA-AES256-GCM-SHA384",
        "ECDHE-ECDSA-CHACHA20-POLY1305", "ECDHE-RSA-CHACHA20-POLY1305",
    ].joined(separator: ":")

    private let group: MultiThreadedEventLoopGroup
    private let channel: any Channel
    public let identity: ServerIdentity

    private init(group: MultiThreadedEventLoopGroup, channel: any Channel, identity: ServerIdentity) {
        self.group = group
        self.channel = channel
        self.identity = identity
    }

    public var port: Int { identity.port }

    /// `notAfter` of the first (leaf) certificate in a PEM file; nil if unreadable. Never touches the key.
    /// With `caCertPaths` (public CA certificates only, never keys), the result is the earliest `notAfter`
    /// among the leaf and every CA certificate that can be read; unreadable CA paths are ignored.
    public static func certificateNotAfter(certPath: String, caCertPaths: [String] = []) -> Date? {
        guard let leaf = (try? NIOSSLCertificate.fromPEMFile(certPath))?.first else { return nil }
        let dates = ([leaf] + caCertPaths.compactMap { (try? NIOSSLCertificate.fromPEMFile($0))?.first })
            .map { Date(timeIntervalSince1970: TimeInterval($0.notValidAfter)) }
        return dates.min()
    }

    /// PEM de certificado (cadeia) e chave. Não registra nem devolve o conteúdo da chave.
    public static func tlsConfiguration(certPath: String, keyPath: String) throws -> TLSConfiguration {
        let chain = try NIOSSLCertificate.fromPEMFile(certPath)
        let key = try NIOSSLPrivateKey(file: keyPath, format: .pem)
        var cfg = TLSConfiguration.makeServerConfiguration(
            certificateChain: chain.map { .certificate($0) }, privateKey: .privateKey(key))
        cfg.minimumTLSVersion = minimumTLSVersion
        cfg.cipherSuites = tls12CipherSuites
        cfg.applicationProtocols = ["http/1.1"]
        return cfg
    }

    public static func start(
        config: MonitorConfig,
        receiverDirectory: URL,
        limits: ServerLimits = .default,
        hostNames: [String] = ServerIdentity.systemMDNSName().map { [$0] } ?? [],
        onText: @escaping SignalTextHandler = { _, _ in },
        onOpen: @escaping SignalOpenHandler = { _ in },
        onClose: @escaping SignalCloseHandler = { _ in }
    ) async throws -> MonitorServer {
        let routes = try RouteTable(receiverDirectory: receiverDirectory)
        let sslContext: NIOSSLContext
        do {
            sslContext = try NIOSSLContext(configuration: try tlsConfiguration(certPath: config.certPath, keyPath: config.keyPath))
        } catch let e as NIOSSLError {
            // RC-M4: conteúdo inválido ou chave que não casa (a mensagem do NIOSSL não traz o conteúdo da chave).
            throw MonitorServerError.invalidTLS("\(e)")
        }
        let identity = ServerIdentity(publicHost: config.host, port: config.port, hostNames: hostNames)
        let env = PipelineEnvironment(
            routes: routes, identity: identity, limits: limits,
            unauthGate: SlotGate(max: limits.maxUnauthSockets), onText: onText,
            onOpen: onOpen, onClose: onClose,
            unauthPerIP: KeyedSlotGate(maxPerKey: limits.maxUnauthSocketsPerIP))
        let connections = ConnectionAdmission(limits: limits)

        let group = MultiThreadedEventLoopGroup(numberOfThreads: 2)
        do {
            let channel = try await ServerBootstrap(group: group)
                .serverChannelOption(.backlog, value: 64)
                .serverChannelOption(.socketOption(.so_reuseaddr), value: 1)
                .childChannelInitializer { channel in
                    channel.eventLoop.makeCompletedFuture {
                        guard let slot = connections.admit(ip: channel.remoteAddress?.ipAddress ?? "desconhecido") else { throw MonitorServerError.tooManyConnections }
                        channel.closeFuture.whenComplete { _ in slot.release() }
                        let sync = channel.pipeline.syncOperations
                        try sync.addHandler(NIOSSLServerHandler(context: sslContext))
                        try sync.configureMonitorPipeline(environment: env)
                    }
                }
                .bind(host: config.host, port: config.port)
                .get()
            return MonitorServer(group: group, channel: channel, identity: identity)
        } catch {
            try? await group.shutdownGracefully()
            if let io = error as? IOError, io.errnoCode == EADDRINUSE { throw MonitorServerError.portInUse(config.port) }
            throw error
        }
    }

    /// Bloqueia até o servidor fechar.
    public func waitUntilClosed() async throws { try await channel.closeFuture.get() }

    public func stop() async throws {
        try? await channel.close()
        try await group.shutdownGracefully()
    }
}
