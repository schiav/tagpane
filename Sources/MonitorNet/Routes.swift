import Foundation
import NIOHTTP1

public struct Asset: Sendable {
    public let contentType: String
    public let body: [UInt8]

    public init(contentType: String, body: [UInt8]) {
        self.contentType = contentType
        self.body = body
    }
}

public struct HTTPResponse: Sendable {
    public let status: Int
    public let headers: HTTPHeaders
    public let body: [UInt8]
}

/// Tabela de rotas fechada (POC `assets.cjs` + `/healthz`): nenhum caminho vem da requisição.
public struct RouteTable: Sendable {
    /// Manifesto fixo (P40): rota, arquivo relativo ao diretório do receptor e tipo. Nenhum caminho vem da
    /// requisição; arquivo novo (ícones PNG em `/icons/`) entra aqui, um a um.
    static let files: [(route: String, file: String, type: String)] = [
        ("/", "index.html", "text/html; charset=utf-8"),
        ("/css/tokens.css", "css/tokens.css", "text/css; charset=utf-8"),
        ("/css/style.css", "css/style.css", "text/css; charset=utf-8"),
        ("/js/protocol.js", "js/protocol.js", "application/javascript; charset=utf-8"),
        ("/js/storage.js", "js/storage.js", "application/javascript; charset=utf-8"),
        ("/js/connection.js", "js/connection.js", "application/javascript; charset=utf-8"),
        ("/js/media.js", "js/media.js", "application/javascript; charset=utf-8"),
        ("/js/i18n.js", "js/i18n.js", "application/javascript; charset=utf-8"),
        ("/js/ui.js", "js/ui.js", "application/javascript; charset=utf-8"),
        ("/js/touch.js", "js/touch.js", "application/javascript; charset=utf-8"),
        ("/js/main.js", "js/main.js", "application/javascript; charset=utf-8"),
        ("/icons/apple-touch-icon-152.png", "icons/apple-touch-icon-152.png", "image/png"),
        ("/icons/apple-touch-icon-167.png", "icons/apple-touch-icon-167.png", "image/png"),
        ("/icons/startup-portrait.png", "icons/startup-portrait.png", "image/png"),
        ("/icons/startup-landscape.png", "icons/startup-landscape.png", "image/png"),
    ]
    static let healthBody = #"{"ok":true,"protocolVersion":1}"#

    private let routes: [String: Asset]

    public init(assets: [String: Asset]) {
        var r = assets
        r["/healthz"] = Asset(contentType: "application/json; charset=utf-8", body: Array(Self.healthBody.utf8))
        routes = r
    }

    /// Lê os arquivos fixos uma vez; falta de arquivo é erro.
    public init(receiverDirectory: URL) throws {
        var assets: [String: Asset] = [:]
        for f in Self.files {
            let data = try Data(contentsOf: receiverDirectory.appendingPathComponent(f.file))
            assets[f.route] = Asset(contentType: f.type, body: Array(data))
        }
        self.init(assets: assets)
    }

    public var paths: [String] { Array(routes.keys) }

    /// Mesma ordem da POC: Host (403), rota (404), método (405), 200.
    /// O caminho é comparado sem decodificar (barra final, `%2e`, `//` caem em 404); a query é descartada.
    public func respond(method: HTTPMethod, uri: String, host: String?, identity: ServerIdentity) -> HTTPResponse {
        let text = "text/plain; charset=utf-8"
        guard identity.isAllowedHost(host) else {
            return make(identity, 403, [("Content-Type", text)], "forbidden")
        }
        let path = Self.pathOnly(uri)
        guard let asset = routes[path] else {
            return make(identity, 404, [("Content-Type", text)], "not found")
        }
        guard method == .GET else {
            return make(identity, 405, [("Allow", "GET"), ("Content-Type", text)], "method not allowed")
        }
        return HTTPResponse(
            status: 200,
            headers: SecurityHeaders.headers(identity: identity, extra: [("Content-Type", asset.contentType)]),
            body: asset.body)
    }

    static func pathOnly(_ uri: String) -> String {
        uri.firstIndex(of: "?").map { String(uri[..<$0]) } ?? uri
    }

    func make(_ identity: ServerIdentity, _ status: Int, _ extra: [(String, String)], _ body: String) -> HTTPResponse {
        HTTPResponse(status: status, headers: SecurityHeaders.headers(identity: identity, extra: extra), body: Array(body.utf8))
    }

    /// Resposta de erro com os mesmos headers de segurança (usada pelo handler e pelo upgrade).
    func error(_ identity: ServerIdentity, _ status: Int, _ message: String) -> HTTPResponse {
        make(identity, status, [("Content-Type", "text/plain; charset=utf-8")], message)
    }
}
