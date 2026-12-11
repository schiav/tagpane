import Foundation

/// Contadores do `outbound-rtp` de vídeo lidos a cada 1 s (S08b). Sem tipos do WebRTC.
public struct SendStatsSample: Equatable, Sendable {
    public var timeMs: Double
    public var bytesSent: Double
    public var framesSent: Double
    public var qualityLimitationReason: String?

    public init(timeMs: Double, bytesSent: Double, framesSent: Double, qualityLimitationReason: String?) {
        self.timeMs = timeMs
        self.bytesSent = bytesSent
        self.framesSent = framesSent
        self.qualityLimitationReason = qualityLimitationReason
    }
}

public struct SendRate: Equatable, Sendable {
    public var fps: Double
    public var kbps: Double
    public var qualityLimitationReason: String?
}

/// fps e kbit/s enviados a partir da diferença entre duas amostras consecutivas.
public struct SendStatsCalculator: Sendable {
    private var previous: SendStatsSample?

    public init() {}

    /// `nil` na primeira amostra, com relógio parado ou com contador que voltou atrás (reinício do encoder).
    public mutating func add(_ sample: SendStatsSample) -> SendRate? {
        defer { previous = sample }
        guard let p = previous else { return nil }
        let dt = (sample.timeMs - p.timeMs) / 1_000
        guard dt > 0, sample.bytesSent >= p.bytesSent, sample.framesSent >= p.framesSent else { return nil }
        return SendRate(
            fps: (sample.framesSent - p.framesSent) / dt,
            kbps: (sample.bytesSent - p.bytesSent) * 8 / 1_000 / dt,
            qualityLimitationReason: sample.qualityLimitationReason)
    }
}

/// Deixa passar um evento a cada `intervalMs` (stats a 1 s no motor, log a 5 s).
public struct MediaLogGate: Sendable {
    private let intervalMs: Double
    private var last: Double?

    public init(intervalMs: Double) { self.intervalMs = intervalMs }

    public mutating func allow(nowMs: Double) -> Bool {
        if let last, nowMs - last < intervalMs { return false }
        last = nowMs
        return true
    }
}

/// Munging mínimo da offer (S08b): a libwebrtc junta candidates de todas as interfaces (bridge de VM,
/// IPv6, TCP). O receptor só alcança o IPv4 da LAN, e a `SdpInfo` recusa o resto; então removemos as linhas
/// `a=candidate` cujo endereço não está na lista. Nada mais no SDP é alterado.
public enum SdpCandidateFilter {
    public static func keeping(_ sdp: String, allowedAddresses: Set<String>) -> String {
        let eol = sdp.contains("\r\n") ? "\r\n" : "\n"
        let lines = sdp.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        let kept = lines.filter { line in
            guard line.hasPrefix("a=candidate:") else { return true }
            let f = line.split(separator: " ")
            // a=candidate:<found> <comp> <proto> <prio> <addr> <port> typ <type> ...
            guard f.count >= 8, f[2].lowercased() == "udp" else { return false }
            return allowedAddresses.contains(String(f[4]))
        }
        return kept.joined(separator: eol)
    }
}
