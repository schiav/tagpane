import NIOConcurrencyHelpers
import NIOCore
import NIOHTTP1
import NIOWebSocket

/// Tudo que o pipeline de um canal precisa; todos os campos são Sendable e compartilhados.
struct PipelineEnvironment: Sendable {
    let routes: RouteTable
    let identity: ServerIdentity
    let limits: ServerLimits
    let unauthGate: SlotGate
    let onText: SignalTextHandler
    var onOpen: SignalOpenHandler = { _ in }
    var onClose: SignalCloseHandler = { _ in }
    /// M1: teto por IP para sockets não autenticados (além do teto global `unauthGate`).
    var unauthPerIP = KeyedSlotGate(maxPerKey: ServerLimits.default.maxUnauthSocketsPerIP)

    /// Vaga de socket não autenticado: global E por IP (uma só ficha).
    func admitUnauth(ip: String) -> SlotToken? { SlotToken.both(unauthGate.acquire(), unauthPerIP.acquire(ip)) }
    func unauthBusy(ip: String) -> Bool { unauthGate.isFull || unauthPerIP.isFull(ip) }
}

extension ChannelPipeline.SynchronousOperations {
    /// HTTP/1.1 + upgrade WS em `/signal`, depois do TLS (ou direto, em teste com EmbeddedChannel).
    func configureMonitorPipeline(environment env: PipelineEnvironment) throws {
        let tokenBox = NIOLockedValueBox<SlotToken?>(nil)
        let limits = env.limits

        let upgrader = NIOWebSocketServerUpgrader(
            maxFrameSize: limits.maxWsMessageBytes,
            shouldUpgrade: { channel, head in
                // Origin/Host/rota exatos E vaga de socket não autenticado. Qualquer falha: recusa
                // (o MonitorHTTPHandler responde 403/404/503).
                guard UpgradeCheck.verify(head: head, identity: env.identity) == .allowed,
                    let token = env.admitUnauth(ip: channel.remoteAddress?.ipAddress ?? "desconhecido")
                else { return channel.eventLoop.makeSucceededFuture(nil) }
                tokenBox.withLockedValue { $0 = token }
                channel.closeFuture.whenComplete { _ in token.release() }
                return channel.eventLoop.makeSucceededFuture(HTTPHeaders())
            },
            upgradePipelineHandler: { channel, _ in
                channel.pipeline.removeHandler(name: MonitorHTTPHandler.name).flatMapThrowing {
                    guard let token = tokenBox.withLockedValue({ $0 }) else { throw SignalSocketError.missingSlot }
                    let connection = SignalConnection(channel: channel, token: token)
                    try channel.pipeline.syncOperations.addHandlers([
                        // B2: antes do agregador, que descartaria a informação da máscara.
                        ClientMaskGuard(),
                        NIOWebSocketFrameAggregator(
                            minNonFinalFragmentSize: 1,
                            maxAccumulatedFrameCount: 16,
                            maxAccumulatedFrameSize: limits.maxWsMessageBytes),
                        SignalSocketHandler(
                            connection: connection, limits: limits, onText: env.onText, onClose: env.onClose),
                    ])
                    env.onOpen(connection)
                }
            })

        var decoderLimits = NIOHTTPDecoderLimitConfiguration()
        decoderLimits.maxHeaderFieldSize = limits.maxHeaderFieldBytes
        decoderLimits.maxHeaderListSize = limits.maxHeaderListBytes
        decoderLimits.maxHeaderFieldCount = limits.maxHeaderFieldCount

        try configureHTTPServerPipeline(
            withPipeliningAssistance: true,
            withServerUpgrade: (upgraders: [upgrader], completionHandler: { _ in }),
            // B6: o MonitorHTTPHandler responde os erros do decoder (400) com os headers de segurança.
            withErrorHandling: false,
            withOutboundHeaderValidation: true,
            withEncoderConfiguration: .init(),
            withDecoderLimitConfiguration: decoderLimits)
        try addHandler(MonitorHTTPHandler(environment: env), name: MonitorHTTPHandler.name)
    }
}

enum SignalSocketError: Error { case missingSlot }
