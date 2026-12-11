import NIOConcurrencyHelpers
import NIOCore

/// Limites e timeouts do transporte (R8, condição do Sentinel: classe de DoS dos CVEs do NIO).
/// Os valores de WS/hello/ping vêm de `CONFIG` em `src/config.cjs` da POC (commit c57e71d).
public struct ServerLimits: Sendable, Equatable {
    /// Maior campo de header (nome + valor).
    public var maxHeaderFieldBytes = 8 * 1024
    /// Soma de todos os headers de uma requisição.
    public var maxHeaderListBytes = 16 * 1024
    public var maxHeaderFieldCount = 64
    /// Alvo da requisição (request-target).
    public var maxURIBytes = 2 * 1024
    /// O servidor só serve GET; qualquer corpo acima disto vira 413.
    public var maxBodyBytes = 1024
    /// Prazo, sem renovação por bytes recebidos, para a requisição completa chegar (inclui o
    /// handshake TLS) e para a próxima chegar numa conexão keep-alive. Cobre slowloris.
    public var requestTimeout: TimeAmount = .seconds(10)
    /// `helloTimeoutMs` da POC.
    public var helloTimeout: TimeAmount = .milliseconds(5_000)
    /// `wsPingIntervalMs` / `wsPongTimeoutMs` da POC.
    public var pingInterval: TimeAmount = .milliseconds(10_000)
    public var pongTimeout: TimeAmount = .milliseconds(20_000)
    /// `maxWsMessageBytes` da POC: tamanho máximo do frame e da mensagem agregada.
    public var maxWsMessageBytes = 131_072
    /// `maxUnauthSockets` da POC.
    public var maxUnauthSockets = 8
    /// Conexões TCP simultâneas (TLS incluso), autenticadas ou não.
    public var maxConnections = 64
    /// M1 (Sentinel R-C): teto POR IP de origem; o teto global sozinho deixa um host da LAN esgotar as vagas.
    public var maxUnauthSocketsPerIP = 2
    public var maxConnectionsPerIP = 8

    public init() {}

    public static let `default` = ServerLimits()
}

/// Contador de vagas limitado e seguro entre threads. `acquire()` devolve um token que
/// libera a vaga uma única vez (idempotente).
public final class SlotGate: Sendable {
    private let max: Int
    private let used = NIOLockedValueBox<Int>(0)

    public init(max: Int) { self.max = max }

    public var count: Int { used.withLockedValue { $0 } }
    public var isFull: Bool { count >= max }

    public func acquire() -> SlotToken? {
        let ok = used.withLockedValue { n -> Bool in
            guard n < max else { return false }
            n += 1
            return true
        }
        return ok ? SlotToken { [self] in releaseOne() } : nil
    }

    fileprivate func releaseOne() { used.withLockedValue { $0 -= 1 } }
}

/// Vagas limitadas por chave (o IP de origem). Entradas zeradas somem do dicionário.
public final class KeyedSlotGate: Sendable {
    private let max: Int
    private let used = NIOLockedValueBox<[String: Int]>([:])

    public init(maxPerKey: Int) { self.max = maxPerKey }

    public func count(_ key: String) -> Int { used.withLockedValue { $0[key] ?? 0 } }
    public func isFull(_ key: String) -> Bool { count(key) >= max }

    public func acquire(_ key: String) -> SlotToken? {
        let ok = used.withLockedValue { m -> Bool in
            let n = m[key] ?? 0
            guard n < max else { return false }
            m[key] = n + 1
            return true
        }
        guard ok else { return nil }
        return SlotToken { [self] in
            used.withLockedValue { m in
                let n = (m[key] ?? 1) - 1
                m[key] = n > 0 ? n : nil
            }
        }
    }
}

/// Admissão de conexões TCP: teto global E teto por IP de origem. Uma vaga só (token composto).
public struct ConnectionAdmission: Sendable {
    let global: SlotGate
    let perIP: KeyedSlotGate

    public init(limits: ServerLimits) {
        global = SlotGate(max: limits.maxConnections)
        perIP = KeyedSlotGate(maxPerKey: limits.maxConnectionsPerIP)
    }

    public func admit(ip: String) -> SlotToken? { SlotToken.both(global.acquire(), perIP.acquire(ip)) }
}

public final class SlotToken: Sendable {
    private let onRelease: @Sendable () -> Void
    private let released = NIOLockedValueBox<Bool>(false)

    fileprivate init(onRelease: @escaping @Sendable () -> Void) { self.onRelease = onRelease }

    /// Token único para duas vagas; se uma faltar, devolve a outra e responde `nil`.
    static func both(_ a: SlotToken?, _ b: SlotToken?) -> SlotToken? {
        guard let a, let b else {
            a?.release()
            b?.release()
            return nil
        }
        return SlotToken { a.release(); b.release() }
    }

    public func release() {
        let first = released.withLockedValue { r -> Bool in
            defer { r = true }
            return !r
        }
        if first { onRelease() }
    }
}
