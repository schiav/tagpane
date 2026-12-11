import Foundation
import MonitorCore
import Testing
import WebRTC
@testable import MonitorMedia

// R-D2: a answer REAL de um peer libwebrtc (receptor no mesmo processo) passa pela validação nova?
// Só roda com RD2_REAL=1. Registra só a CLASSE dos candidates (sem endereços).
@Suite(.serialized) struct RealAnswerValidationTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["RD2_REAL"] != nil))
    func realLibwebrtcAnswerIsNotRefusedByTheNewValidation() async throws {
        let host = try #require(LocalInterfaces.ipv4Addresses().first { $0.hasPrefix("192.168.") || $0.hasPrefix("10.") })
        let engine = MediaEngine(
            allowedCandidateAddresses: [host], statsInterval: .seconds(1),
            makePeer: { try PeerSession(allowedAddresses: $0, log: $1) }, capture: SyntheticCapture(),
            log: { _, _ in }, onStats: { _ in })
        let offer = try await engine.start(displayID: 0)
        let box = RecvBox()
        let cfg = RTCConfiguration(); cfg.sdpSemantics = .unifiedPlan; cfg.iceServers = []; cfg.tcpCandidatePolicy = .disabled
        box.pc = box.factory.peerConnection(with: cfg, constraints: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil), delegate: nil)
        let pc = try #require(box.pc)
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
            pc.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: offer)) { e in e.map { c.resume(throwing: $0) } ?? c.resume() } }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
            pc.setLocalDescriptionWithCompletionHandler { e in e.map { c.resume(throwing: $0) } ?? c.resume() } }
        for _ in 0..<200 where pc.iceGatheringState != .complete { try await Task.sleep(for: .milliseconds(50)) }
        let sdp = try #require(pc.localDescription?.sdp)
        var classes: [String] = []
        for l in sdp.components(separatedBy: "\r\n") where l.hasPrefix("a=candidate:") {
            let f = l.split(separator: " ")
            let a = String(f[4])
            let cls = a.contains(":") ? "ipv6" : a.hasSuffix(".local") ? "mdns" : a.hasPrefix(host.split(separator: ".").dropLast().joined(separator: ".") + ".") ? "ipv4-mesmo-/24" : "ipv4-outro"
            classes.append("\(f[2]) \(cls) typ \(f[7])")
        }
        Probe.emit("RD2 candidates da answer real: \(classes)")
        pc.close(); box.pc = nil
        let result = SdpInfo.validateAnswer(sdp, allowedProfileLevelIDs: ["42e01f"], allowedCandidateAddresses: [host])
        await engine.stop()
        if case .failure(let r) = result { Issue.record("answer REAL de peer libwebrtc recusada pela validação: \(r); candidates: \(classes)") }
    }
}
