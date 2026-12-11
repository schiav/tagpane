import CoreMedia
import CoreVideo
import Dispatch
import Foundation
import os
import ScreenCaptureKit
import WebRTC

/// `CMSampleBuffer` do SCStream → `RTCCVPixelBuffer` → `RTCVideoFrame` → `RTCVideoSource` (S08b).
/// Sem cópia: o `RTCCVPixelBuffer` só retém o `CVPixelBuffer` que o SCStream já entregou (NV12), e o
/// encoder do VideoToolbox lê dele.
///
/// F-RD/S1: o SCStream só entrega frames quando a tela muda. Com a tela estática o iPad ficaria preto, então
/// um timer reenvia o último frame (mesmo buffer, timestamp avançado) quando passa `repeatIntervalNs` sem frame novo.
///
/// `push` é chamado da fila da captura e o timer roda numa fila própria. `RTCVideoSource` aceita frames de
/// qualquer thread; o estado mutável fica atrás de um lock, por isso `@unchecked Sendable` é seguro aqui.
final class VideoPipeline: @unchecked Sendable {
    struct Counters: Equatable, Sendable { var delivered = 0, dropped = 0, repeated = 0 }

    static let defaultRepeatIntervalNs: UInt64 = 1_000_000_000

    private struct Last { var buffer: RTCCVPixelBuffer; var timestampNs: Int64; var atNs: UInt64 }
    private struct State { var counters = Counters(); var last: Last?; var stopped = false }

    private let sink: (RTCVideoFrame) -> Void
    private let clock: @Sendable () -> UInt64
    private let repeatIntervalNs: UInt64
    private let state = OSAllocatedUnfairLock(initialState: State())
    private var timer: DispatchSourceTimer?

    /// `sink`/`clock`/`startTimer` existem para teste: o relógio e o disparo do timer são injetáveis
    /// (`tick(nowNs:)` chamado à mão).
    init(
        sink: @escaping (RTCVideoFrame) -> Void,
        repeatIntervalNs: UInt64 = VideoPipeline.defaultRepeatIntervalNs,
        clock: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
        startTimer: Bool = true
    ) {
        self.sink = sink
        self.repeatIntervalNs = repeatIntervalNs
        self.clock = clock
        if startTimer {
            let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "com.schiav.tagpane.frame-repeat", qos: .userInitiated))
            let period = max(repeatIntervalNs / 4, 1_000_000)
            t.schedule(deadline: .now() + .nanoseconds(Int(period)), repeating: .nanoseconds(Int(period)))
            t.setEventHandler { [weak self] in self?.tick(nowNs: self?.clock() ?? 0) }
            timer = t
            t.resume()
        }
    }

    convenience init(source: RTCVideoSource) {
        let capturer = RTCVideoCapturer(delegate: source)
        self.init(sink: { source.capturer(capturer, didCapture: $0) })
    }

    deinit { timer?.cancel() }

    var snapshot: Counters { state.withLock { $0.counters } }

    /// Para o timer e esquece o último frame (libera o IOSurface retido).
    func stop() {
        timer?.cancel()
        timer = nil
        state.withLock { $0.stopped = true; $0.last = nil }
    }

    func push(_ sampleBuffer: CMSampleBuffer) {
        guard let frame = Self.convert(sampleBuffer), let buffer = frame.buffer as? RTCCVPixelBuffer else {
            state.withLock { $0.counters.dropped += 1 }
            return
        }
        let now = clock()
        let accepted = state.withLock { s -> Bool in
            guard !s.stopped else { return false }
            s.last = Last(buffer: buffer, timestampNs: frame.timeStampNs, atNs: now)
            s.counters.delivered += 1
            return true
        }
        if accepted { sink(frame) }
    }

    /// Reenvia o último frame se passou `repeatIntervalNs` desde o último envio (real ou repetido).
    func tick(nowNs: UInt64) {
        let frame: RTCVideoFrame? = state.withLock { s in
            guard !s.stopped, var last = s.last, nowNs >= last.atNs, nowNs - last.atNs >= repeatIntervalNs else { return nil }
            last.timestampNs += Int64(nowNs - last.atNs)
            last.atNs = nowNs
            s.last = last
            s.counters.repeated += 1
            return RTCVideoFrame(buffer: last.buffer, rotation: ._0, timeStampNs: last.timestampNs)
        }
        if let frame { sink(frame) }
    }

    /// `nil` para frame que não é `.complete` (idle/blank/suspended…), sem imagem ou com buffer inválido.
    static func convert(_ sampleBuffer: CMSampleBuffer) -> RTCVideoFrame? {
        guard CMSampleBufferIsValid(sampleBuffer), isComplete(sampleBuffer),
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return nil }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isValid, pts.isNumeric else { return nil }
        let ns = Int64(CMTimeGetSeconds(pts) * 1_000_000_000)
        return RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: pixelBuffer), rotation: ._0, timeStampNs: ns)
    }

    static func isComplete(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int
        else { return false }
        return SCFrameStatus(rawValue: raw) == .complete
    }
}
