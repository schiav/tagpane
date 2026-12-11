import NIOCore
import NIOHTTP1
import NIOWebSocket

/// Handler HTTP/1.1 do servidor: rotas fechadas, limites de URI/corpo e prazo por requisição.
/// Só vê requisições que o upgrader WS não aceitou (inclusive upgrades recusados).
final class MonitorHTTPHandler: ChannelInboundHandler, RemovableChannelHandler {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    static let name = "monitor-http"

    private let env: PipelineEnvironment
    private var head: HTTPRequestHead?
    private var pending: HTTPResponse?
    private var bodyBytes = 0
    private var finished = false      // já respondeu (erro) e vai fechar: ignora o resto
    private var deadline: Scheduled<Void>?

    init(environment: PipelineEnvironment) { env = environment }

    func handlerAdded(context: ChannelHandlerContext) { armDeadline(context) }
    func handlerRemoved(context: ChannelHandlerContext) { disarmDeadline() }
    func channelInactive(context: ChannelHandlerContext) {
        disarmDeadline()
        context.fireChannelInactive()
    }

    /// Prazo fixo para a requisição completa; bytes recebidos NÃO renovam (slowloris).
    private func armDeadline(_ context: ChannelHandlerContext) {
        disarmDeadline()
        deadline = context.eventLoop.assumeIsolated().scheduleTask(in: env.limits.requestTimeout) {
            context.close(promise: nil)
        }
    }

    private func disarmDeadline() {
        deadline?.cancel()
        deadline = nil
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard !finished else { return }
        switch unwrapInboundIn(data) {
        case .head(let h):
            head = h
            bodyBytes = 0
            pending = nil
            handleHead(h, context: context)
        case .body(let buf):
            bodyBytes += buf.readableBytes
            if bodyBytes > env.limits.maxBodyBytes, !finished, let h = head {
                reject(context, h, 413, "payload too large")
            }
        case .end:
            guard !finished, let h = head, let response = pending else { return }
            let keep = h.isKeepAlive
            write(context, h, response, close: !keep)
            head = nil
            pending = nil
            if keep { armDeadline(context) }
        }
    }

    private func handleHead(_ h: HTTPRequestHead, context: ChannelHandlerContext) {
        let l = env.limits
        if h.uri.utf8.count > l.maxURIBytes { return reject(context, h, 414, "uri too long") }
        if h.headers.count > l.maxHeaderFieldCount { return reject(context, h, 431, "headers too large") }
        if let cl = h.headers.singleValue("Content-Length") {
            guard let n = Int(cl), n >= 0 else { return reject(context, h, 400, "bad request") }
            if n > l.maxBodyBytes { return reject(context, h, 413, "payload too large") }
        } else if h.headers[canonicalForm: "content-length"].count > 1 {
            return reject(context, h, 400, "bad request")
        }
        if UpgradeCheck.isWebSocketUpgrade(h) {
            // O upgrader recusou (ou o pedido é malformado); aqui só decidimos o status.
            let verdict = UpgradeCheck.verify(head: h, identity: env.identity)
            switch verdict {
            case .allowed:
                let busy = env.unauthBusy(ip: context.remoteAddress?.ipAddress ?? "desconhecido")
                return reject(context, h, busy ? 503 : 400, busy ? "busy" : "bad request")
            case .notFound, .forbidden:
                return reject(context, h, verdict.status, verdict == .notFound ? "not found" : "forbidden")
            }
        }
        pending = env.routes.respond(
            method: h.method, uri: h.uri, host: h.headers.singleValue("Host"), identity: env.identity)
    }

    /// Erro que fecha a conexão (corpo não lido ou pedido inválido).
    private func reject(_ context: ChannelHandlerContext, _ h: HTTPRequestHead, _ status: Int, _ message: String) {
        finished = true
        disarmDeadline()
        write(context, h, env.routes.error(env.identity, status, message), close: true)
    }

    private func write(_ context: ChannelHandlerContext, _ h: HTTPRequestHead, _ r: HTTPResponse, close: Bool) {
        var headers = r.headers
        headers.replaceOrAdd(name: "Content-Length", value: String(r.body.count))
        if close { headers.replaceOrAdd(name: "Connection", value: "close") }
        let resHead = HTTPResponseHead(version: h.version, status: HTTPResponseStatus(statusCode: r.status), headers: headers)
        context.write(wrapOutboundOut(.head(resHead)), promise: nil)
        if !r.body.isEmpty {
            var buf = context.channel.allocator.buffer(capacity: r.body.count)
            buf.writeBytes(r.body)
            context.write(wrapOutboundOut(.body(.byteBuffer(buf))), promise: nil)
        }
        let done = context.writeAndFlush(wrapOutboundOut(.end(nil)))
        if close {
            let channel = context.channel
            done.whenComplete { _ in channel.close(promise: nil) }
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: any Error) {
        // Quando o upgrader recusa o pedido, o NIO propaga `NIOWebSocketUpgradeError` ANTES de
        // entregar o request a este handler. Fechar aqui cortaria a resposta 403/404/503.
        if error is NIOWebSocketUpgradeError || error is HTTPServerUpgradeErrors { return }
        // B6: erro do decoder HTTP → 400 com os headers de segurança (o handler padrão do NIO não os envia).
        // Só se ainda não respondemos nada; o decoder fecha o canal em seguida.
        if error is HTTPParserError, !finished {
            finished = true
            disarmDeadline()
            write(context, HTTPRequestHead(version: .http1_1, method: .GET, uri: "/"),
                  env.routes.error(env.identity, 400, "bad request"), close: true)
            return
        }
        context.close(promise: nil)
    }
}
