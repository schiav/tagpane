import NIOCore
import NIOHTTP1

public enum UpgradeVerdict: Equatable, Sendable {
    public enum Reason: Equatable, Sendable { case origin, host }
    case allowed
    case notFound
    case forbidden(Reason)

    public var status: Int {
        switch self {
        case .allowed: return 101
        case .notFound: return 404
        case .forbidden: return 403
        }
    }
}

/// Upgrade só em `/signal`, com Origin and Host from the identity list (`checkUpgrade` de `protocol.cjs`):
/// rota → 404, Origin → 403, Host → 403, nessa ordem.
public enum UpgradeCheck {
    public static let path = "/signal"

    public static func verify(path: String, origin: String?, host: String?, identity: ServerIdentity) -> UpgradeVerdict {
        guard path == Self.path else { return .notFound }
        guard identity.isAllowedOrigin(origin) else { return .forbidden(.origin) }
        guard identity.isAllowedHost(host) else { return .forbidden(.host) }
        return .allowed
    }

    static func verify(head: HTTPRequestHead, identity: ServerIdentity) -> UpgradeVerdict {
        verify(
            path: RouteTable.pathOnly(head.uri),
            origin: head.headers.singleValue("Origin"),
            host: head.headers.singleValue("Host"),
            identity: identity)
    }

    /// O request é um pedido de upgrade WebSocket?
    static func isWebSocketUpgrade(_ head: HTTPRequestHead) -> Bool {
        head.headers[canonicalForm: "upgrade"].contains { $0.lowercased() == "websocket" }
    }
}

extension HTTPHeaders {
    /// Valor único do header; ausente ou repetido vira `nil` (não casa com nada).
    func singleValue(_ name: String) -> String? {
        let all = self[name]
        return all.count == 1 ? all[0] : nil
    }
}
