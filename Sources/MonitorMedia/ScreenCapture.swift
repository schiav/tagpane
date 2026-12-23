import CoreGraphics
import CoreMedia
import CoreVideo
import Dispatch
import Foundation
import MonitorCore
import os
import ScreenCaptureKit

/// Enumeração dos displays online via CoreGraphics, convertida para o tipo puro do `DisplayTarget`.
public enum DisplayEnumerator {
    public static func current() -> (displays: [DisplayCandidate], primaryID: UInt32) {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        let list = ids.prefix(Int(count)).map { id -> DisplayCandidate in
            let b = CGDisplayBounds(id)
            let scale: Double
            if let mode = CGDisplayCopyDisplayMode(id), mode.width > 0 {
                scale = Double(mode.pixelWidth) / Double(mode.width)
            } else {
                scale = 1
            }
            return DisplayCandidate(
                id: id, bounds: DisplayRect(x: b.origin.x, y: b.origin.y, width: b.width, height: b.height),
                width: b.width, height: b.height, scaleFactor: scale, isInternal: CGDisplayIsBuiltin(id) != 0,
                identity: DisplayIdentity(
                    vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id), serial: CGDisplaySerialNumber(id)))
        }
        return (list, CGMainDisplayID())
    }
}

public enum ScreenCaptureError: Error, CustomStringConvertible {
    case permissionDenied(String)
    case displayNotFound(UInt32)
    case streamStopped(String)
    case other(String)

    public var description: String {
        switch self {
        case .permissionDenied(let d): "permissão de Gravação de Tela negada: \(d)"
        case .displayNotFound(let id): "display \(id) não encontrado no SCShareableContent"
        case .streamStopped(let d): "stream parou: \(d)"
        case .other(let d): d
        }
    }
}

/// Resultado bruto da captura (sem tipos SCK): contagem por segundo e dimensões efetivas.
public struct CaptureSamples: Sendable {
    public var fpsPerSecond: [Int]
    public var framesComplete: Int
    public var framesNonComplete: Int
    public var effectiveWidth: Int?
    public var effectiveHeight: Int?
    public var pixelFormat: String?
}

/// Captura de um display via `SCStream` (D8/R10). O ator é dono do ciclo de vida do stream; os callbacks de
/// frame rodam numa fila serial própria e só tocam o `FrameCounter`, protegido por lock. Nenhum tipo
/// ScreenCaptureKit sai deste arquivo.
public actor ScreenCapture {
    public static let width = 1024
    public static let height = 768
    public static let framesPerSecond: Int32 = 30

    public init() {}

    public func capture(displayID: UInt32, seconds: Int) async throws -> CaptureSamples {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.current
        } catch {
            throw Self.classify(error)
        }
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenCaptureError.displayNotFound(displayID)
        }

        let config = SCStreamConfiguration()
        config.width = Self.width
        config.height = Self.height
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange // '420v'
        config.minimumFrameInterval = CMTime(value: 1, timescale: Self.framesPerSecond)
        config.showsCursor = true   // the iPad is a monitor: the pointer must show up on it
        // queueDepth: padrão do sistema (cartão S05).

        let counter = FrameCounter(seconds: seconds)
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: config, delegate: counter)
        let queue = DispatchQueue(label: "com.schiav.tagpane.capture", qos: .userInteractive)
        try stream.addStreamOutput(counter, type: .screen, sampleHandlerQueue: queue)

        do {
            try await stream.startCapture()
        } catch {
            throw Self.classify(error)
        }
        counter.markStart()
        try? await Task.sleep(for: .seconds(seconds))
        try? await stream.stopCapture()
        try? stream.removeStreamOutput(counter, type: .screen)

        if let stopError = counter.stopError {
            throw ScreenCaptureError.streamStopped(stopError)
        }
        return counter.samples()
    }

    private static func classify(_ error: any Error) -> ScreenCaptureError {
        let ns = error as NSError
        let text = "\(ns.domain) \(ns.code): \(ns.localizedDescription)"
        if ns.domain == SCStreamErrorDomain, ns.code == SCStreamError.Code.userDeclined.rawValue {
            return .permissionDenied(text)
        }
        return .other(text)
    }
}

/// Conta frames `complete` por segundo desde `markStart()`. Estado único atrás de um lock.
private final class FrameCounter: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    private struct State {
        var startNanos: UInt64 = 0
        var perSecond: [Int]
        var complete = 0
        var nonComplete = 0
        var width: Int?
        var height: Int?
        var format: String?
        var stopError: String?
    }

    private let state: OSAllocatedUnfairLock<State>

    init(seconds: Int) {
        state = OSAllocatedUnfairLock(initialState: State(perSecond: [Int](repeating: 0, count: max(0, seconds))))
    }

    func markStart() {
        state.withLock { $0.startNanos = DispatchTime.now().uptimeNanoseconds }
    }

    var stopError: String? { state.withLock { $0.stopError } }

    func samples() -> CaptureSamples {
        state.withLock {
            CaptureSamples(fpsPerSecond: $0.perSecond, framesComplete: $0.complete, framesNonComplete: $0.nonComplete,
                           effectiveWidth: $0.width, effectiveHeight: $0.height, pixelFormat: $0.format)
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        var isComplete = false
        if let arr = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let raw = arr.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete {
            isComplete = true
        }
        // Só valores simples entram no lock: o CVPixelBuffer não sai desta função.
        var dims: (w: Int, h: Int, fmt: String)?
        if isComplete, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) {
            dims = (CVPixelBufferGetWidth(pb), CVPixelBufferGetHeight(pb), Self.fourCC(CVPixelBufferGetPixelFormatType(pb)))
        }
        let complete = dims != nil
        let seen = dims
        state.withLock { s in
            guard s.startNanos != 0 else { return }
            guard complete, let d = seen else { s.nonComplete += 1; return }
            s.complete += 1
            if s.width == nil { s.width = d.w; s.height = d.h; s.format = d.fmt }
            let sec = Int((now &- s.startNanos) / 1_000_000_000)
            if sec < s.perSecond.count { s.perSecond[sec] += 1 }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let ns = error as NSError
        state.withLock { $0.stopError = "\(ns.domain) \(ns.code): \(ns.localizedDescription)" }
    }

    private static func fourCC(_ v: OSType) -> String {
        let bytes = [UInt8((v >> 24) & 255), UInt8((v >> 16) & 255), UInt8((v >> 8) & 255), UInt8(v & 255)]
        return String(decoding: bytes, as: UTF8.self)
    }
}
