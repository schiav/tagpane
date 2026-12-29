import Foundation
import os

// Sessão (porta do subconjunto de `src/session.cjs` da POC, commit c57e71d): pareamento por PIN +
// protocolo WSS + fases IDLE → SOURCE_READY → NEGOTIATING → STREAMING → STOPPING → IDLE.
//
// S07: pareamento até "aprovado" (NEGOTIATING). S08a: mensagens de mídia. A offer NÃO é gerada aqui:
// o controlador avisa `onReceiverReady(sessionID)` e quem tem a libwebrtc (S08b) chama `sendOffer`.
// `answer` válida (SdpInfo) chega por `onAnswer`; `playing` leva NEGOTIATING → STREAMING.
//
// Thread-safety: o estado fica atrás de um lock; callbacks de rede (event loops do NIO) e a UI
// (main actor) chamam de qualquer thread. Os efeitos colaterais (enviar, fechar, logar, notificar)
// rodam DEPOIS de soltar o lock, para um callback nunca reentrar no controlador com o lock preso.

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

public final class SessionController: Sendable {
    // MARK: Estado (sob lock)

    fileprivate enum EntryState { case new, pending, session, ended }

    fileprivate struct Entry: Sendable {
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

    fileprivate struct State: Sendable {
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

    fileprivate struct ParkedResume: Sendable {
        let socketID: String
        let deviceId: String
        let userAgent: String
    }

    /// Efeitos colaterais acumulados sob o lock e executados fora dele.
    fileprivate struct Effects {
        var actions: [@Sendable () -> Void] = []
        var logs: [SessionLogEvent] = []
        var changed = false
    }

    private let lock: OSAllocatedUnfairLock<State>
    private let now: Pairing.Clock
    private let negotiationTimeoutMs: Int?
    /// P32: versão do receptor que o host serve; `nil` desliga a checagem (testes, `monitor-serve`).
    private let receiverVersion: String?
    private let rendererStopWaitMs: Int
    private let fallbackProfileLevelID: String?
    private let readyHook: @Sendable (String) -> Void
    private let answerHook: @Sendable (String, NegotiatedH264, String) -> Void
    private let inputHook: @Sendable (RemoteInput) -> Void
    private let inputAvailableProbe: @Sendable () -> Bool
    private let inputDiscardHook: @Sendable () -> Void
    private let logSink: @Sendable (SessionLogEvent) -> Void
    private let onChange: @Sendable (SessionPublicState) -> Void
    private let deviceDelivery: DeviceSnapshotDelivery
    private let snapshotCounter = OSAllocatedUnfairLock(initialState: 0)

    /// `negotiationTimeoutMs`: `nil` no S07 (sem vídeo, a sessão fica "pareada, aguardando vídeo" até
    /// alguém encerrar); o S08 passa o `firstFrameTimeoutMs` (20 s) da POC.
    public init(
        pairing: Pairing = Pairing(),
        devices: DeviceRegistry = DeviceRegistry(),
        now: @escaping Pairing.Clock = Pairing.monotonicMs,
        negotiationTimeoutMs: Int? = nil,
        receiverVersion: String? = nil,
        rendererStopWaitMs: Int = 1_000,
        fallbackProfileLevelID: String? = nil,
        onReceiverReady: @escaping @Sendable (_ sessionID: String) -> Void = { _ in },
        onAnswer: @escaping @Sendable (_ sessionID: String, _ negotiated: NegotiatedH264, _ sdp: String) -> Void = { _, _, _ in },
        /// `onInput` and `onInputDiscarded` run under the state lock, so a revocation can never be overtaken by an
        /// earlier gesture: they must only enqueue and never call back into the controller.
        onInput: @escaping @Sendable (RemoteInput) -> Void = { _ in },
        /// Silent check (never prompts) that the system will accept injected events.
        inputAvailable: @escaping @Sendable () -> Bool = { true },
        onInputDiscarded: @escaping @Sendable () -> Void = {},
        log: @escaping @Sendable (SessionLogEvent) -> Void = { _ in },
        onChange: @escaping @Sendable (SessionPublicState) -> Void = { _ in },
        onDevicesChanged: @escaping @Sendable (DeviceRegistry) -> Void = { _ in }
    ) {
        self.lock = OSAllocatedUnfairLock(initialState: State(pairing: pairing, devices: devices))
        self.now = now
        self.negotiationTimeoutMs = negotiationTimeoutMs
        self.receiverVersion = receiverVersion
        self.rendererStopWaitMs = rendererStopWaitMs
        self.fallbackProfileLevelID = fallbackProfileLevelID
        self.readyHook = onReceiverReady
        self.answerHook = onAnswer
        self.inputHook = onInput
        self.inputAvailableProbe = inputAvailable
        self.inputDiscardHook = onInputDiscarded
        self.logSink = log
        self.onChange = onChange
        self.deviceDelivery = DeviceSnapshotDelivery(hook: onDevicesChanged)
    }

    // MARK: API pública

    public func onOpen(_ conn: any SessionConnection) {
        lock.withLockUnchecked { $0.entries[conn.id] = Entry(conn: conn) }
    }

    public func onText(_ text: String, from conn: any SessionConnection) {
        run { s, fx, t in s.handleMessage(text, from: conn.id, t, &fx, self) }
    }

    public func onClose(_ conn: any SessionConnection) {
        run { s, fx, t in
            guard var entry = s.entries[conn.id], !entry.gone else { return }
            entry.gone = true
            s.entries[conn.id] = entry
            if s.parkedResume?.socketID == conn.id { s.parkedResume = nil }
            if entry.state == .pending {
                _ = s.pairing.reject(socketID: conn.id)
            } else if entry.state == .session {
                // Antes de remover a entrada: o encerramento precisa do sessionId dela.
                s.beginStop(.connectionLost, fromReceiver: false, socketGone: true, t, &fx, self)
            }
            s.entries[conn.id] = nil
            fx.changed = true
        }
    }

    /// Aprovação local do pedido pendente (menu "Aprovar").
    public func approve() -> Result<Void, SignalReason> {
        run { s, fx, t in
            s.tick(t, &fx, self)
            guard let id = s.pendingEntryID() else { return .failure(.authFailed) }
            switch s.pairing.approve(socketID: id) {
            case .failure(let code): return .failure(code)
            case .success(let sessionID):
                s.entries[id]?.state = .session
                s.entries[id]?.sessionID = sessionID
                s.activeID = id
                if let conn = s.entries[id]?.conn {
                    // F-RM4/S2: the iPad is told when the device limit keeps it from being remembered.
                    let limited = s.entries[id]?.remember == true && s.devices.isFull
                    fx.actions.append { conn.markAuthenticated() }
                    fx.actions.append { conn.send(text: SignalOutbound.paired(sessionId: sessionID, rememberLimit: limited)) }
                }
                if s.entries[id]?.remember == true { s.issueCredential(for: id, &fx, self) }
                s.setPhase(.negotiating, &fx)
                s.negotiationDeadline = negotiationTimeoutMs.map { t + $0 }
                fx.log(.info, "approved", s.phase)
                fx.changed = true
                return .success(())
            }
        }
    }

    /// Recusa local (menu "Recusar"): o iPad recebe `USER_REJECTED` e o PIN antigo deixa de valer.
    public func reject() -> Result<Void, SignalReason> {
        run { s, fx, t in
            s.tick(t, &fx, self)
            guard let id = s.pendingEntryID() else { return .failure(.authFailed) }
            if case .failure(let code) = s.pairing.reject(socketID: id) { return .failure(code) }
            fx.log(.info, "rejected", s.phase, code: .userRejected)
            s.fail(id, .userRejected, &fx)
            fx.changed = true
            return .success(())
        }
    }

    /// Menu "Novo PIN": só com a fonte pronta e sem pedido pendente ou sessão.
    public func renewPin() -> Result<PairingPIN, SignalReason> {
        run { s, fx, _ in
            guard s.phase == .sourceReady else { return .failure(.busy) }
            let r = s.pairing.renewPin()
            if case .success = r { fx.changed = true }
            return r
        }
    }

    /// IDLE → SOURCE_READY: gera o PIN. No S07 a "fonte" é só o par fixo de pareamento (vídeo é o S08).
    public func sourceReady(_ source: SessionSource) -> Result<Void, SignalReason> {
        run { s, fx, _ in
            guard s.phase == .idle else { return .failure(.busy) }
            s.source = source
            s.lastError = nil
            s.setPhase(.sourceReady, &fx)
            s.pairing.generatePin()
            fx.log(.info, "source-ready", s.phase, details: ["kind": source.kind, "width": "\(source.width)", "height": "\(source.height)"])
            fx.changed = true
            return .success(())
        }
    }

    /// Ponto de injeção do S08b: envia a offer gerada pela libwebrtc ao receptor. Só depois do
    /// `receiver-ready`, uma vez, para a sessão ativa e com a offer válida (`SdpInfo.validateOffer`).
    /// Offer inválida é falha do host: nada é enviado e a sessão encerra com o motivo (stop ao receptor).
    public func sendOffer(sessionID: String, sdp: String) -> Result<Void, SignalReason> {
        run { s, fx, t in s.sendOffer(sessionID: sessionID, sdp: sdp, t, &fx, self) }
    }

    /// Encerra a sessão ou o pedido pendente por ação do usuário.
    /// `reason`: `.userStop` (padrão) ou o código real da falha (F-RD/M3), que vai ao iPad no `stop` e à UI.
    public func stopSession(reason: SignalReason = .userStop) {
        run { s, fx, t in s.beginStop(reason, fromReceiver: false, socketGone: false, t, &fx, self) }
    }

    /// O renderer/pipeline confirmou que parou (S08). No S07 o prazo de `tick` faz o mesmo.
    public func confirmStopped() {
        run { s, fx, t in s.finishStop(t, &fx, self) }
    }

    /// Forgets a remembered device (menu "Esquecer"). If it is the active session, the session ends
    /// with `DEVICE_REVOKED`. `false` when the id is unknown.
    @discardableResult
    public func revokeDevice(deviceId: String) -> Bool {
        run { s, fx, t in
            guard s.devices.revoke(deviceId: deviceId) else { return false }
            fx.persistDevices(s.devices, self)
            fx.log(.info, "device-revoked", s.phase, details: ["deviceId": String(deviceId.prefix(8))])
            // F-RM4/D2: a resume parked for this device must not outlive its credential.
            if let p = s.parkedResume, p.deviceId == deviceId {
                s.parkedResume = nil
                s.fail(p.socketID, .deviceRevoked, &fx)
            }
            if let aid = s.activeID, s.entries[aid]?.deviceId == deviceId {
                s.beginStop(.deviceRevoked, fromReceiver: false, socketGone: false, t, &fx, self)
            }
            return true
        }
    }

    /// Lets one remembered device click and scroll on its own display. Local user action only: no network or
    /// protocol path may call this. `false` when the id is unknown.
    @discardableResult
    public func setTouchControl(deviceId: String, allowed: Bool) -> Bool {
        run { s, fx, _ in
            let was = s.devices.allowsTouch(deviceId: deviceId)
            guard s.devices.setTouchControl(deviceId: deviceId, allowed: allowed) else { return false }
            guard was != allowed else { return true }
            fx.persistDevices(s.devices, self)
            fx.log(.info, "input-control", s.phase,
                details: ["deviceId": String(deviceId.prefix(8)), "enabled": "\(allowed)"])
            fx.changed = true
            guard let aid = s.activeID, let entry = s.entries[aid], entry.deviceId == deviceId else { return true }
            if allowed {
                s.entries[aid]?.inputUnavailable = false
            } else {
                s.entries[aid]?.touchRevoked = true
                self.inputDiscardHook()
            }
            if s.phase == .streaming {
                let conn = entry.conn
                fx.actions.append { conn.send(text: SignalOutbound.inputState(enabled: allowed)) }
            }
            return true
        }
    }

    /// Remembered devices (no secrets: only hashes are stored).
    public func deviceList() -> [DeviceRecord] {
        lock.withLockUnchecked { $0.devices.list }
    }

    /// Relógio do controlador (timeout de aprovação, de negociação e de parada). A UI chama a cada ~250 ms.
    public func tick() {
        run { s, fx, t in s.tick(t, &fx, self) }
    }

    public func publicState() -> SessionPublicState {
        lock.withLockUnchecked { $0.snapshot() }
    }

    // MARK: Execução

    private func run<T>(_ body: (inout State, inout Effects, Int) -> T) -> T {
        var fx = Effects()
        let t = now()
        // S1: o snapshot sai do MESMO trecho sob lock que mudou o estado; a ordem de entrega é a ordem
        // de mutação, então o último estado entregue é sempre o final.
        let result = lock.withLockUnchecked { s -> T in
            let r = body(&s, &fx, t)
            if fx.changed {
                let snap = s.snapshot()
                s.pinPublished = snap.pin != nil
                s.outbox.append(snap)
            }
            return r
        }
        for e in fx.logs { logSink(e) }
        for a in fx.actions { a() }
        if fx.changed { drainOutbox() }
        return result
    }

    /// Entrega serial: uma thread por vez esvazia a fila; chamadas concorrentes ou reentrantes
    /// (o `onChange` chamando o controlador) só enfileiram e voltam.
    private func drainOutbox() {
        let mine = lock.withLockUnchecked { s -> Bool in
            if s.draining { return false }
            s.draining = true
            return true
        }
        guard mine else { return }
        while true {
            let next = lock.withLockUnchecked { s -> SessionPublicState? in
                if s.outbox.isEmpty { s.draining = false; return nil }
                return s.outbox.removeFirst()
            }
            guard let next else { return }
            onChange(next)
        }
    }

    fileprivate var negotiationTimeout: Int? { negotiationTimeoutMs }
    fileprivate var stopWait: Int { rendererStopWaitMs }
    fileprivate var fallbackProfile: String? { fallbackProfileLevelID }
    fileprivate var deviceDelivery_: DeviceSnapshotDelivery { deviceDelivery }
    fileprivate func nextDeviceSnapshotVersion() -> Int { snapshotCounter.withLock { $0 += 1; return $0 } }
    fileprivate var onReady: @Sendable (String) -> Void { readyHook }
    fileprivate var onInput: @Sendable (RemoteInput) -> Void { inputHook }
    fileprivate var inputAvailable: @Sendable () -> Bool { inputAvailableProbe }
    fileprivate var onInputDiscarded: @Sendable () -> Void { inputDiscardHook }
    fileprivate var onAnswered: @Sendable (String, NegotiatedH264, String) -> Void { answerHook }

    // MARK: Mensagens

    /// Amostra do receptor em texto (só números e o nome do codec/ICE, que já vêm limitados pelo parse).
    static func describe(_ x: StatsSample) -> [String: String] {
        func n(_ v: Double?) -> String { v.map { String($0) } ?? "null" }
        return [
            "videoWidth": "\(x.videoWidth)", "videoHeight": "\(x.videoHeight)", "framesDecoded": n(x.framesDecoded),
            "framesDropped": n(x.framesDropped), "bytesReceived": n(x.bytesReceived), "packetsLost": n(x.packetsLost),
            "fps": n(x.fps), "codec": x.codec ?? "null", "iceState": x.iceState,
        ]
    }

    /// "iPad · iOS 12.5.8" from a sanitized user agent; the generic label when it does not look like iOS.
    static func deviceLabel(userAgent ua: String) -> String {
        let device = ua.contains("iPad") ? "iPad" : (ua.contains("iPhone") ? "iPhone" : nil)
        guard let device, let range = ua.range(of: "OS ") else { return DeviceRegistry.fallbackLabel }
        let version = ua[range.upperBound...].prefix { $0.isNumber || $0 == "_" }.replacingOccurrences(of: "_", with: ".")
        return version.isEmpty ? device : "\(device) · iOS \(version)"
    }

    static func sanitizeUserAgent(_ ua: String) -> String {
        let printable = String(String.UnicodeScalarView(ua.unicodeScalars.filter { $0.value >= 0x20 && $0.value <= 0x7E }))
        let cleaned = printable.filter { !"<>&\"'`".contains($0) }
        return String(cleaned.trimmingCharacters(in: .whitespaces).prefix(120))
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

    mutating func handleMessage(_ raw: String, from id: String, _ t: Int, _ fx: inout Controller.Effects, _ c: Controller) {
        guard var entry = entries[id], !entry.closing, !entry.gone else { return }
        var gesture: (sessionID: String, input: RemoteInput)?
        if entry.state == .session, raw.utf8.count <= RemoteInput.maxMessageBytes,
            case .success(.input(let sid, let input)) = SignalProtocol.parse(raw)
        {
            if usesInputBudget(id, entry) {
                guard entries[id]?.inputFloodLimiter.allow(now: t) == true else { return fail(id, .rateLimited, &fx) }
                return handleInput(id, sessionID: sid, input, t, &fx, c)
            }
            gesture = (sid, input)
        }
        let allowed = entry.limiter.allow(now: t)
        entries[id] = entry
        guard allowed else { return fail(id, .rateLimited, &fx) }
        // Within the signaling limit a well formed gesture is never an error; `handleInput` drops it.
        if let gesture { return handleInput(id, sessionID: gesture.sessionID, gesture.input, t, &fx, c) }

        let msg: SignalMessage
        switch SignalProtocol.parse(raw) {
        case .failure(let code): return fail(id, code, &fx)
        case .success(let m): msg = m
        }

        switch entry.state {
        case .new:
            if parkedResume?.socketID == id { return fail(id, .badMessage, &fx) }
            // P32: página antiga no iPad. Antes de gastar PIN ou checar credencial (não conta no limitador).
            if let expected = c.receiverVersion {
                let caps: ReceiverCapabilities?
                switch msg {
                case .pairRequest(_, let k, _), .resume(_, _, let k): caps = k
                default: caps = nil
                }
                if let caps, caps.receiverVersion != expected {
                    fx.log(.info, "receiver-outdated", phase, code: .receiverOutdated,
                        details: ["receiverVersion": caps.receiverVersion ?? "absent"])
                    return fail(id, .receiverOutdated, &fx)
                }
            }
            if case .resume(let deviceId, let token, let caps) = msg {
                return handleResume(id, deviceId: deviceId, token: token, caps: caps, t, &fx, c)
            }
            guard case .pairRequest(let pin, let caps, let remember) = msg else {
                let ctx = orderContext(entry)
                if case .failure(let code) = SignalProtocol.checkOrder(ctx, msg) { return fail(id, code, &fx) }
                return fail(id, .authFailed, &fx)
            }
            switch pairing.submit(socketID: id, ip: entry.conn.ip, candidate: pin) {
            case .failure(let code):
                // B4: IP de origem (nunca o PIN tentado) para rastrear quem chuta PIN.
                fx.log(.warn, "pair-failed", phase, code: code, details: ["ip": entry.conn.ip])
                fail(id, code, &fx)
            case .success:
                entries[id]?.state = .pending
                entries[id]?.userAgent = Controller.sanitizeUserAgent(caps.userAgent)
                entries[id]?.remember = remember
                let conn = entry.conn
                fx.actions.append { conn.markHello() }
                fx.actions.append { conn.send(text: SignalOutbound.pairPending()) }
                // Nunca o token nem o PIN.
                fx.log(.info, "pair-pending", phase, details: [
                    "remember": remember ? "true" : "false", "receiverVersion": caps.receiverVersion ?? "absent",
                ])
                fx.changed = true
            }
        case .pending:
            fail(id, .badMessage, &fx)
        case .ended:
            return
        case .session:
            let outcome: OrderOutcome
            switch SignalProtocol.checkOrder(orderContext(entry), msg) {
            case .failure(let code): return fail(id, code, &fx)
            case .success(let o): outcome = o
            }
            let validSession: Bool
            if let sid = msg.sessionId, case .success = pairing.validateSession(socketID: id, sessionID: sid) {
                validSession = true
            } else {
                validSession = false
            }
            var isStop = false
            if case .stop = msg { isStop = true }
            if !validSession, !isStop { return fail(id, .authFailed, &fx) }
            switch msg {
            case .stop(_, let reason):
                if outcome != .idempotent, validSession {
                    beginStop(reason, fromReceiver: true, socketGone: false, t, &fx, c)
                }
                closeNormally(id, &fx)
            case .receiverReady(let sid):
                entries[id]?.receiverReady = true
                fx.log(.info, "receiver-ready", phase)
                let hook = c.onReady
                fx.actions.append { hook(sid) }
            case .answer(let sid, let sdp):
                onAnswer(id, sessionID: sid, sdp: sdp, t, &fx, c)
            case .playing(_, let width, let height):
                guard entries[id]?.playing == false else { return }
                entries[id]?.playing = true
                fx.log(.info, "playing", phase, details: ["width": "\(width)", "height": "\(height)"])
                if phase == .negotiating {
                    negotiationDeadline = nil
                    setPhase(.streaming, &fx)
                    fx.changed = true
                    if let deviceId = entry.deviceId, devices.allowsTouch(deviceId: deviceId) {
                        let conn = entry.conn, available = c.inputAvailable
                        // Without Accessibility the events would vanish silently: do not offer touch at all.
                        fx.actions.append {
                            if available() { conn.send(text: SignalOutbound.inputState(enabled: true)) }
                        }
                    }
                }
            case .stats(_, let sample):
                if entries[id]?.statsGate.allow(now: t) == true {
                    fx.log(.info, "receiver-stats", phase, details: Controller.describe(sample))
                }
            case .pairRequest, .resume, .input:
                fail(id, .badMessage, &fx)
            }
        }
    }

    /// Only the streaming session of a device that has, or had in this session, touch control skips the
    /// signaling limit: anyone else flooding `input` must be cut off like any other flood.
    func usesInputBudget(_ id: String, _ entry: Controller.Entry) -> Bool {
        guard phase == .streaming, activeID == id, let deviceId = entry.deviceId else { return false }
        return entry.touchRevoked || devices.allowsTouch(deviceId: deviceId)
    }

    /// Own rate limit. Anything not allowed is dropped, not an error: gestures already in flight when the user
    /// turns the control off are legitimate.
    mutating func handleInput(
        _ id: String, sessionID: String, _ input: RemoteInput, _ t: Int, _ fx: inout Controller.Effects, _ c: Controller
    ) {
        guard phase == .streaming, activeID == id,
            let deviceId = entries[id]?.deviceId, devices.allowsTouch(deviceId: deviceId),
            case .success = pairing.validateSession(socketID: id, sessionID: sessionID),
            entries[id]?.inputLimiter.allow(now: t) == true,
            let entry = entries[id], !entry.inputUnavailable
        else { return }
        // Accessibility may be removed mid-session and nothing reports it: the next gesture finds out.
        guard c.inputAvailable() else {
            entries[id]?.inputUnavailable = true
            let conn = entry.conn
            fx.actions.append { conn.send(text: SignalOutbound.inputState(enabled: false)) }
            fx.log(.warn, "input-unavailable", phase, details: ["deviceId": String(deviceId.prefix(8))])
            return
        }
        entries[id]?.gestures += 1
        c.onInput(input)   // under the lock on purpose, see `init`
    }

    /// `resume` as first message: remembered device, no approval. Failures share the PIN limiter.
    mutating func handleResume(
        _ id: String, deviceId: String, token: String, caps: ReceiverCapabilities, _ t: Int,
        _ fx: inout Controller.Effects, _ c: Controller
    ) {
        guard let entry = entries[id] else { return }
        let ip = entry.conn.ip
        if pairing.isBlocked {
            fx.log(.warn, "resume-failed", phase, code: .rateLimited, details: ["ip": ip])
            return fail(id, .rateLimited, &fx)
        }
        let record: DeviceRecord
        switch devices.verify(deviceId: deviceId, token: token) {
        case .failure(let error):
            let counted = pairing.recordFailure(ip: ip)
            let code: SignalReason = counted == .rateLimited ? .rateLimited : (error == .unknownDevice ? .deviceUnknown : .authFailed)
            fx.log(.warn, "resume-failed", phase, code: code, details: ["ip": ip])
            return fail(id, code, &fx)
        case .success(let r): record = r
        }
        // Authenticated from here on: `BUSY` no longer leaks anything (B5).
        // Same device, old session still open (typically a dropped Wi-Fi): the old one is replaced.
        if let aid = activeID, entries[aid]?.deviceId == record.deviceId, parkedResume == nil,
            phase == .negotiating || phase == .streaming
        {
            parkedResume = Controller.ParkedResume(
                socketID: id, deviceId: record.deviceId, userAgent: Controller.sanitizeUserAgent(caps.userAgent))
            fx.log(.info, "resume-takeover", phase, code: .replaced, details: ["deviceId": String(record.deviceId.prefix(8))])
            return beginStop(.replaced, fromReceiver: false, socketGone: false, t, &fx, c)
        }
        guard phase == .sourceReady else {
            fx.log(.warn, "resume-busy", phase, code: .busy, details: ["deviceId": String(record.deviceId.prefix(8))])
            return fail(id, .busy, &fx)
        }
        activateTrusted(id, deviceId: record.deviceId, userAgent: Controller.sanitizeUserAgent(caps.userAgent), t, &fx, c)
    }

    /// Opens the session of an authenticated remembered device on socket `id` (phase must be SOURCE_READY).
    mutating func activateTrusted(
        _ id: String, deviceId: String, userAgent: String, _ t: Int, _ fx: inout Controller.Effects, _ c: Controller
    ) {
        guard let entry = entries[id] else { return }
        switch pairing.beginTrustedSession(socketID: id) {
        case .failure(let code):
            fx.log(.warn, "resume-busy", phase, code: code, details: ["deviceId": String(deviceId.prefix(8))])
            fail(id, code, &fx)
        case .success(let sessionID):
            _ = devices.markSeen(deviceId: deviceId, ip: entry.conn.ip)
            fx.persistDevices(devices, c)
            var e = entry
            e.state = .session
            e.sessionID = sessionID
            e.deviceId = deviceId
            e.userAgent = userAgent
            entries[id] = e
            activeID = id
            let conn = e.conn
            fx.actions.append { conn.markHello() }
            fx.actions.append { conn.markAuthenticated() }
            fx.actions.append { conn.send(text: SignalOutbound.paired(sessionId: sessionID)) }
            setPhase(.negotiating, &fx)
            negotiationDeadline = c.negotiationTimeout.map { t + $0 }
            fx.log(.info, "resumed", phase, details: ["deviceId": String(deviceId.prefix(8))])
            fx.changed = true
        }
    }

    /// Issues the credential for an approved `remember: true` pairing and sends it once.
    mutating func issueCredential(for id: String, _ fx: inout Controller.Effects, _ c: Controller) {
        guard let entry = entries[id] else { return }
        switch devices.issue(label: Controller.deviceLabel(userAgent: entry.userAgent), ip: entry.conn.ip) {
        case .failure:
            fx.log(.warn, "credential-not-issued", phase, details: ["reason": "limit"])
        case .success(let cred):
            entries[id]?.deviceId = cred.deviceId
            let conn = entry.conn
            let message = SignalOutbound.credential(deviceId: cred.deviceId, token: cred.token.reveal())
            fx.actions.append { conn.send(text: message) }
            fx.persistDevices(devices, c)
            fx.log(.info, "credential-issued", phase, details: ["deviceId": String(cred.deviceId.prefix(8))])
        }
    }

    mutating func sendOffer(
        sessionID: String, sdp: String, _ t: Int, _ fx: inout Controller.Effects, _ c: Controller
    ) -> Result<Void, SignalReason> {
        guard phase == .negotiating, let aid = activeID, let entry = entries[aid], entry.state == .session,
            entry.sessionID == sessionID
        else { return .failure(.authFailed) }
        guard entry.receiverReady, !entry.offerSent, !entry.closing else { return .failure(.badMessage) }
        let summary: SdpSummary
        switch SdpInfo.validateOffer(sdp, fallbackProfileLevelID: c.fallbackProfile) {
        case .failure(let code):
            fx.log(.warn, "offer-rejected", phase, code: code)
            beginStop(code, fromReceiver: false, socketGone: false, t, &fx, c)
            return .failure(code)
        case .success(let s): summary = s
        }
        let conn = entry.conn
        fx.actions.append { conn.send(text: SignalOutbound.offer(sessionId: sessionID, sdp: sdp)) }
        entries[aid]?.offerSent = true
        // O prazo de negociação passa a contar do offer (como a POC).
        negotiationDeadline = c.negotiationTimeout.map { t + $0 }
        var details = summary.logDetails
        details["chars"] = "\(sdp.utf16.count)"
        fx.log(.info, "offer-sent", phase, details: details)
        return .success(())
    }

    mutating func onAnswer(
        _ id: String, sessionID: String, sdp: String, _ t: Int, _ fx: inout Controller.Effects, _ c: Controller
    ) {
        let allowed = [CodecSelection.constrainedBaseline] + (c.fallbackProfile.map { [$0.lowercased()] } ?? [])
        switch SdpInfo.validateAnswer(sdp, allowedProfileLevelIDs: allowed) {
        case .failure(let code):
            var details: [String: String] = [:]
            if case .success(let s) = SdpInfo.summary(of: sdp) { details = s.logDetails }
            fx.log(.warn, "answer-rejected", phase, code: code, details: details)
            beginStop(code, fromReceiver: false, socketGone: false, t, &fx, c)
        case .success(let h264):
            entries[id]?.answered = true
            var details = ["payloadType": "\(h264.payloadType)", "profile-level-id": h264.profileLevelID,
                           "packetization-mode": "\(h264.packetizationMode)"]
            if case .success(let s) = SdpInfo.summary(of: sdp) { details = details.merging(s.logDetails) { a, _ in a } }
            fx.log(.info, "answer", phase, details: details)
            let hook = c.onAnswered
            fx.actions.append { hook(sessionID, h264, sdp) }
        }
    }

    func orderContext(_ e: Controller.Entry) -> OrderContext {
        OrderContext(
            phase: phase == .streaming ? .streaming : .negotiating, sessionId: e.sessionID,
            offerSent: e.offerSent, receiverReady: e.receiverReady, answered: e.answered,
            stoppedSessions: e.stopped)
    }

    // MARK: Encerramento (único e idempotente, §8)

    mutating func beginStop(
        _ reason: SignalReason, fromReceiver: Bool, socketGone: Bool, _ t: Int,
        _ fx: inout Controller.Effects, _ c: Controller
    ) {
        // Only a replacement or a lost socket hands the source to the waiting resume; anything else
        // (user stop, revocation, timeout...) refuses it with the same reason, even while the old
        // session is already stopping (F-RM4/S1: the user's "Parar" during a takeover is honoured).
        if let p = parkedResume, reason != .replaced, reason != .connectionLost {
            parkedResume = nil
            fail(p.socketID, reason, &fx)
            fx.changed = true
        }
        if phase == .stopping { return }
        let pendingID = pendingEntryID()
        if phase == .idle, source == nil, activeID == nil, pendingID == nil { return }
        let activeEntryID = activeID
        let sessionID = activeEntryID.flatMap { entries[$0]?.sessionID }

        if let pid = pendingID {
            _ = pairing.reject(socketID: pid)
            fail(pid, reason, &fx)
        }
        if let aid = activeEntryID, var entry = entries[aid] {
            entry.state = .ended
            if let sessionID { entry.stopped.append(sessionID) }
            entries[aid] = entry
            if !fromReceiver, !socketGone, let sessionID {
                let conn = entry.conn
                fx.actions.append { conn.send(text: SignalOutbound.stop(sessionId: sessionID, reason: reason)) }
            }
        }
        pairing.endSession(sessionID)
        // Gestures still queued belong to the session that is ending.
        if activeEntryID != nil { c.onInputDiscarded() }
        let gestures = activeEntryID.flatMap { entries[$0]?.gestures } ?? 0
        if let aid = activeEntryID, !socketGone { closeNormally(aid, &fx) }
        negotiationDeadline = nil
        setPhase(.stopping, &fx)
        stopDeadline = t + c.stopWait
        lastError = reason == .userStop ? nil : SessionErrorInfo(code: reason, message: SignalOutbound.publicMessage(reason))
        fx.log(reason == .userStop ? .info : .warn, "stop", phase, code: reason,
               details: ["fromReceiver": "\(fromReceiver)", "socketGone": "\(socketGone)", "gestures": "\(gestures)"])
        activeID = nil
        fx.changed = true
    }

    mutating func finishStop(_ t: Int, _ fx: inout Controller.Effects, _ c: Controller) {
        guard phase == .stopping else { return }
        stopDeadline = nil
        fx.changed = true
        // A resume waited for this stop: the source stays and the new socket takes over directly.
        if let p = parkedResume {
            parkedResume = nil
            if let e = entries[p.socketID], !e.closing, !e.gone, source != nil,
                devices.list.contains(where: { $0.deviceId == p.deviceId })
            {
                setPhase(.sourceReady, &fx)
                let conn = e.conn
                fx.actions.append { conn.markHello() }
                return activateTrusted(p.socketID, deviceId: p.deviceId, userAgent: p.userAgent, t, &fx, c)
            }
            if let e = entries[p.socketID], !e.closing, !e.gone { fail(p.socketID, .deviceRevoked, &fx) }
        }
        source = nil
        setPhase(.idle, &fx)
    }

    mutating func tick(_ t: Int, _ fx: inout Controller.Effects, _ c: Controller) {
        let pendingID = pendingEntryID()
        let timedOut = pairing.tick()
        if timedOut, let pendingID {
            fx.log(.warn, "approval-timeout", phase, code: .timeout)
            fail(pendingID, .timeout, &fx)
        }
        // RC-I1: a transição PIN ativo → expirado também é mudança para a UI.
        if timedOut || (pinPublished && pairing.activePIN == nil) { fx.changed = true }
        if phase == .negotiating, let d = negotiationDeadline, t >= d {
            beginStop(.timeout, fromReceiver: false, socketGone: false, t, &fx, c)
        }
        if phase == .stopping, let d = stopDeadline, t >= d {
            fx.log(.warn, "renderer-stop-timeout", phase)
            finishStop(t, &fx, c)
        }
    }
}

extension SessionController.Effects {
    mutating func log(
        _ level: SessionLogEvent.Level, _ event: String, _ phase: SessionPhase, code: SignalReason? = nil,
        details: [String: String] = [:]
    ) {
        logs.append(SessionLogEvent(
            time: Date(), level: level, event: event, phase: phase.rawValue, code: code?.rawValue, details: details))
    }
}

extension SessionController.Effects {
    /// Hands a registry snapshot to the persistence hook after the lock is released.
    mutating func persistDevices(_ registry: DeviceRegistry, _ c: SessionController) {
        let delivery = c.deviceDelivery_
        let version = c.nextDeviceSnapshotVersion()   // taken under the state lock: mutation order
        actions.append { delivery.deliver(version: version, registry: registry) }
    }
}

/// Delivers registry snapshots to the persistence hook in mutation order (F-RM4/D1). Snapshots carry a
/// version taken under the state lock. If a delivery is already running, the newest waiting snapshot is
/// parked and the running thread delivers it before returning, so an older snapshot is never written
/// after a newer one and the caller never blocks behind a slow write.
final class DeviceSnapshotDelivery: @unchecked Sendable {
    private let hook: @Sendable (DeviceRegistry) -> Void
    private let lock = NSLock()
    private var delivering = false
    private var delivered = 0
    private var waiting: (version: Int, registry: DeviceRegistry)?

    init(hook: @escaping @Sendable (DeviceRegistry) -> Void) { self.hook = hook }

    func deliver(version: Int, registry: DeviceRegistry) {
        lock.lock()
        if version <= delivered || (waiting.map { version <= $0.version } ?? false) { lock.unlock(); return }
        waiting = (version, registry)
        if delivering { lock.unlock(); return }
        delivering = true
        while let next = waiting {
            waiting = nil
            lock.unlock()
            hook(next.registry)
            lock.lock()
            delivered = max(delivered, next.version)
        }
        delivering = false
        lock.unlock()
    }
}
