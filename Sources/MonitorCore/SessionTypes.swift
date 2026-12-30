import Foundation

public enum SessionPhase: String, Sendable, Equatable {
    case idle = "IDLE"
    case sourceReady = "SOURCE_READY"
    case negotiating = "NEGOTIATING"
    case streaming = "STREAMING"
    case stopping = "STOPPING"
}

/// Como fechar o socket: 1000 (normal) ou 1008 (violação de política, com o `error` já enviado).
public enum SessionClose: Sendable, Equatable {
    case normal
    case policyViolation
}

/// O que o protocolo precisa de uma conexão WebSocket (implementada pelo `SignalConnection` do MonitorNet).
public protocol SessionConnection: AnyObject, Sendable {
    var id: String { get }
    var ip: String { get }
    func send(text: String)
    func close(_ kind: SessionClose)
    /// O receptor falou o suficiente para cancelar o timeout de hello.
    func markHello()
    /// Pareado: libera a vaga de socket não autenticado.
    func markAuthenticated()
}

public struct SessionSource: Equatable, Sendable {
    public let kind: String
    public let width: Int
    public let height: Int

    public init(kind: String, width: Int, height: Int) {
        self.kind = kind
        self.width = width
        self.height = height
    }
}

public struct SessionErrorInfo: Equatable, Sendable {
    public let code: SignalReason
    public let message: String
}

public struct SessionPendingRequest: Equatable, Sendable {
    public let ip: String
    public let userAgent: String
}

/// Estado para a UI. O PIN vem mascarado em qualquer descrição; só `pin.reveal()` mostra os dígitos.
public struct SessionPublicState: Equatable, Sendable {
    public let pin: PairingPIN?
    public let pending: SessionPendingRequest?
    public let paired: Bool
    public let phase: SessionPhase
    public let source: SessionSource?
    public let lastError: SessionErrorInfo?
    /// The remembered device that is connected right now (a session is up); nil otherwise.
    public var activeDeviceId: String? = nil
}

/// Linha de log estruturada. Nunca carrega PIN, texto de requisição nem user agent.
public struct SessionLogEvent: Sendable {
    public enum Level: String, Sendable { case info, warn }

    public let time: Date
    public let level: Level
    public let event: String
    public let phase: String
    public let code: String?
    public let details: [String: String]

    public init(
        time: Date = Date(), level: Level, event: String, phase: String, code: String? = nil,
        details: [String: String] = [:]
    ) {
        self.time = time
        self.level = level
        self.event = event
        self.phase = phase
        self.code = code
        self.details = details
    }

    public func jsonLine() -> Data {
        var object: [String: Any] = [
            "ts": ISO8601DateFormatter().string(from: time), "level": level.rawValue, "event": event,
            "state": phase, "details": details,
        ]
        if let code { object["code"] = code }
        var data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        data.append(0x0A)
        return data
    }
}
