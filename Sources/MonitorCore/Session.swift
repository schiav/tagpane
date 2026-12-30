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

public final class SessionController: Sendable {
    // MARK: Estado (sob lock)


    /// Efeitos colaterais acumulados sob o lock e executados fora dele.
    struct Effects {
        var actions: [@Sendable () -> Void] = []
        var logs: [SessionLogEvent] = []
        var changed = false
    }

    private let lock: OSAllocatedUnfairLock<State>
    private let now: Pairing.Clock
    private let negotiationTimeoutMs: Int?
    /// P32: versão do receptor que o host serve; `nil` desliga a checagem (testes, `monitor-serve`).
    let receiverVersion: String?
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

    var negotiationTimeout: Int? { negotiationTimeoutMs }
    var stopWait: Int { rendererStopWaitMs }
    var fallbackProfile: String? { fallbackProfileLevelID }
    fileprivate var deviceDelivery_: DeviceSnapshotDelivery { deviceDelivery }
    fileprivate func nextDeviceSnapshotVersion() -> Int { snapshotCounter.withLock { $0 += 1; return $0 } }
    var onReady: @Sendable (String) -> Void { readyHook }
    var onInput: @Sendable (RemoteInput) -> Void { inputHook }
    var inputAvailable: @Sendable () -> Bool { inputAvailableProbe }
    var onInputDiscarded: @Sendable () -> Void { inputDiscardHook }
    var onAnswered: @Sendable (String, NegotiatedH264, String) -> Void { answerHook }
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
