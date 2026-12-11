import CoreMedia
import Dispatch
import Foundation
import MonitorCore
import ScreenCaptureKit

/// Captura contínua do display para o WebRTC (S08b). Diferente de `ScreenCapture.capture` (sonda de N segundos),
/// entrega cada `CMSampleBuffer` ao `onFrame`, que roda na fila serial da captura (não no ator).
/// O filtro de frames incompletos fica no `VideoPipeline`.
public actor StreamingCapture: MediaCapture {
    private var stream: SCStream?
    private var forwarder: FrameForwarder?
    /// `stop()` chamado enquanto `start` esperava (o ator reentra nos awaits): o stream recém-ligado é desligado.
    private var stopRequested = false

    private let onStreamError: @Sendable () -> Void

    /// `onStreamError`: o SCStream morreu sozinho (permissão revogada, display removido…), não por `stop()`.
    public init(onStreamError: @escaping @Sendable () -> Void = {}) { self.onStreamError = onStreamError }

    func start(displayID: UInt32, onFrame: @escaping @Sendable (CMSampleBuffer) -> Void) async throws {
        guard stream == nil else { throw MediaEngineError.alreadyRunning }
        stopRequested = false
        let content: SCShareableContent
        do { content = try await SCShareableContent.current } catch {
            throw MediaEngineError.capture("\(error)")
        }
        if stopRequested { throw CancellationError() }
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw MediaEngineError.capture("display \(displayID) não encontrado")
        }
        let config = SCStreamConfiguration()
        config.width = ScreenCapture.width
        config.height = ScreenCapture.height
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange   // NV12: o VideoToolbox lê direto
        config.minimumFrameInterval = CMTime(value: 1, timescale: ScreenCapture.framesPerSecond)
        config.showsCursor = true   // the iPad is a monitor: the pointer must show up on it

        let forwarder = FrameForwarder(onFrame: onFrame, onError: onStreamError)
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: forwarder)
        let queue = DispatchQueue(label: "com.schiav.tagpane.stream-capture", qos: .userInteractive)
        try stream.addStreamOutput(forwarder, type: .screen, sampleHandlerQueue: queue)
        do { try await stream.startCapture() } catch { throw MediaEngineError.capture("\(error)") }
        if stopRequested {
            forwarder.close()
            try? await stream.stopCapture()
            try? stream.removeStreamOutput(forwarder, type: .screen)
            throw CancellationError()
        }
        self.stream = stream
        self.forwarder = forwarder
    }

    func stop() async {
        stopRequested = true
        guard let stream else { return }
        self.stream = nil
        forwarder?.close()
        try? await stream.stopCapture()
        if let forwarder { try? stream.removeStreamOutput(forwarder, type: .screen) }
        forwarder = nil
    }
}

/// Recebe os callbacks do SCStream (fila própria) e repassa. `closed` evita entregar frames depois do stop.
private final class FrameForwarder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    // @unchecked Sendable: só `closed` muda, sempre sob o lock; `onFrame` é imutável e @Sendable.
    private let onFrame: @Sendable (CMSampleBuffer) -> Void
    private let onError: @Sendable () -> Void
    private let closed = NSLock()
    private var isClosed = false

    init(onFrame: @escaping @Sendable (CMSampleBuffer) -> Void, onError: @escaping @Sendable () -> Void) {
        self.onFrame = onFrame
        self.onError = onError
    }

    /// Devolve se já estava fechado.
    @discardableResult func close() -> Bool {
        closed.lock(); defer { closed.unlock() }
        let was = isClosed
        isClosed = true
        return was
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        closed.lock(); let c = isClosed; closed.unlock()
        if !c { onFrame(sampleBuffer) }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        // O stream morreu (ex.: permissão revogada). Se não fomos nós que fechamos (stop), avisa o dono
        // para encerrar a sessão com o código real em vez de deixá-la em STREAMING sem vídeo.
        if !close() { onError() }
    }
}
