import Foundation

extension SessionController {
    enum EntryState { case new, pending, session, ended }

    struct Entry: Sendable {
        let conn: any SessionConnection
        var state = EntryState.new
        var userAgent = ""
        var remember = false
        /// Set for a session opened by `resume` or after a credential was issued (revocation target).
        var deviceId: String?
        var sessionID: String?
        var receiverReady = false
        var offerSent = false
        var answered = false
        var playing = false
        var statsGate = StatsGate()
        var stopped: [String] = []
        var limiter = MessageRateLimiter()
        var inputLimiter = MessageRateLimiter(limit: RemoteInput.ratePerSecond)
        var inputFloodLimiter = MessageRateLimiter(limit: RemoteInput.floodPerSecond)
        /// Gestures accepted in this session (only the count is ever logged).
        var gestures = 0
        /// Touch was turned off during this session: gestures already in flight keep the input budget.
        var touchRevoked = false
        /// The system stopped accepting injected events; cleared by turning touch on again.
        var inputUnavailable = false
        var closing = false
        var gone = false
    }

    struct State: Sendable {
        var pairing: Pairing
        var devices: DeviceRegistry
        var entries: [String: Entry] = [:]
        var phase = SessionPhase.idle
        var source: SessionSource?
        var lastError: SessionErrorInfo?
        var activeID: String?
        var negotiationDeadline: Int?
        var stopDeadline: Int?
        /// Estados públicos a entregar ao `onChange`, na ordem em que foram tirados (sob o lock).
        var outbox: [SessionPublicState] = []
        var draining = false
        /// O último estado publicado trazia um PIN válido (para detectar a expiração por relógio).
        var pinPublished = false
        /// A `resume` from the device that owns the active session, waiting for the old one to stop.
        var parkedResume: ParkedResume?
    }

    struct ParkedResume: Sendable {
        let socketID: String
        let deviceId: String
        let userAgent: String
    }
}

// MARK: - Lógica sobre o estado (sempre chamada com o lock preso)

extension SessionController.State {
    typealias Controller = SessionController

    func snapshot() -> SessionPublicState {
        let st = pairing.state
        let pending = st.pending.flatMap { p in
            entries[p.socketID].map { SessionPendingRequest(ip: p.ip, userAgent: $0.userAgent) }
        }
        return SessionPublicState(
            pin: pairing.activePIN, pending: pending, paired: st.sessionID != nil, phase: phase,
            source: source, lastError: lastError,
            activeDeviceId: st.sessionID != nil ? activeID.flatMap { entries[$0]?.deviceId } : nil)
    }

    /// Pedido pendente cujo socket ainda aceita ação (um socket que o host já mandou fechar não conta).
    func pendingEntryID() -> String? {
        pairing.state.pending.flatMap { p in
            entries[p.socketID].flatMap { $0.closing ? nil : p.socketID }
        }
    }

    mutating func setPhase(_ next: SessionPhase, _ fx: inout Controller.Effects) {
        guard next != phase else { return }
        let from = phase
        phase = next
        fx.log(.info, "state", next, details: ["from": from.rawValue, "to": next.rawValue])
    }

    /// `error` ao receptor e fechamento 1008. Idempotente por entrada.
    mutating func fail(_ id: String, _ code: SignalReason, _ fx: inout Controller.Effects) {
        guard var entry = entries[id], !entry.closing else { return }
        entry.closing = true
        entries[id] = entry
        // RC-I2: o pedido sai de pendente junto com o fechamento (não espera o `onClose`).
        if entry.state == .pending { _ = pairing.reject(socketID: id) }
        let conn = entry.conn
        fx.actions.append { conn.send(text: SignalOutbound.error(code)) }
        fx.actions.append { conn.close(.policyViolation) }
    }

    mutating func closeNormally(_ id: String, _ fx: inout Controller.Effects) {
        guard var entry = entries[id], !entry.closing else { return }
        entry.closing = true
        entries[id] = entry
        let conn = entry.conn
        fx.actions.append { conn.close(.normal) }
    }
}
