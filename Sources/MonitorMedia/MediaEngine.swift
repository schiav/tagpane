import CoreMedia
import Foundation
import MonitorCore

public enum MediaEngineError: Error, CustomStringConvertible, Equatable {
    case alreadyRunning
    case notRunning
    case capture(String)
    case iceGatheringTimeout
    case offerInvalid(SignalReason)
    case answerInvalid(SignalReason)
    case webrtc(String)

    public var description: String {
        switch self {
        case .alreadyRunning: "motor já em execução"
        case .notRunning: "motor parado"
        case .capture(let d): "captura: \(d)"
        case .iceGatheringTimeout: "ICE gathering não completou em 10 s"
        case .offerInvalid(let r): "offer recusada pela SdpInfo: \(r.rawValue)"
        case .answerInvalid(let r): "answer recusada pela SdpInfo: \(r.rawValue)"
        case .webrtc(let d): "webrtc: \(d)"
        }
    }
}

extension MediaEngineError {
    /// Código do protocolo que o iPad recebe quando esta falha encerra a sessão (F-RD/M3). O protocolo não tem
    /// `CAPTURE_FAILED`/`NETWORK_FAILED`: captura → `DISPLAY_FAILED`, rede/ICE → `ICE_FAILED`.
    public var signalReason: SignalReason {
        switch self {
        case .offerInvalid(let r), .answerInvalid(let r): r
        case .capture: .displayFailed
        case .iceGatheringTimeout: .iceFailed
        case .webrtc: .sdpFailed
        case .alreadyRunning, .notRunning: .internalError
        }
    }
}

/// Uma amostra por segundo, em valores simples (nenhum tipo RTC*).
public struct MediaStatsReport: Equatable, Sendable {
    public var fps: Double
    public var kbps: Double
    public var qualityLimitationReason: String?
    public var capturedFrames: Int
    public var droppedFrames: Int

    public init(fps: Double, kbps: Double, qualityLimitationReason: String?, capturedFrames: Int, droppedFrames: Int) {
        self.fps = fps
        self.kbps = kbps
        self.qualityLimitationReason = qualityLimitationReason
        self.capturedFrames = capturedFrames
        self.droppedFrames = droppedFrames
    }
}

/// Dono do ciclo de vida de captura + peer (S08b). Tudo que toca a libwebrtc passa por aqui, e nenhum tipo
/// `RTC*` sai de `MonitorMedia`. Fluxo: `start` (captura + offer validada) → `applyAnswer` → `stop`.
///
/// Concorrência: o ator serializa o estado. Os frames do SCStream chegam na fila da captura e vão direto ao
/// peer (`push`), sem passar pelo ator. O `start` pode ser cancelado pelo chamador (`Task.cancel`); depois de
/// cada `await` ele confere o cancelamento e desmonta o que já criou.
public actor MediaEngine {
    public typealias Log = @Sendable (_ event: String, _ details: [String: String]) -> Void

    private enum State { case idle, starting, running }

    private let makePeer: @Sendable (_ allowed: Set<String>, _ log: @escaping Log) throws -> any MediaPeer
    private let capture: any MediaCapture
    private var allowedAddresses: Set<String>
    private let statsInterval: Duration
    private let log: Log
    private let onStats: @Sendable (MediaStatsReport) -> Void
    private let onFailure: @Sendable (SignalReason) -> Void
    private let clock: @Sendable () -> Double
    /// P51: ICE-disconnected / no-stats timeouts. Fresh per session; `nil` while idle.
    private var watchdog: SessionWatchdog?

    private var state = State.idle
    private var peer: (any MediaPeer)?
    private var statsTask: Task<Void, Never>?
    private var offeredProfile: String?
    /// Token de geração (F-RD/I1): `stop()` e cada novo `start` o incrementam; um `start` que volta de um
    /// `await` com a geração trocada (ou cancelado) desmonta o que criou e lança `CancellationError`.
    private var generation = 0

    /// `allowedCandidateAddresses`: IPv4 da LAN a manter nos candidates (o IP do bind do servidor).
    public init(
        allowedCandidateAddresses: [String],
        log: @escaping Log = { _, _ in },
        onStats: @escaping @Sendable (MediaStatsReport) -> Void = { _ in },
        onFailure: @escaping @Sendable (SignalReason) -> Void = { _ in }
    ) {
        // F-RD/S2: stream que morre (`didStopWithError`) → DISPLAY_FAILED; ICE `failed` → ICE_FAILED.
        self.init(
            allowedCandidateAddresses: allowedCandidateAddresses, statsInterval: .seconds(1),
            makePeer: { try PeerSession(allowedAddresses: $0, log: $1) },
            capture: StreamingCapture(onStreamError: { onFailure(.displayFailed) }),
            log: log, onStats: onStats, onFailure: onFailure)
    }

    init(
        allowedCandidateAddresses: [String],
        statsInterval: Duration,
        makePeer: @escaping @Sendable (Set<String>, @escaping Log) throws -> any MediaPeer,
        capture: any MediaCapture,
        log: @escaping Log,
        onStats: @escaping @Sendable (MediaStatsReport) -> Void,
        onFailure: @escaping @Sendable (SignalReason) -> Void = { _ in },
        clock: @escaping @Sendable () -> Double = { SessionClock.nowSeconds() }
    ) {
        self.onFailure = onFailure
        self.clock = clock
        self.allowedAddresses = Set(allowedCandidateAddresses)
        self.statsInterval = statsInterval
        self.makePeer = makePeer
        self.capture = capture
        self.log = log
        self.onStats = onStats
    }

    /// P29b: the bind address moved; the next offer/answer is checked against the new address.
    public func updateAllowedCandidateAddresses(_ addresses: [String]) {
        allowedAddresses = Set(addresses)
    }

    public var isRunning: Bool { state != .idle }

    /// Cria o peer, começa a captura do display e devolve a offer (sem candidates fora da LAN), já validada
    /// pela `SdpInfo`. Qualquer falha desmonta tudo antes de relançar.
    public func start(displayID: UInt32) async throws -> String {
        guard state == .idle else { throw MediaEngineError.alreadyRunning }
        generation += 1
        let gen = generation
        state = .starting
        var ownPeer: (any MediaPeer)?
        do {
            let peer = try makePeer(allowedAddresses, log)
            ownPeer = peer
            self.peer = peer
            try await capture.start(displayID: displayID) { peer.push($0) }
            try checkAlive(gen)
            let sdp = try await peer.makeOffer()
            try checkAlive(gen)
            switch SdpInfo.validateOffer(sdp, boundHost: allowedAddresses.count == 1 ? allowedAddresses.first : nil) {
            case .failure(let reason): throw MediaEngineError.offerInvalid(reason)
            case .success(let summary):
                log("offer-summary", summary.logDetails)
            }
            state = .running
            watchdog = SessionWatchdog(startedAt: clock())
            peer.setIceStateHandler { [weak self] link in
                Task { await self?.iceStateChanged(link, gen: gen) }
            }
            startStats(peer, gen: gen)
            return sdp
        } catch {
            if gen == generation {
                await teardown()
            } else {
                // `stop()` (ou outro `start`) rodou durante um `await`: o estado já não é nosso. Fecha o peer
                // que este `start` criou; a captura só é parada se ninguém a assumiu (motor parado), pois
                // `stop()` pode ter sido no-op enquanto ela ainda estava ligando.
                ownPeer?.close()
                if state == .idle { await capture.stop() }
            }
            throw error
        }
    }

    private func checkAlive(_ gen: Int) throws {
        guard gen == generation, !Task.isCancelled else { throw CancellationError() }
    }

    /// Valida a answer (só o perfil que oferecemos) e a aplica. Devolve o H.264 negociado.
    @discardableResult
    public func applyAnswer(_ sdp: String) async throws -> NegotiatedH264 {
        guard state == .running, let peer else { throw MediaEngineError.notRunning }
        let negotiated: NegotiatedH264
        // Tudo é validado ANTES de a answer chegar à libwebrtc: c=, direção, fingerprint e todos os payloads.
        switch SdpInfo.validateAnswer(
            sdp, allowedProfileLevelIDs: [CodecSelection.constrainedBaseline],
            allowedCandidateAddresses: Array(allowedAddresses)) {
        case .failure(let reason): throw MediaEngineError.answerInvalid(reason)
        case .success(let n): negotiated = n
        }
        // A libwebrtc recebe o SDP FILTRADO (sem candidates fora da LAN); zero candidates é válido.
        let filtered = SdpInfo.filterAnswerCandidates(sdp, allowedAddresses: Array(allowedAddresses))
        try await peer.applyAnswer(filtered.sdp)
        let st = filtered.stats
        log("answer-candidates", ["kept": "\(st.kept)", "droppedIPv6": "\(st.ipv6)", "droppedMdns": "\(st.mdns)",
                                  "droppedTcp": "\(st.tcp)", "droppedOutOfSubnet": "\(st.outOfSubnet)"])
        var details = ["payloadType": "\(negotiated.payloadType)", "profileLevelID": negotiated.profileLevelID,
                       "packetizationMode": "\(negotiated.packetizationMode)"]
        if case .success(let s) = SdpInfo.summary(of: sdp), !s.fmtp.isEmpty { details["fmtp"] = s.fmtp.joined(separator: " | ") }
        log("answer-applied", details)
        return negotiated
    }

    /// Fechamento limpo e idempotente: stats, captura e peer, nessa ordem.
    public func stop() async {
        await teardown()
    }

    private func teardown() async {
        generation += 1                                       // invalida qualquer `start` em voo
        statsTask?.cancel()
        statsTask = nil
        watchdog?.stop()
        watchdog = nil
        let peer = self.peer
        self.peer = nil
        state = .idle
        await capture.stop()                                  // sempre: idempotente, e o start em voo pode ter ligado a captura
        peer?.close()
        if peer != nil { log("media-stopped", [:]) }
    }

    private func iceStateChanged(_ link: IceLinkState, gen: Int) {
        guard gen == generation, state == .running, var w = watchdog else { return }
        let verdict = w.iceStateChanged(link, at: clock())
        watchdog = w
        apply(verdict)
    }

    private func tick(gen: Int, sample: SendStatsSample?) {
        guard gen == generation, state == .running, var w = watchdog else { return }
        if let sample { w.statsReceived(bytesSent: sample.bytesSent, framesSent: sample.framesSent, at: clock()) }
        let verdict = w.check(at: clock())
        watchdog = w
        apply(verdict)
    }

    /// A timeout asks the host to end the session through the same path as Parar (`onFailure` →
    /// `stopSession` → `teardownMedia` → `stop()`); the iPad gets `ICE_FAILED` and goes back to reconnecting.
    private func apply(_ verdict: WatchdogVerdict) {
        guard case .terminate(let reason) = verdict else { return }
        log(reason.rawValue, [:])
        onFailure(.iceFailed)
    }

    /// Two loops, so a `getStats` that never answers cannot stop the watchdog: the poller only pushes samples in,
    /// the ticker evaluates the deadline on its own timer.
    private func startStats(_ peer: any MediaPeer, gen: Int) {
        let interval = statsInterval
        let sink = onStats
        let poller = Task { [weak self] in
            var calc = SendStatsCalculator()
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                let sample = await peer.sendStats()
                await self?.tick(gen: gen, sample: sample)
                guard let sample, let rate = calc.add(sample) else { continue }
                let counters = peer.frameCounters
                sink(MediaStatsReport(
                    fps: rate.fps, kbps: rate.kbps, qualityLimitationReason: rate.qualityLimitationReason,
                    capturedFrames: counters.captured, droppedFrames: counters.dropped))
            }
        }
        let ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                await self?.tick(gen: gen, sample: nil)
            }
        }
        statsTask = Task {
            await withTaskCancellationHandler { _ = await (poller.value, ticker.value) } onCancel: {
                poller.cancel(); ticker.cancel()
            }
        }
    }
}

/// Monotonic seconds for the watchdog (does not jump with wall-clock changes).
enum SessionClock {
    static func nowSeconds() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
    }
}
