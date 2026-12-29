import Foundation
import MonitorCore
import MonitorMedia
import MonitorNet
import os

/// Onde o servidor sobe e de onde lê o certificado e o receptor. O IP vem de `standard` (descoberto em
/// tempo de execução) ou de `--host`; porta 8443 e TLS em `paths.tlsDirectory`. O receptor vem do bundle.
public struct HostSettings: Sendable {
    public var host: String
    public var port: Int
    public var tlsDirectory: URL
    public var receiverDirectory: URL
    public var logFile: URL
    /// S08b: resumo seguro do SDP, fmtp, stats a cada 5 s e estados (nunca SDP inteiro, IP, PIN ou ice-pwd).
    public var mediaLogFile: URL
    /// P17: `app.jsonl`; recebe `server_started` / `server_start_failed` (sem o IP).
    public var appLogFile: URL
    /// Preenchido quando não há IP de LAN; `start()` falha com ele antes de qualquer bind.
    public var hostIssue: ServerStartIssue?
    /// `--host` override: the address never follows network changes (P29b).
    public var hostIsFixed: Bool
    /// `devices.json`; nil keeps the remembered devices in memory only (tests, `monitor-serve`).
    public var devicesFile: URL?

    public init(
        host: String, port: Int = 8443, tlsDirectory: URL, receiverDirectory: URL,
        logFile: URL, mediaLogFile: URL, appLogFile: URL, hostIssue: ServerStartIssue? = nil,
        hostIsFixed: Bool = false, devicesFile: URL? = nil
    ) {
        self.hostIsFixed = hostIsFixed
        self.devicesFile = devicesFile
        self.host = host
        self.port = port
        self.tlsDirectory = tlsDirectory
        self.receiverDirectory = receiverDirectory
        self.logFile = logFile
        self.mediaLogFile = mediaLogFile
        self.appLogFile = appLogFile
        self.hostIssue = hostIssue
    }

    /// `baseDir`: folder holding the .app (repo root in the spike) or, outside an .app, the current directory.
    /// Data and logs come from `paths`; TLS is always `paths.tlsDirectory` (created by `Scripts/setup-tls.sh`); without a certificate the start fails with the TLS issue.
    /// `hostOverride` (`--host`) vence a descoberta; é validado como IP de LAN em `start()`.
    public static func standard(
        baseDir: URL, paths: AppPaths, bundle: Bundle = .main, hostOverride: String? = nil,
        discoverHost: () throws -> String = { try LANDiscovery.discover() }
    ) -> HostSettings {
        let bundled = bundle.resourceURL?.appendingPathComponent("receiver", isDirectory: true)
        let receiver = bundled.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            ?? baseDir.appendingPathComponent("Resources/receiver", isDirectory: true)
        var host = hostOverride ?? ""
        var issue: ServerStartIssue?
        if hostOverride == nil {
            do { host = try discoverHost() } catch { issue = .noLocalNetwork }
        }
        return HostSettings(
            host: host,
            tlsDirectory: paths.tlsDirectory,
            receiverDirectory: receiver,
            logFile: paths.sessionLog,
            mediaLogFile: paths.mediaLog,
            appLogFile: paths.appLog,
            hostIssue: issue,
            hostIsFixed: hostOverride != nil,
            devicesFile: paths.devicesFile)
    }
}

/// Creates the signaling server for a validated config; the session controller receives its WebSocket events.
public typealias ServerFactory = @Sendable (MonitorConfig, URL, SessionController) async throws -> any SignalServer
/// Creates the media engine: allowed candidate IPs, media log, stats callback, failure callback.
public typealias EngineFactory = @Sendable (
    [String], @escaping @Sendable (String, [String: String]) -> Void,
    @escaping @Sendable (MediaStatsReport) -> Void, @escaping @Sendable (SignalReason) -> Void
) -> any MediaEngineProtocol

/// Picks the display to capture. Production enumerates the real displays; tests inject a fixed choice.
public typealias DisplayPicker = @Sendable () throws -> DisplayTargetChoice

/// Dono do servidor e do `SessionController` no app. Só a UI fala com ele pelo main actor.
@MainActor
public final class HostController {
    public static let source = SessionSource(kind: "display", width: DisplayTarget.width, height: DisplayTarget.height)

    public let session: SessionController
    public private(set) var status: ServerStatus = .starting
    private var server: (any SignalServer)?
    let inputAccessibility: InputAccessibility
    private let makeServer: ServerFactory
    private let pickDisplay: DisplayPicker
    private let settings: HostSettings
    /// Current bind address and start issue; both change when the network does (P29b).
    private var host: String
    private var hostIssue: ServerStartIssue?
    private let discoverHost: @Sendable () throws -> String
    private let localAddresses: @Sendable () -> [String]
    private var rebinding = false
    private var recheckPending = false
    private let onUpdate: @MainActor (ServerStatus, SessionPublicState) -> Void
    private let displayActivity: any DisplayActivity
    /// P53b: "the iPad dropped for 30 s" rule. `windowsOnTarget` is nil when unknown (no Accessibility).
    private var disconnectNotice = DisconnectNotice()
    private let clock: () -> TimeInterval
    /// Runs OFF the main thread (Accessibility can block); evaluated once per drop, when the notice is due.
    private let windowsOnTarget: @Sendable () async -> Bool?
    private let onDisconnectNotice: @MainActor () -> Void

    private var updates: Task<Void, Never>?

    // S08b: mídia. Tudo no main actor, exceto o `MediaEngine` (ator próprio).
    private let engine: any MediaEngineProtocol
    private let mediaLogQueue = DispatchQueue(label: "com.schiav.tagpane.media-log", qos: .utility)
    private var mediaTask: Task<Void, Never>?
    /// F-RD/S3: a task do `answerReceived` é rastreada e cancelada no Parar.
    private var answerTask: Task<Void, Never>?
    private var tearingDown = false
    private var lastPhase: SessionPhase?
    private var statsGate = MediaLogGate(intervalMs: Double(ProtocolLimits.statsIntervalMs))
    /// fps enviado, da última amostra de stats (nil fora de STREAMING).
    public private(set) var sendFps: Int?

    /// Production wiring: real NIO server and real WebRTC engine.
    public convenience init(
        settings: HostSettings,
        windowsOnTarget: @escaping @Sendable () async -> Bool? = { nil },
        onDisconnectNotice: @escaping @MainActor () -> Void = {},
        onInput: @escaping @Sendable (RemoteInput) -> Void,
        onInputDiscarded: @escaping @Sendable () -> Void,
        isInputTrusted: @escaping @Sendable () -> Bool,
        requestInputAccess: @escaping @Sendable () -> Void,
        onUpdate: @escaping @MainActor (ServerStatus, SessionPublicState) -> Void
    ) {
        self.init(
            settings: settings, makeServer: Self.makeNIOServer, makeEngine: Self.makeWebRTCEngine,
            pickDisplay: Self.pickDummyDisplay, discoverHost: { try LANDiscovery.discover() },
            displayActivity: SystemDisplayActivity(), windowsOnTarget: windowsOnTarget,
            onDisconnectNotice: onDisconnectNotice, onInput: onInput, onInputDiscarded: onInputDiscarded,
            isInputTrusted: isInputTrusted, requestInputAccess: requestInputAccess, onUpdate: onUpdate)
    }

    /// `makeServer` and `makeEngine` let tests substitute doubles for the network and media layers.
    public init(
        settings: HostSettings,
        makeServer: @escaping ServerFactory,
        makeEngine: @escaping EngineFactory,
        pickDisplay: @escaping DisplayPicker,
        discoverHost: @escaping @Sendable () throws -> String = { try LANDiscovery.discover() },
        localAddresses: @escaping @Sendable () -> [String] = { LocalInterfaces.ipv4Addresses() },
        displayActivity: any DisplayActivity = NoDisplayActivity(),
        /// Monotonic seconds that do not count sleep (the notice rule must not see a night of sleep as a drop).
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        windowsOnTarget: @escaping @Sendable () async -> Bool? = { nil },
        onDisconnectNotice: @escaping @MainActor () -> Void = {},
        onInput: @escaping @Sendable (RemoteInput) -> Void = { _ in },
        onInputDiscarded: @escaping @Sendable () -> Void = {},
        isInputTrusted: @escaping @Sendable () -> Bool = { false },
        requestInputAccess: @escaping @Sendable () -> Void = {},
        onUpdate: @escaping @MainActor (ServerStatus, SessionPublicState) -> Void
    ) {
        self.inputAccessibility = InputAccessibility(isTrusted: isInputTrusted, request: requestInputAccess)
        self.settings = settings
        self.host = settings.host
        self.hostIssue = settings.hostIssue
        self.discoverHost = discoverHost
        self.localAddresses = localAddresses
        self.displayActivity = displayActivity
        self.clock = clock
        self.windowsOnTarget = windowsOnTarget
        self.onDisconnectNotice = onDisconnectNotice
        self.makeServer = makeServer
        self.pickDisplay = pickDisplay
        self.onUpdate = onUpdate
        let logFile = settings.logFile
        let mediaLogFile = settings.mediaLogFile
        let relay = HostRelay()
        // RC-I3/B4: o log sai do event loop e do main; uma fila serial é o único escritor do arquivo
        // (e `StartupLog.append` ainda é atômico com O_APPEND).
        let logQueue = DispatchQueue(label: "com.schiav.tagpane.session-log", qos: .utility)
        // O controlador chama onChange de qualquer thread; o stream leva o estado mais recente ao main actor.
        let (stream, continuation) = AsyncStream.makeStream(of: SessionPublicState.self, bufferingPolicy: .bufferingNewest(1))
        let mediaQueue = mediaLogQueue
        let writeMedia: @Sendable (String, [String: String]) -> Void = { event, details in
            let line = SessionLogEvent(time: Date(), level: .info, event: event, phase: "media", code: nil, details: details).jsonLine()
            mediaQueue.async {
                do { try StartupLog.append(line: line, to: mediaLogFile) } catch {
                    FileHandle.standardError.write(Data("falha ao gravar \(mediaLogFile.path): \(error)\n".utf8))
                }
            }
        }
        // Só o IP do bind entra nos candidates da offer (R3): o resto das interfaces é descartado.
        self.engine = makeEngine(
            settings.host.isEmpty ? [] : [settings.host], writeMedia,
            { report in Task { @MainActor in relay.host?.mediaStats(report) } },
            { reason in Task { @MainActor in relay.host?.mediaFailed(reason) } })
        self.writeMediaLog = writeMedia
        // F-RM4/M1: remembered devices are loaded at launch and every change is saved (the controller
        // delivers snapshots in mutation order, so an old one never overwrites a newer one).
        let store = settings.devicesFile.map { DeviceStore(file: $0) }
        let saveWarn: @Sendable (String) -> Void = { FileHandle.standardError.write(Data("aviso: \($0)\n".utf8)) }
        self.session = SessionController(
            devices: store?.load() ?? DeviceRegistry(),
            negotiationTimeoutMs: 20_000,   // firstFrameTimeoutMs da POC; `sendOffer` reinicia o prazo
            receiverVersion: ReceiverVersion.read(fromReceiverDirectory: settings.receiverDirectory),
            onReceiverReady: { id in Task { @MainActor in relay.host?.receiverReady(sessionID: id) } },
            onAnswer: { id, negotiated, sdp in Task { @MainActor in relay.host?.answerReceived(sessionID: id, sdp: sdp) } },
            onInput: onInput,
            inputAvailable: isInputTrusted,
            onInputDiscarded: onInputDiscarded,
            log: { event in
                logQueue.async {
                    do { try StartupLog.append(line: event.jsonLine(), to: logFile) } catch {
                        FileHandle.standardError.write(Data("falha ao gravar \(logFile.path): \(error)\n".utf8))
                    }
                }
            },
            onChange: { continuation.yield($0) },
            onDevicesChanged: { registry in
                guard let store else { return }
                do { try store.save(registry) } catch { saveWarn("não foi possível gravar \(store.file.lastPathComponent): \(error)") }
            })
        relay.host = self
        updates = Task { [weak self] in
            for await state in stream { self?.handle(state) }
        }
    }

    private nonisolated static func makeNIOServer(
        config: MonitorConfig, receiverDirectory: URL, session: SessionController
    ) async throws -> any SignalServer {
        try await MonitorServer.start(
            config: config, receiverDirectory: receiverDirectory,
            onText: { text, conn in session.onText(text, from: conn) },
            onOpen: { conn in session.onOpen(conn) },
            onClose: { conn in session.onClose(conn) })
    }

    private nonisolated static func makeWebRTCEngine(
        allowed: [String], log: @escaping MediaEngine.Log,
        onStats: @escaping @Sendable (MediaStatsReport) -> Void,
        onFailure: @escaping @Sendable (SignalReason) -> Void
    ) -> any MediaEngineProtocol {
        MediaEngine(allowedCandidateAddresses: allowed, log: log, onStats: onStats, onFailure: onFailure)
    }

    private let writeMediaLog: @Sendable (String, [String: String]) -> Void

    private func handle(_ state: SessionPublicState) {
        if state.phase != lastPhase {
            lastPhase = state.phase
            writeMediaLog("phase", ["phase": state.phase.rawValue])
        }
        if state.phase != .streaming, sendFps != nil { sendFps = nil }
        disconnectNotice.observe(streaming: state.phase == .streaming, now: clock())
        // §3.7: the display must not go to sleep while the iPad is receiving; released on any other phase.
        if state.phase == .streaming { displayActivity.begin() } else { displayActivity.end() }
        // Parar (menu), `stop` do iPad, timeout ou queda do socket: captura e peer caem antes de confirmar.
        if state.phase == .stopping { teardownMedia() }
        // Pronto para um novo pedido assim que a sessão anterior acaba (IDLE) com o servidor no ar.
        if state.phase == .idle, case .running = status { _ = session.sourceReady(Self.source) }
        onUpdate(status, state)
    }

    /// Call from the 0.25 s timer: advances the session clock and the "iPad dropped" rule (P53b).
    public func tick() {
        session.tick()
        guard disconnectNotice.due(now: clock()) else { return }
        // Never scan Accessibility inside the 0.25 s tick: the probe runs once per drop, in the background.
        let probe = windowsOnTarget
        Task { [weak self] in
            let has = await probe()
            guard has ?? true else { return }       // nil = unknown (no Accessibility): notify
            self?.onDisconnectNotice()
        }
    }

    /// The user ends the session on purpose (Parar, replace, forget): no "iPad dropped" notice for it.
    /// Call right before `session.stopSession()` / `revokeDevice`.
    public func userEndedSession() { disconnectNotice.voluntaryStop() }

    /// Initial start. It runs inside the same section as a rebind (`rebinding`), so a path update that fires
    /// meanwhile (`NWPathMonitor` reports once right after it starts) cannot start/stop the server in parallel;
    /// it is re-evaluated when the start finishes (F-RM4/R-M4b D3).
    public func start() async {
        guard !rebinding else { recheckPending = true; return }
        rebinding = true
        defer { rebinding = false }
        await startServer()
        while recheckPending && !tearingDownHost && !settings.hostIsFixed {
            recheckPending = false
            await reevaluateHost()
        }
    }

    private func startServer() async {
        setStatus(.starting)
        if let issue = hostIssue { return fail(issue) }
        let config: MonitorConfig
        do {
            config = try MonitorConfig(
                host: host, port: settings.port,
                certPath: settings.tlsDirectory.appendingPathComponent("server.crt").path,
                keyPath: settings.tlsDirectory.appendingPathComponent("server.key").path)
            // R8: só o IP da LAN deste Mac (RFC 1918 e numa interface local); o init é permissivo.
            try config.validateForLANBind(localAddresses: localAddresses())
        } catch {
            return fail(.invalidBind("\(error)"))
        }
        for path in [config.certPath, config.keyPath] where !FileManager.default.isReadableFile(atPath: path) {
            return fail(.tlsFiles(settings.tlsDirectory.path))
        }
        do {
            let controller = session
            server = try await makeServer(config, settings.receiverDirectory, controller)
        } catch let e as MonitorServerError {
            switch e {
            case .portInUse(let port): return fail(.portInUse(port))
            case .tooManyConnections: return fail(.other("\(e)"))
            case .invalidTLS: return fail(.tlsInvalid(settings.tlsDirectory.path))
            }
        } catch {
            return fail(.other("\(error)"))
        }
        setStatus(.running(
            host: config.host, port: config.port,
            certificateNotAfter: MonitorServer.certificateNotAfter(
                certPath: config.certPath,
                caCertPaths: [
                    settings.tlsDirectory.appendingPathComponent("tagpane-ca.pem").path,
                    settings.tlsDirectory.deletingLastPathComponent().appendingPathComponent("ca/tagpane-ca.pem").path,
                ])))
        logApp(level: .info, event: "server_started", code: nil, details: ["port": "\(config.port)"])
        _ = session.sourceReady(Self.source)
    }

    // MARK: Energia (P30)

    /// The Mac is about to sleep: end any session with `HOST_SLEEP` (the iPad shows "Mac em repouso" and retries).
    public func systemWillSleep() {
        // Sleep is not an iPad drop: the iPad needs time to reconnect after wake, so no pending notice survives it.
        disconnectNotice.voluntaryStop()
        let phase = session.publicState().phase
        guard phase == .negotiating || phase == .streaming else { return }
        session.stopSession(reason: .hostSleep)
    }

    /// The Mac woke up: the network may have changed meanwhile, so re-check the address.
    public func systemDidWake() async {
        disconnectNotice.voluntaryStop()
        await networkDidChange()
    }

    // MARK: Rede (P29b)

    /// The network changed (`NWPathMonitor` fired): re-pick the LAN IPv4 and, if it moved, end the session with
    /// `NETWORK_CHANGED`, rebind the server and update the media candidates. Idempotent and safe to call often.
    /// Never rebinds a `--host` override and never binds anything but a discovered RFC 1918 address.
    public func networkDidChange() async {
        guard !settings.hostIsFixed, !tearingDownHost else { return }
        if rebinding { recheckPending = true; return }
        rebinding = true
        defer { rebinding = false }
        repeat {
            recheckPending = false
            await reevaluateHost()
        } while recheckPending && !tearingDownHost
    }

    private var tearingDownHost = false

    private func reevaluateHost() async {
        let found = try? discoverHost()
        switch (found, status) {
        case (let new?, .running) where new == host: return
        case (let new?, .starting) where new == host: return
        case (nil, .failed(.noLocalNetwork)): return
        case (nil, .failed), (nil, .starting): return   // another failure: leave it for the user
        case (let new?, .failed(let issue)):
            // Only a network problem is cured by a new address; TLS and port errors are not.
            switch issue {
            case .noLocalNetwork, .invalidBind: break
            default: return
            }
            host = new
            hostIssue = nil
            await engine.updateAllowedCandidateAddresses([new])
            await startServer()
            return
        default: break
        }
        // Running on an address that is gone or different: end the session first, then rebind.
        if session.publicState().phase != .idle { session.stopSession(reason: .networkChanged) }
        try? await server?.stop()
        server = nil
        logApp(level: .info, event: "network_changed", code: SignalReason.networkChanged.rawValue, details: ["rebind": found == nil ? "lost" : "moved"])
        if let new = found {
            host = new
            hostIssue = nil
            await engine.updateAllowedCandidateAddresses([new])
        } else {
            host = ""
            hostIssue = .noLocalNetwork
            await engine.updateAllowedCandidateAddresses([])
        }
        await startServer()
    }

    // MARK: Mídia (S08b)

    /// Receptor pronto (logo depois do Aprovar): começa a captura do dummy, gera a offer e a envia.
    fileprivate func receiverReady(sessionID: String) {
        guard mediaTask == nil, !tearingDown else { return }
        let engine = self.engine, session = self.session, log = writeMediaLog, pick = pickDisplay
        mediaTask = Task {
            do {
                let choice = try pick()
                log("capture-target", ["displayID": "\(choice.displayID)", "width": "\(choice.width)", "height": "\(choice.height)"])
                let offer = try await engine.start(displayID: choice.displayID)
                try Task.checkCancellation()
                if case .failure(let reason) = session.sendOffer(sessionID: sessionID, sdp: offer) {
                    log("offer-not-sent", ["code": reason.rawValue])
                    await engine.stop()
                }
            } catch is CancellationError {
                // Sessão encerrada no meio: o teardown cuida do resto.
            } catch {
                // M3: o iPad recebe o código real (DISPLAY_FAILED, SDP_FAILED…), não USER_STOP.
                let reason = Self.reason(for: error)
                log("media-start-failed", ["error": "\(error)", "code": reason.rawValue])
                session.stopSession(reason: reason)
            }
        }
    }

    private static func reason(for error: any Error) -> SignalReason {
        if let e = error as? MediaEngineError { return e.signalReason }
        if error is DisplayTargetError { return .displayFailed }
        return .internalError
    }

    /// Captura morta ou ICE `failed` no meio da sessão (S2): encerra com o código real e avisa o iPad.
    fileprivate func mediaFailed(_ reason: SignalReason) {
        guard !tearingDown else { return }
        let phase = session.publicState().phase
        guard phase == .negotiating || phase == .streaming else { return }
        writeMediaLog("media-failed", ["code": reason.rawValue])
        session.stopSession(reason: reason)
    }

    fileprivate func answerReceived(sessionID: String, sdp: String) {
        let engine = self.engine, session = self.session, log = writeMediaLog
        guard !tearingDown else { return }
        answerTask?.cancel()
        answerTask = Task {
            do { _ = try await engine.applyAnswer(sdp) } catch {
                // Cancelada pelo Parar: não encerra a sessão/pedido SEGUINTE.
                guard !Task.isCancelled else { return }
                let reason = Self.reason(for: error)
                log("answer-failed", ["error": "\(error)", "code": reason.rawValue])
                session.stopSession(reason: reason)
            }
        }
    }

    fileprivate func mediaStats(_ report: MediaStatsReport) {
        guard session.publicState().phase == .streaming else { return }
        sendFps = Int(report.fps.rounded())
        onUpdate(status, session.publicState())
        let nowMs = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000
        guard statsGate.allow(nowMs: nowMs) else { return }
        var d = [
            "fps": String(format: "%.1f", report.fps), "kbps": String(format: "%.0f", report.kbps),
            "capturedFrames": "\(report.capturedFrames)", "droppedFrames": "\(report.droppedFrames)",
        ]
        if let q = report.qualityLimitationReason { d["qualityLimitationReason"] = q }
        writeMediaLog("send-stats", d)
    }

    /// Cancela o que está em andamento, fecha captura e peer e só então libera a sessão (STOPPING → IDLE).
    private func teardownMedia() {
        guard !tearingDown else { return }
        tearingDown = true
        let pending = mediaTask
        mediaTask = nil
        let answering = answerTask
        answerTask = nil
        let engine = self.engine
        pending?.cancel()
        answering?.cancel()
        Task {
            await pending?.value
            await answering?.value
            await engine.stop()
            self.tearingDown = false
            self.session.confirmStopped()
        }
    }

    private nonisolated static func pickDummyDisplay() throws -> DisplayTargetChoice {
        let (displays, primary) = DisplayEnumerator.current()
        return try DisplayTarget.pickExtended(displays: displays, primaryID: primary)
    }

    public func stop() async {
        tearingDownHost = true
        session.stopSession()
        displayActivity.end()
        let pending = mediaTask, answering = answerTask
        mediaTask = nil
        answerTask = nil
        pending?.cancel()
        answering?.cancel()
        await pending?.value        // I1: o start cancelado desmonta o que ligou antes de o stop seguir
        await answering?.value
        await engine.stop()
        try? await server?.stop()
        server = nil
    }

    private func fail(_ issue: ServerStartIssue) {
        // Só o código: a mensagem pode citar o IP (INVALID_BIND) ou caminhos.
        logApp(level: .warn, event: "server_start_failed", code: issue.code, details: [:])
        setStatus(.failed(issue))
    }

    private func logApp(level: SessionLogEvent.Level, event: String, code: String?, details: [String: String]) {
        let line = SessionLogEvent(time: Date(), level: level, event: event, phase: "startup", code: code, details: details)
        do { try StartupLog.append(line: line.jsonLine(), to: settings.appLogFile) } catch {
            FileHandle.standardError.write(Data("falha ao gravar \(settings.appLogFile.path): \(error)\n".utf8))
        }
    }

    private func setStatus(_ s: ServerStatus) {
        status = s
        onUpdate(s, session.publicState())
    }
}

/// Ponte para os hooks do `SessionController`, criados antes do `HostController` estar pronto.
private final class HostRelay: @unchecked Sendable {
    // @unchecked Sendable: `host` só é lido/escrito pelo main actor (init e Tasks @MainActor).
    @MainActor weak var host: HostController?
}
