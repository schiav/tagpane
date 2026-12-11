import CoreMedia
import Darwin
import Foundation
import MonitorCore
import Testing
import WebRTC
@testable import MonitorMedia

// R-D: soak com peer REAL (host) + receptor libwebrtc no mesmo processo (loopback na LAN), frames sintéticos
// 1024x768@30. Só roda com RD_SOAK=<segundos por sessão>,<sessões>. Registra RSS e nº de threads.
enum Probe {
    static func rssKB() -> Int {
        var info = mach_task_basic_info(); var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / 4)
        let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: 1) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) } }
        return kr == KERN_SUCCESS ? Int(info.resident_size / 1024) : -1
    }
    static func threads() -> Int {
        var list: thread_act_array_t?; var n = mach_msg_type_number_t(0)
        guard task_threads(mach_task_self_, &list, &n) == KERN_SUCCESS else { return -1 }
        if let list { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(n) * MemoryLayout<thread_t>.size)) }
        return Int(n)
    }
    static func emit(_ s: String) {
        let line = s + "\n"
        if let p = ProcessInfo.processInfo.environment["RD_SOAK_OUT"], let h = FileHandle(forWritingAtPath: p) ?? { FileManager.default.createFile(atPath: p, contents: nil); return FileHandle(forWritingAtPath: p) }() {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        }
    }
}

final class RecvBox: @unchecked Sendable {
    let factory = WebRTCFactory.makeFactory()
    var pc: RTCPeerConnection?
}

@Suite(.serialized) struct MediaSoakTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["RD_SOAK"] != nil))
    func loopbackSessions() async throws {
        let spec = ProcessInfo.processInfo.environment["RD_SOAK"]!.split(separator: ",").compactMap { Int($0) }
        let seconds = spec[0], sessions = spec.count > 1 ? spec[1] : 1
        let host = try #require(LocalInterfaces.ipv4Addresses().first { $0.hasPrefix("192.168.") || $0.hasPrefix("10.") })
        // Scripts/soak.sh reads `pid=` to sample this process with `ps`.
        Probe.emit("# start rss=\(Probe.rssKB())KB threads=\(Probe.threads()) pid=\(getpid())")
        for s in 1...sessions {
            let reports = Reports(), events = Events()
            let engine = MediaEngine(
                allowedCandidateAddresses: [host], statsInterval: .seconds(1),
                makePeer: { try PeerSession(allowedAddresses: $0, log: $1) }, capture: SyntheticCapture(),
                log: { events.add($0, $1) }, onStats: { reports.add($0) })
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
            let negotiated = try await engine.applyAnswer(sdp)
            Probe.emit("# session \(s) answer ok profile=\(negotiated.profileLevelID) rss=\(Probe.rssKB())KB threads=\(Probe.threads())")
            for t in stride(from: 10, through: seconds, by: 10) {
                try await Task.sleep(for: .seconds(10))
                let last = reports.all.last
                Probe.emit("s\(s) t=\(t)s rss=\(Probe.rssKB())KB threads=\(Probe.threads()) ice=\(pc.iceConnectionState.rawValue) fps=\(last.map { String(format: "%.1f", $0.fps) } ?? "-") kbps=\(last.map { String(format: "%.0f", $0.kbps) } ?? "-")")
            }
            await engine.stop()
            pc.close(); box.pc = nil
            try await Task.sleep(for: .seconds(2))
            Probe.emit("# session \(s) stopped rss=\(Probe.rssKB())KB threads=\(Probe.threads()) events=\(events.names.suffix(3))")
        }
    }
}

@Suite(.serialized) struct MediaLogTests {
    /// RD-I3: o erro da libwebrtc ao aplicar uma answer ruim vai inteiro para o log (`answer-failed`: "\(error)").
    /// Se a mensagem do erro repete linhas do SDP (fingerprint/ice-pwd/IP), o `s08.jsonl` vaza o que o plano proíbe.
    @Test func applyAnswerFailureDoesNotEchoSdpLines() async throws {
        let host = try #require(LocalInterfaces.ipv4Addresses().first { $0.hasPrefix("192.168.") || $0.hasPrefix("10.") })
        let engine = MediaEngine(
            allowedCandidateAddresses: [host], statsInterval: .seconds(1),
            makePeer: { try PeerSession(allowedAddresses: $0, log: $1) }, capture: SyntheticCapture(),
            log: { _, _ in }, onStats: { _ in })
        _ = try await engine.start(displayID: 0)
        defer { Task { await engine.stop() } }
        // Passa na SdpInfo (1 m=video H264 42e01f), mas o fingerprint e o ice-pwd são inválidos para a libwebrtc.
        let secretPwd = "SECRETPWD0123456789ABCDEFGH", secretFp = "ZZ:SECRET:FINGERPRINT"
        let sdp = [
            "v=0", "o=- 1 2 IN IP4 198.51.100.7", "s=-", "t=0 0", "a=group:BUNDLE 0",
            "m=video 9 UDP/TLS/RTP/SAVPF 102", "c=IN IP4 198.51.100.7", "a=ice-ufrag:abcd", "a=ice-pwd:\(secretPwd)",
            "a=fingerprint:sha-256 \(secretFp)", "a=setup:active", "a=mid:0", "a=recvonly", "a=rtcp-mux",
            "a=rtpmap:102 H264/90000", "a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f", "",
        ].joined(separator: "\r\n")
        do { _ = try await engine.applyAnswer(sdp); Issue.record("answer inválida foi aplicada?") } catch {
            let text = "\(error)"
            Probe.emit("answer-failed error text: \(text)")
            #expect(!text.contains(secretPwd) && !text.contains(secretFp) && !text.contains("198.51.100.7"),
                    "mensagem de erro do applyAnswer repete linhas do SDP: \(text)")
        }
    }
}

@Suite(.serialized) struct MediaStatsAfterCloseTests {
    /// Suspeita RD-S1: `sendStats()` espera um callback da libwebrtc dentro de um continuation; se o peer foi
    /// fechado, o callback pode nunca vir e o `Task` de stats (que retém o peer) fica preso para sempre.
    @Test func sendStatsAfterCloseReturns() async throws {
        let peer = try PeerSession(allowedAddresses: ["192.0.2.10"], log: { _, _ in })
        peer.close()
        let done = Task { await peer.sendStats() }
        let result: String = await withTaskGroup(of: String.self) { g in
            g.addTask { _ = await done.value; return "returned" }
            g.addTask { try? await Task.sleep(for: .seconds(5)); return "HUNG" }
            let first = await g.next()!; g.cancelAll(); return first
        }
        Probe.emit("sendStats after close: \(result)")
        #expect(result == "returned")
    }
}
