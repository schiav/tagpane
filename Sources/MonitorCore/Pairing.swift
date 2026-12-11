import Dispatch
import Foundation

// Pareamento por PIN (porta de `src/pairing.cjs`, commit c57e71d): PIN de uso único com validade,
// tentativas limitadas por IP e globais, aprovação local e sessão presa ao socket.
// Valor puro: relógio (ms, monotônico) e aleatoriedade são injetados; produção usa
// `SystemRandomNumberGenerator`. O PIN nunca é impresso: `PairingPIN` se descreve como mascarado.

public struct PairingSettings: Sendable, Equatable {
    public var pinDigits = 6
    public var pinTTLms = 300_000
    public var approvalTimeoutMs = 60_000
    public var failuresPerIP = 5
    public var failuresGlobal = 10
    public var failureWindowMs = 60_000
    public var blockMs = 60_000

    public init() {}
    public static let `default` = PairingSettings()
}

/// Comparação em tempo constante em relação ao conteúdo: percorre sempre o maior dos dois tamanhos
/// e acumula as diferenças, sem sair no primeiro byte diferente. (O tamanho em si não é segredo.)
public func constantTimeEqual(_ a: String, _ b: String) -> Bool {
    let x = Array(a.utf8), y = Array(b.utf8)
    var diff: UInt8 = x.count == y.count ? 0 : 1
    for i in 0..<max(x.count, y.count) {
        diff |= (i < x.count ? x[i] : 0) ^ (i < y.count ? y[i] : 0)
    }
    return diff == 0
}

/// PIN de pareamento. Só `reveal()` entrega os dígitos (para a UI); `print`, interpolação, `dump` e
/// `String(reflecting:)` mostram máscara, então um log descuidado não vaza.
public struct PairingPIN: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let digits: String

    init(digits: String) { self.digits = digits }

    public func reveal() -> String { digits }

    public var description: String { "PIN(\(String(repeating: "•", count: digits.count)))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }

    public static func == (lhs: PairingPIN, rhs: PairingPIN) -> Bool { constantTimeEqual(lhs.digits, rhs.digits) }
}

public struct PendingPairing: Sendable, Equatable {
    public let socketID: String
    public let ip: String
    public let startedAt: Int
}

public struct PairingState: Sendable, Equatable {
    public let pinActive: Bool
    public let pending: PendingPairing?
    public let sessionID: String?
}

public struct Pairing: Sendable {
    public typealias Clock = @Sendable () -> Int
    public typealias RandomPIN = @Sendable () -> Int
    public typealias RandomSessionID = @Sendable () -> String

    private let settings: PairingSettings
    private let now: Clock
    private let randomPIN: RandomPIN
    private let randomSessionID: RandomSessionID

    private var pin: PairingPIN?
    private var expiresAt = 0
    private var pending: PendingPairing?
    private var session: (id: String, socketID: String)?
    private var blockedUntil = 0
    private var failsByIP: [String: [Int]] = [:]
    private var failsGlobal: [Int] = []

    /// Milissegundos de um relógio monotônico (não salta com mudança de data/hora).
    public static let monotonicMs: Clock = { continuousMs(origin: processOrigin, now: ContinuousClock.now) }

    private static let processOrigin = ContinuousClock.now

    /// Milliseconds between two `ContinuousClock` instants. Unlike `DispatchTime.uptimeNanoseconds`, that clock keeps
    /// counting while the Mac sleeps, so a PIN cannot outlive its validity by sleeping (plan §3.7).
    public static func continuousMs(origin: ContinuousClock.Instant, now: ContinuousClock.Instant) -> Int {
        let d = origin.duration(to: now)
        return Int(d.components.seconds) * 1000 + Int(d.components.attoseconds / 1_000_000_000_000_000)
    }

    /// Sorteio uniforme em 0..<10^6 com o gerador do sistema (sem viés de módulo).
    public static let systemRandomPIN: RandomPIN = {
        var g = SystemRandomNumberGenerator()
        return Int.random(in: 0..<1_000_000, using: &g)
    }

    /// 128 bits do gerador do sistema, em 32 hexadecimais minúsculos.
    public static let systemRandomSessionID: RandomSessionID = {
        var g = SystemRandomNumberGenerator()
        return String(format: "%016llx%016llx", g.next() as UInt64, g.next() as UInt64)
    }

    public init(
        settings: PairingSettings = .default,
        now: @escaping Clock = Pairing.monotonicMs,
        randomPIN: @escaping RandomPIN = Pairing.systemRandomPIN,
        randomSessionID: @escaping RandomSessionID = Pairing.systemRandomSessionID
    ) {
        self.settings = settings
        self.now = now
        self.randomPIN = randomPIN
        self.randomSessionID = randomSessionID
    }

    // MARK: PIN

    @discardableResult
    public mutating func generatePin() -> PairingPIN {
        let text = String(randomPIN())
        let digits = String(repeating: "0", count: max(0, settings.pinDigits - text.count)) + text
        let new = PairingPIN(digits: digits)
        pin = new
        expiresAt = now() + settings.pinTTLms
        return new
    }

    /// PIN que ainda vale (existe e não passou da validade); `nil` caso contrário. Para a UI.
    public var activePIN: PairingPIN? {
        guard let pin, now() < expiresAt else { return nil }
        return pin
    }

    private mutating func invalidatePin() { pin = nil }

    // MARK: Falhas e bloqueio

    private mutating func registerFailure(ip: String) -> SignalReason {
        let t = now()
        let cutoff = t - settings.failureWindowMs
        failsGlobal = failsGlobal.filter { $0 > cutoff }
        failsGlobal.append(t)
        var list = (failsByIP[ip] ?? []).filter { $0 > cutoff }
        list.append(t)
        failsByIP[ip] = list
        if list.count >= settings.failuresPerIP || failsGlobal.count >= settings.failuresGlobal {
            blockedUntil = t + settings.blockMs
            invalidatePin()
            return .rateLimited
        }
        return .authFailed
    }

    // MARK: Fluxo

    /// Timeout de aprovação: libera o slot e exige novo PIN. `true` se expirou agora.
    @discardableResult
    public mutating func tick() -> Bool {
        if let p = pending, now() - p.startedAt >= settings.approvalTimeoutMs {
            pending = nil
            invalidatePin()
            return true
        }
        return false
    }

    /// Candidato do iPad. Sucesso = `pair-pending` (aguarda aprovação local).
    /// B5: `BUSY` só depois de o PIN conferir. Quem não prova o PIN recebe `AUTH_FAILED`/`RATE_LIMITED`,
    /// então um cliente não autenticado não descobre que há pedido ou sessão em andamento.
    public mutating func submit(socketID: String, ip: String, candidate: String) -> Result<Void, SignalReason> {
        tick()
        if now() < blockedUntil { return .failure(.rateLimited) }
        // Compara sempre, mesmo sem PIN, para não variar o caminho pelo estado do PIN.
        let reference = pin?.reveal() ?? String(repeating: "0", count: settings.pinDigits)
        let equal = constantTimeEqual(candidate, reference)
        guard pin != nil, now() < expiresAt, equal else { return .failure(registerFailure(ip: ip)) }
        if session != nil || pending != nil { return .failure(.busy) }
        pending = PendingPairing(socketID: socketID, ip: ip, startedAt: now())
        return .success(())
    }

    /// `true` while the IP/global failure limiter is blocking new attempts (PIN or `resume`).
    public var isBlocked: Bool { now() < blockedUntil }

    /// Counts a failed authentication (wrong PIN, bad `resume`) in the shared per-IP and global limiter.
    /// Returns `RATE_LIMITED` when this failure trips the block, `AUTH_FAILED` otherwise.
    public mutating func recordFailure(ip: String) -> SignalReason { registerFailure(ip: ip) }

    /// Session for an already-authenticated remembered device: no PIN, no approval.
    /// `BUSY` when a request is pending or a session is active.
    public mutating func beginTrustedSession(socketID: String) -> Result<String, SignalReason> {
        tick()
        if session != nil || pending != nil { return .failure(.busy) }
        let id = randomSessionID()
        session = (id, socketID)
        return .success(id)
    }

    /// Aprovação local: consome o PIN e prende a sessão a este socket. Devolve o `sessionId`.
    public mutating func approve(socketID: String) -> Result<String, SignalReason> {
        tick()
        guard let p = pending, p.socketID == socketID else { return .failure(.authFailed) }
        pending = nil
        invalidatePin()
        let id = randomSessionID()
        session = (id, socketID)
        return .success(id)
    }

    public mutating func reject(socketID: String) -> Result<Void, SignalReason> {
        guard let p = pending, p.socketID == socketID else { return .failure(.authFailed) }
        pending = nil
        invalidatePin()
        return .success(())
    }

    public mutating func renewPin() -> Result<PairingPIN, SignalReason> {
        tick()
        if pending != nil || session != nil { return .failure(.busy) }
        return .success(generatePin())
    }

    public func validateSession(socketID: String, sessionID: String) -> Result<Void, SignalReason> {
        guard let s = session, s.socketID == socketID, constantTimeEqual(s.id, sessionID) else {
            return .failure(.authFailed)
        }
        return .success(())
    }

    public mutating func endSession(_ sessionID: String?) {
        if let s = session, s.id == sessionID { session = nil }
        invalidatePin()
    }

    public var state: PairingState {
        PairingState(pinActive: pin != nil, pending: pending, sessionID: session?.id)
    }
}
