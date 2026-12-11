import CoreMedia
import Foundation
import MonitorCore
import Testing
@testable import MonitorMedia

/// Capture falsa que empurra frames sintéticos (NV12) para o peer REAL da libwebrtc.
final class SyntheticCapture: MediaCapture, @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    func start(displayID: UInt32, onFrame: @escaping @Sendable (CMSampleBuffer) -> Void) async throws {
        let t = Task.detached {
            var i = 0.0
            while !Task.isCancelled {
                onFrame(Synthetic.sampleBuffer(
                    status: .complete, ptsSeconds: 100 + i / 30,
                    pixelBuffer: Synthetic.pixelBuffer(width: 1024, height: 768)))
                i += 1
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        lock.withLock { task = t }
    }
    func stop() async { lock.withLock { task?.cancel(); task = nil } }
}

/// R3/R4 antes do iPad: peer REAL da libwebrtc (frames sintéticos), offer real passando pela `SdpInfo`.
@Suite(.serialized) struct RealOfferTests {
    static func lanAddresses() -> [String] {
        LocalInterfaces.ipv4Addresses().filter { $0.hasPrefix("192.168.") || $0.hasPrefix("10.") }
    }

    @Test func realOfferIsH264CbOnlyWithLanIPv4Candidates() async throws {
        let lan = Self.lanAddresses()
        try #require(!lan.isEmpty, "sem IPv4 de LAN nesta máquina")
        let host = lan.first!
        let events = Events()
        let engine = MediaEngine(
            allowedCandidateAddresses: [host], statsInterval: .seconds(1),
            makePeer: { try PeerSession(allowedAddresses: $0, log: $1) }, capture: SyntheticCapture(),
            log: { events.add($0, $1) }, onStats: { _ in })
        let sdp = try await engine.start(displayID: 0)
        defer { Task { await engine.stop() } }

        // Resumo seguro + validação (o motor já validou; repetimos para registrar).
        let summary = try SdpInfo.summary(of: sdp).get()
        _ = try SdpInfo.validateOffer(sdp).get()
        #expect(summary.video == 1 && summary.audio == 0 && summary.application == 0)
        #expect(summary.candidates.total >= 1)
        #expect(summary.candidates.total == summary.candidates.ipv4)
        #expect(summary.candidates.mdns == 0 && summary.candidates.ipv6 == 0 && summary.candidates.tcp == 0)
        #expect(!sdp.contains(".local"))
        #expect(summary.fmtp.contains { $0.contains("profile-level-id=42e01f") })
        #expect(sdp.contains("a=sendonly"))
        #expect(!sdp.contains("VP8") && !sdp.contains("VP9") && !sdp.contains("AV1"))

        if let path = ProcessInfo.processInfo.environment["S08B_OFFER_REPORT"] {
            var lines = ["# Resumo seguro da offer REAL (sem SDP, IP, porta, ufrag/pwd ou fingerprint)"]
            for (k, v) in summary.logDetails.sorted(by: { $0.key < $1.key }) { lines.append("\(k): \(v)") }
            lines.append("sendonly: true")
            lines.append("candidates_somente_ipv4_da_lan: \(summary.candidates.total == summary.candidates.ipv4)")
            for (name, d) in events.all where name != "offer-summary" {
                lines.append("evento \(name): " + d.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(separator: " "))
            }
            try lines.joined(separator: "\n").appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        await engine.stop()
    }

    @Test func realPeerStopsCleanlyAndCanBeRecreated() async throws {
        let lan = Self.lanAddresses()
        try #require(!lan.isEmpty)
        for _ in 0..<2 {
            let engine = MediaEngine(
                allowedCandidateAddresses: [lan[0]], statsInterval: .seconds(1),
                makePeer: { try PeerSession(allowedAddresses: $0, log: $1) }, capture: SyntheticCapture(),
                log: { _, _ in }, onStats: { _ in })
            _ = try await engine.start(displayID: 0)
            await engine.stop()
            #expect(await !engine.isRunning)
        }
    }
}
