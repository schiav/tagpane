import CoreMedia
import Foundation
import MonitorCore
import os
import WebRTC

/// Fronteira entre o `MediaEngine` e o par WebRTC. Existe para o motor ser testável com um peer falso;
/// nada aqui expõe tipos `RTC*`.
protocol MediaPeer: AnyObject, Sendable {
    /// Offer só depois de `iceGatheringState == complete` (10 s), já sem candidates fora da LAN.
    func makeOffer() async throws -> String
    func applyAnswer(_ sdp: String) async throws
    func sendStats() async -> SendStatsSample?
    /// Entrada de frames da captura (fila própria da captura).
    func push(_ sampleBuffer: CMSampleBuffer)
    func close()
    /// Frames received from the capture (`captured`, including the ones discarded) and discarded (`dropped`).
    var frameCounters: (captured: Int, dropped: Int) { get }
    /// ICE connection state changes, delivered from the libwebrtc signaling thread. Replaces any prior handler.
    func setIceStateHandler(_ handler: @escaping @Sendable (IceLinkState) -> Void)
}

extension MediaPeer {
    var frameCounters: (captured: Int, dropped: Int) { (0, 0) }
    func setIceStateHandler(_ handler: @escaping @Sendable (IceLinkState) -> Void) {}
}

protocol MediaCapture: Sendable {
    func start(displayID: UInt32, onFrame: @escaping @Sendable (CMSampleBuffer) -> Void) async throws
    func stop() async
}

/// Par libwebrtc: Unified Plan, sem ICE servers, um transceiver de vídeo `sendOnly` com H.264 CB fixado.
final class PeerSession: NSObject, MediaPeer, RTCPeerConnectionDelegate, @unchecked Sendable {
    // @unchecked Sendable: os objetos RTC são `let` e a libwebrtc os trata como thread-safe (tem thread
    // de sinalização própria); o MediaEngine (ator) é o único chamador de makeOffer/applyAnswer/close.
    static let maxBitrateBps = BitratePolicy.maxBps
    static let iceGatheringTimeout: Duration = .seconds(10)

    private let factory: RTCPeerConnectionFactory
    private let connection: RTCPeerConnection
    private let pipeline: VideoPipeline
    private let allowedAddresses: Set<String>
    private let log: @Sendable (String, [String: String]) -> Void
    private let iceHandler = OSAllocatedUnfairLock<(@Sendable (IceLinkState) -> Void)?>(initialState: nil)

    init(allowedAddresses: Set<String>, log: @escaping @Sendable (String, [String: String]) -> Void) throws {
        self.allowedAddresses = allowedAddresses
        self.log = log
        let factory = WebRTCFactory.makeFactory()
        self.factory = factory

        let config = RTCConfiguration()
        config.iceServers = []                       // só LAN: sem STUN/TURN (D5)
        config.sdpSemantics = .unifiedPlan
        config.bundlePolicy = .maxBundle
        config.rtcpMuxPolicy = .require
        config.tcpCandidatePolicy = .disabled
        config.disableIPV6OnWiFi = true
        config.continualGatheringPolicy = .gatherOnce

        let source = factory.videoSource(forScreenCast: true)
        self.pipeline = VideoPipeline(source: source)
        let track = factory.videoTrack(with: source, trackId: "screen0")

        // O delegate só é definido depois do super.init; a conexão é criada em seguida.
        guard let connection = factory.peerConnection(
            with: config, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil),
            delegate: nil)
        else { throw MediaEngineError.webrtc("RTCPeerConnection não criada") }
        self.connection = connection
        super.init()
        connection.delegate = self

        let transceiverInit = RTCRtpTransceiverInit()
        transceiverInit.direction = .sendOnly
        transceiverInit.streamIds = ["screen"]
        guard let transceiver = connection.addTransceiver(with: track, init: transceiverInit) else {
            throw MediaEngineError.webrtc("transceiver de vídeo não criado")
        }
        try pinCodec(transceiver)
        applyEncodingParameters(transceiver.sender)
        applyBandwidthEstimate()
    }

    /// Seeds the bandwidth estimator (min/start/max) so the first seconds are not blurry from the ramp-up.
    /// API: `-[RTCPeerConnection setBweMinBitrateBps:currentBitrateBps:maxBitrateBps:]`
    /// (WebRTC.framework/Headers/RTCPeerConnection.h:354, stasel/WebRTC M158).
    private func applyBandwidthEstimate() {
        let ok = connection.setBweMinBitrateBps(
            NSNumber(value: BitratePolicy.minBps), currentBitrateBps: NSNumber(value: BitratePolicy.startBps),
            maxBitrateBps: NSNumber(value: BitratePolicy.maxBps))
        var fields = BitratePolicy.logFields
        fields["applied"] = ok ? "1" : "0"
        log("bwe-config", fields)
    }

    /// Fixa o H.264 CB (`42e01f`, pm=1) via `setCodecPreferences`: é a API padrão e não mexe em texto do SDP.
    /// Sem CB, `CODEC_UNAVAILABLE` (a S03 já registrou que o encoder o tem).
    private func pinCodec(_ transceiver: RTCRtpTransceiver) throws {
        let caps = factory.rtpSenderCapabilities(forKind: kRTCMediaStreamTrackKindVideo).codecs
        let described = caps.map { CodecDescriptor(name: $0.name, parameters: $0.parameters) }
        let wanted = try CodecSelection.selectH264(from: described)
        let chosen = zip(caps, described).filter { _, d in wanted.contains(d) }.map(\.0)
        guard !chosen.isEmpty else { throw MediaEngineError.webrtc("setCodecPreferences: lista vazia") }
        // O Swift só enxerga a variante deprecada `setCodecPreferences(_:)` (void); a com `error:` não é importada.
        // Se a preferência não pegasse, a offer sairia com outros codecs e `SdpInfo.validateOffer` a recusaria.
        transceiver.setCodecPreferences(chosen)
        log("codec-pinned", ["count": "\(chosen.count)"])
    }

    /// 3 Mbps de teto e, em caso de aperto, perder fps antes de resolução (texto legível).
    private func applyEncodingParameters(_ sender: RTCRtpSender) {
        let params = sender.parameters
        for encoding in params.encodings { encoding.maxBitrateBps = NSNumber(value: Self.maxBitrateBps) }
        params.degradationPreference = NSNumber(value: RTCDegradationPreference.maintainResolution.rawValue)
        sender.parameters = params
        let applied = sender.parameters.encodings.first?.maxBitrateBps?.intValue
        log("encoding-parameters", ["maxBitrateBps": applied.map(String.init) ?? "nil"])
    }

    // MARK: MediaPeer

    func makeOffer() async throws -> String {
        let offer: RTCSessionDescription = try await withCheckedThrowingContinuation { cont in
            connection.offer(for: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)) { sdp, error in
                if let sdp { cont.resume(returning: sdp) }
                else { cont.resume(throwing: MediaEngineError.webrtc("offer: \(error?.localizedDescription ?? "?")")) }
            }
        }
        try await setLocal(offer)
        try await waitForGatheringComplete()
        guard let sdp = connection.localDescription?.sdp else { throw MediaEngineError.webrtc("sem localDescription") }
        // Munging mínimo e único: tira candidates fora da LAN (bridges de VM, IPv6, TCP). Ver `SdpCandidateFilter`.
        let filtered = SdpCandidateFilter.keeping(sdp, allowedAddresses: allowedAddresses)
        func count(_ t: String) -> Int { t.components(separatedBy: "a=candidate:").count - 1 }
        log("candidates-filtered", ["gathered": "\(count(sdp))", "kept": "\(count(filtered))"])
        return filtered
    }

    func applyAnswer(_ sdp: String) async throws {
        let answer = RTCSessionDescription(type: .answer, sdp: sdp)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
            connection.setRemoteDescription(answer) { error in
                if let error { cont.resume(throwing: MediaEngineError.webrtc("setRemoteDescription: \(error.localizedDescription)")) }
                else { cont.resume() }
            }
        }
    }

    func sendStats() async -> SendStatsSample? {
        await withCheckedContinuation { (cont: CheckedContinuation<SendStatsSample?, Never>) in
            connection.statistics { report in
                let outbound = report.statistics.values.first {
                    $0.type == "outbound-rtp" && ($0.values["kind"] as? String ?? $0.values["mediaType"] as? String) == "video"
                }
                guard let o = outbound else { return cont.resume(returning: nil) }
                cont.resume(returning: SendStatsSample(
                    timeMs: report.timestamp_us / 1_000,
                    bytesSent: (o.values["bytesSent"] as? NSNumber)?.doubleValue ?? 0,
                    framesSent: (o.values["framesSent"] as? NSNumber)?.doubleValue ?? 0,
                    qualityLimitationReason: o.values["qualityLimitationReason"] as? String))
            }
        }
    }

    func push(_ sampleBuffer: CMSampleBuffer) { pipeline.push(sampleBuffer) }

    /// `dropped` = frames the pipeline could not convert/deliver (non-`complete` SCStream status, bad buffer).
    /// `captured` = delivered + dropped (everything the capture handed over; repeats of the last frame excluded).
    var frameCounters: (captured: Int, dropped: Int) {
        let c = pipeline.snapshot
        return (c.delivered + c.dropped, c.dropped)
    }

    func setIceStateHandler(_ handler: @escaping @Sendable (IceLinkState) -> Void) {
        iceHandler.withLock { $0 = handler }
    }

    func close() {
        pipeline.stop()
        connection.close()
    }

    // MARK: Internos

    private func setLocal(_ sdp: RTCSessionDescription) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
            connection.setLocalDescription(sdp) { error in
                if let error { cont.resume(throwing: MediaEngineError.webrtc("setLocalDescription: \(error.localizedDescription)")) }
                else { cont.resume() }
            }
        }
    }

    /// Espera `complete` consultando o estado (leitura thread-safe da libwebrtc) a cada 50 ms, no máximo 10 s.
    /// Consulta em vez de delegate: o estado pode já ser `complete` antes de qualquer callback e assim não há
    /// janela de corrida; respeita o cancelamento do `Task`.
    private func waitForGatheringComplete() async throws {
        let deadline = ContinuousClock.now + Self.iceGatheringTimeout
        while connection.iceGatheringState != .complete {
            if ContinuousClock.now >= deadline { throw MediaEngineError.iceGatheringTimeout }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private static func link(_ s: RTCIceConnectionState) -> IceLinkState {
        switch s {
        case .failed: .failed
        case .disconnected: .disconnected
        case .closed: .closed
        default: .healthy
        }
    }

    private static func name(_ s: RTCIceConnectionState) -> String {
        switch s {
        case .new: "new"
        case .checking: "checking"
        case .connected: "connected"
        case .completed: "completed"
        case .failed: "failed"
        case .disconnected: "disconnected"
        case .closed: "closed"
        default: "other"
        }
    }

    // MARK: RTCPeerConnectionDelegate (só observação; nenhum candidate é logado)

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        log("ice-connection", ["state": Self.name(newState)])
        iceHandler.withLock { $0 }?(Self.link(newState))
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        log("ice-gathering", ["state": newState == .complete ? "complete" : newState == .gathering ? "gathering" : "new"])
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}
