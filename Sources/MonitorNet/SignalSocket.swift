import Foundation
import MonitorCore
import NIOConcurrencyHelpers
import NIOCore
import NIOWebSocket

public typealias SignalTextHandler = @Sendable (_ text: String, _ connection: SignalConnection) -> Void
/// Socket `/signal` aberto (upgrade aceito). Chamado uma vez, antes de qualquer texto.
public typealias SignalOpenHandler = @Sendable (_ connection: SignalConnection) -> Void
/// Socket `/signal` fechado (por qualquer lado). Chamado no máximo uma vez.
public typealias SignalCloseHandler = @Sendable (_ connection: SignalConnection) -> Void

/// Fachada Sendable de um socket `/signal` para o protocolo (S07). Nasce não autenticado e
/// sem hello: se ninguém chamar `markHello()` em `helloTimeout`, o servidor fecha com 1008.
public final class SignalConnection: Sendable {
    private let channel: any Channel
    private let token: SlotToken
    private let helloTimer = NIOLockedValueBox<Scheduled<Void>?>(nil)
    /// Identificador único desta conexão (o pareamento prende a sessão a ele).
    public let id: String
    /// Endereço IP do par (sem porta), para limites por IP e para a UI.
    public let ip: String

    init(channel: any Channel, token: SlotToken) {
        self.channel = channel
        self.token = token
        self.id = UUID().uuidString
        self.ip = channel.remoteAddress?.ipAddress ?? "desconhecido"
    }

    /// Cancela o timeout de hello (POC: `markHello`).
    public func markHello() {
        helloTimer.withLockedValue { t in
            t?.cancel()
            t = nil
        }
    }

    /// Libera a vaga de socket não autenticado (POC: `markAuthenticated`).
    public func markAuthenticated() { token.release() }

    public func sendText(_ text: String) {
        var buf = channel.allocator.buffer(capacity: text.utf8.count)
        buf.writeString(text)
        channel.writeAndFlush(WebSocketFrame(fin: true, opcode: .text, data: buf), promise: nil)
    }

    public func close(code: WebSocketErrorCode) {
        SignalSocketHandler.sendCloseThenClose(channel: channel, code: code)
    }

    func setHelloTimer(_ t: Scheduled<Void>) { helloTimer.withLockedValue { $0 = t } }
}

extension SignalConnection: SessionConnection {
    public func send(text: String) { sendText(text) }
    public func close(_ kind: SessionClose) {
        close(code: kind == .normal ? .normalClosure : .policyViolation)
    }
}

/// RFC 6455 §5.1: todo frame do cliente tem de vir mascarado; senão o servidor fecha com 1002.
final class ClientMaskGuard: ChannelInboundHandler {
    typealias InboundIn = WebSocketFrame
    typealias InboundOut = WebSocketFrame

    private var rejected = false

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard !rejected else { return }
        let frame = unwrapInboundIn(data)
        guard frame.maskKey != nil else {
            rejected = true
            SignalSocketHandler.sendCloseThenClose(channel: context.channel, code: .protocolError)
            return
        }
        context.fireChannelRead(data)
    }
}

/// Handler do pipeline WS: heartbeat, timeout de hello, texto/ping/close.
/// Frames chegam já agregados (`NIOWebSocketFrameAggregator`) e limitados a `maxWsMessageBytes`.
final class SignalSocketHandler: ChannelInboundHandler {
    typealias InboundIn = WebSocketFrame
    typealias OutboundOut = WebSocketFrame

    let connection: SignalConnection
    private let limits: ServerLimits
    private let onText: SignalTextHandler
    private let onClose: SignalCloseHandler
    private var closeNotified = false
    private var heartbeat: Scheduled<Void>?
    private var sincePong: TimeAmount = .nanoseconds(0)

    init(
        connection: SignalConnection, limits: ServerLimits, onText: @escaping SignalTextHandler,
        onClose: @escaping SignalCloseHandler = { _ in }
    ) {
        self.connection = connection
        self.limits = limits
        self.onText = onText
        self.onClose = onClose
    }

    private func notifyClosed() {
        guard !closeNotified else { return }
        closeNotified = true
        onClose(connection)
    }

    func handlerAdded(context: ChannelHandlerContext) {
        let loop = context.eventLoop.assumeIsolated()
        let channel = context.channel
        connection.setHelloTimer(loop.scheduleTask(in: limits.helloTimeout) {
            Self.sendCloseThenClose(channel: channel, code: .policyViolation)
        })
        scheduleHeartbeat(context: context)
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        stopTimers()
        notifyClosed()
    }
    func channelInactive(context: ChannelHandlerContext) {
        stopTimers()
        notifyClosed()
        context.fireChannelInactive()
    }

    private func stopTimers() {
        heartbeat?.cancel()
        heartbeat = nil
        connection.markHello()
    }

    /// A cada `pingInterval`: fecha se o último pong passou de `pongTimeout`; senão manda ping.
    /// Conta em ticks (não lê relógio), então é determinístico em teste.
    private func scheduleHeartbeat(context: ChannelHandlerContext) {
        heartbeat = context.eventLoop.assumeIsolated().scheduleTask(in: limits.pingInterval) { [self] in
            sincePong = sincePong + limits.pingInterval
            if sincePong > limits.pongTimeout {
                context.close(promise: nil)
                return
            }
            let frame = WebSocketFrame(fin: true, opcode: .ping, data: context.channel.allocator.buffer(capacity: 0))
            context.writeAndFlush(wrapOutboundOut(frame), promise: nil)
            scheduleHeartbeat(context: context)
        }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let frame = unwrapInboundIn(data)
        switch frame.opcode {
        case .text:
            var payload = frame.unmaskedData
            guard let bytes = payload.readBytes(length: payload.readableBytes),
                let text = String(bytes: bytes, encoding: .utf8)
            else {
                Self.sendCloseThenClose(channel: context.channel, code: .dataInconsistentWithMessage)
                return
            }
            onText(text, connection)
        case .binary:
            Self.sendCloseThenClose(channel: context.channel, code: .unacceptableData)
        case .ping:
            let pong = WebSocketFrame(fin: true, opcode: .pong, data: frame.unmaskedData)
            context.writeAndFlush(wrapOutboundOut(pong), promise: nil)
        case .pong:
            sincePong = .nanoseconds(0)
        case .connectionClose:
            let channel = context.channel
            context.writeAndFlush(wrapOutboundOut(WebSocketFrame(fin: true, opcode: .connectionClose, data: frame.unmaskedData)))
                .whenComplete { _ in channel.close(promise: nil) }
        default:
            Self.sendCloseThenClose(channel: context.channel, code: .protocolError)
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        // Frame grande demais ou fragmentação abusiva (agregador): 1009 e fecha.
        Self.sendCloseThenClose(channel: context.channel, code: .messageTooLarge)
    }

    /// Envia close com o código e fecha o canal; se o cliente não fechar em 1 s, fecha à força.
    static func sendCloseThenClose(channel: any Channel, code: WebSocketErrorCode) {
        var buf = channel.allocator.buffer(capacity: 2)
        buf.write(webSocketErrorCode: code)
        let frame = WebSocketFrame(fin: true, opcode: .connectionClose, data: buf)
        channel.writeAndFlush(frame).whenComplete { _ in channel.close(promise: nil) }
    }
}
