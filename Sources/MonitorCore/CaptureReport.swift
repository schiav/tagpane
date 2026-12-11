import Foundation

/// Relatório da sonda S05 (`reports/s05-captura.json`). Sem dependência de ScreenCaptureKit.
public struct CaptureReport: Sendable, Equatable {
    public static let targetFPS = 30

    public var result: String            // ok | denied | display_failed | error
    public var displayID: UInt32?
    public var requestedWidth: Int
    public var requestedHeight: Int
    public var effectiveWidth: Int?
    public var effectiveHeight: Int?
    public var pixelFormat: String?
    public var seconds: Int
    public var fpsPerSecond: [Int]
    public var framesComplete: Int
    /// Frames entregues com status diferente de `complete` (idle, blank, suspended…).
    public var framesNonComplete: Int
    public var displaysSeen: [String]
    public var error: String?

    public init(result: String, displayID: UInt32?, requestedWidth: Int, requestedHeight: Int,
                effectiveWidth: Int?, effectiveHeight: Int?, pixelFormat: String?, seconds: Int,
                fpsPerSecond: [Int], framesComplete: Int, framesNonComplete: Int,
                displaysSeen: [String], error: String?) {
        self.result = result; self.displayID = displayID
        self.requestedWidth = requestedWidth; self.requestedHeight = requestedHeight
        self.effectiveWidth = effectiveWidth; self.effectiveHeight = effectiveHeight
        self.pixelFormat = pixelFormat; self.seconds = seconds; self.fpsPerSecond = fpsPerSecond
        self.framesComplete = framesComplete; self.framesNonComplete = framesNonComplete
        self.displaysSeen = displaysSeen; self.error = error
    }

    public static func failure(result: String, seconds: Int, displaysSeen: [String], error: String) -> CaptureReport {
        CaptureReport(result: result, displayID: nil, requestedWidth: DisplayTarget.width, requestedHeight: DisplayTarget.height,
                      effectiveWidth: nil, effectiveHeight: nil, pixelFormat: nil, seconds: seconds,
                      fpsPerSecond: [], framesComplete: 0, framesNonComplete: 0, displaysSeen: displaysSeen, error: error)
    }

    public static func median(_ values: [Int]) -> Double {
        guard !values.isEmpty else { return 0 }
        let s = values.sorted()
        let mid = s.count / 2
        return s.count % 2 == 1 ? Double(s[mid]) : Double(s[mid - 1] + s[mid]) / 2
    }

    public var medianFPS: Double { Self.median(fpsPerSecond) }

    /// Estimativa: frames esperados (segundos × 30) menos os completos. O SCStream não informa descartes.
    public var framesDropped: Int { max(0, seconds * Self.targetFPS - framesComplete) }

    public func jsonData() -> Data {
        let record: [String: Any] = [
            "result": result,
            "display_id": displayID.map { Int($0) } as Any? ?? NSNull(),
            "requested_width": requestedWidth,
            "requested_height": requestedHeight,
            "effective_width": effectiveWidth.map { $0 as Any } ?? NSNull(),
            "effective_height": effectiveHeight.map { $0 as Any } ?? NSNull(),
            "pixel_format": pixelFormat.map { $0 as Any } ?? NSNull(),
            "seconds": seconds,
            "fps_per_second": fpsPerSecond,
            "median_fps": medianFPS,
            "frames_complete": framesComplete,
            "frames_non_complete": framesNonComplete,
            "frames_dropped": framesDropped,
            "frames_dropped_note": "estimativa: segundos×30 − frames completos",
            "displays_seen": displaysSeen,
            "error": error.map { $0 as Any } ?? NSNull(),
        ]
        return (try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]))
            ?? Data("{\"result\":\"error\",\"error\":\"falha ao serializar\"}".utf8)
    }
}
