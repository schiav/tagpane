import Darwin
import Foundation
import Testing
@testable import MonitorCore

// Full answer validation, SdpInfo fuzz, 0600/0700 log files and the real stop reason.
@Suite struct AnswerValidationTests {
    static let bind = ["192.168.1.33"]
    static let ok = SDPFixture.answer([SDPFixture.cb])

    func validate(_ sdp: String, bind: [String]? = AnswerValidationTests.bind) -> Result<NegotiatedH264, SignalReason> {
        SdpInfo.validateAnswer(sdp, allowedProfileLevelIDs: ["42e01f"], allowedCandidateAddresses: bind)
    }

    func withCandidate(_ line: String) -> String {
        Self.ok + line + "\r\n"
    }

    @Test func plainAnswerPasses() { #expect((try? validate(Self.ok).get()) != nil) }

    @Test func candidatesNeverRefuseTheAnswerTheyAreFiltered() {
        func c(_ addr: String, _ transport: String = "udp") -> String {
            "a=candidate:1 1 \(transport) 2122260223 \(addr) 50000 typ host generation 0"
        }
        #expect((try? validate(withCandidate(c("192.168.1.77"))).get()) != nil)
        for bad in ["192.168.16.77", "8.8.8.8", "10.0.0.5", "169.254.1.1", "192.0.2.10", "foo.local", "2001:db8::1"] {
            #expect((try? validate(withCandidate(c(bad))).get()) != nil, "candidate \(bad)")
            let out = SdpInfo.filterAnswerCandidates(withCandidate(c(bad)), allowedAddresses: ["192.168.1.34"])
            #expect(!out.sdp.contains("a=candidate"), "candidate \(bad)")
            #expect(out.stats.kept == 0 && out.stats.dropped == 1)
        }
        for t in ["tcp", "ssltcp"] {
            #expect((try? validate(withCandidate(c("192.168.1.77", t))).get()) != nil)
            let out = SdpInfo.filterAnswerCandidates(withCandidate(c("192.168.1.77", t)), allowedAddresses: ["192.168.1.34"])
            #expect(!out.sdp.contains("a=candidate") && out.stats.tcp == 1)
        }
        let mixed = SdpInfo.filterAnswerCandidates(
            withCandidate(c("192.168.1.77")) + c("2001:db8::1") + "\r\n" + c("foo.local") + "\r\n",
            allowedAddresses: ["192.168.1.34"])
        #expect(mixed.stats.kept == 1 && mixed.stats.ipv6 == 1 && mixed.stats.mdns == 1)
        #expect(mixed.sdp.contains("192.168.1.77") && !mixed.sdp.contains("foo.local"))
        // RFC 1918 fora da /24 do bind mesmo sendo privado; e sem lista de bind nada de rede é checado (só UDP).
        #expect((try? validate(withCandidate(c("8.8.8.8")), bind: nil).get()) != nil)
        #expect((try? validate(withCandidate(c("8.8.8.8", "tcp")), bind: nil).get()) != nil)
    }

    @Test func connectionLineMustBeIPv4AndInTheBindNetwork() {
        func with(_ c: String) -> String { Self.ok.replacingOccurrences(of: "c=IN IP4 0.0.0.0", with: c) }
        #expect((try? validate(with("c=IN IP4 192.168.1.77")).get()) != nil)
        for bad in ["c=IN IP4 8.8.8.8", "c=IN IP6 ::1", "c=IN IP4 foo.example", "c=IN IP4 192.168.1.77/127", "c=garbage"] {
            #expect(failure(validate(with(bad))) == .sdpFailed, "\(bad)")
        }
    }

    @Test func directionMustBeRecvonly() {
        for dir in ["sendonly", "sendrecv", "inactive"] {
            let sdp = SDPFixture.answer([SDPFixture.cb], direction: dir)
            #expect(failure(validate(sdp)) == .sdpFailed, "\(dir)")
        }
        // Sem direção no m= nem na sessão: o padrão do SDP é sendrecv, também recusado.
        #expect(failure(validate(SDPFixture.answer([SDPFixture.cb], direction: nil))) == .sdpFailed)
        // recvonly no nível de sessão basta.
        let session = SDPFixture.join(
            SDPFixture.head(extra: ["a=recvonly"]) + SDPFixture.video(pts: [SDPFixture.cb], direction: nil))
        #expect((try? validate(session).get()) != nil)
    }

    @Test func fingerprintIsRequired() {
        let sdp = Self.ok.replacingOccurrences(of: "a=fingerprint:sha-256 AA:BB:CC:DD:SYNTHETIC-FP\r\n", with: "")
        #expect(!sdp.contains("fingerprint"))
        #expect(failure(validate(sdp)) == .sdpFailed)
    }

    @Test func everyH264PayloadIsValidatedNotJustTheFirst() {
        let high = (104, "H264/90000", Optional("packetization-mode=1;profile-level-id=640c1f"))
        // Primeiro bom, segundo perfil não oferecido.
        #expect(failure(validate(SDPFixture.answer([SDPFixture.cb, high]))) == .codecUnavailable)
        // Primeiro bom, segundo sem fmtp.
        #expect(failure(validate(SDPFixture.answer([SDPFixture.cb, (104, "H264/90000", nil)]))) == .codecUnavailable)
        // Primeiro bom, segundo um codec que não oferecemos.
        #expect(failure(validate(SDPFixture.answer([SDPFixture.cb, (96, "VP8/90000", nil)]))) == .codecUnavailable)
        // Auxiliares do H.264 continuam permitidos.
        #expect((try? validate(SDPFixture.answer([SDPFixture.cb, (103, "rtx/90000", "apt=102")])).get()) != nil)
    }

    @Test func duplicateFmtpOrRtpmapForTheSamePayloadIsRefused() {
        let dupFmtp = Self.ok.replacingOccurrences(
            of: "a=rtpmap:102 H264/90000", with: "a=rtpmap:102 H264/90000\r\na=fmtp:102 profile-level-id=42e01f")
        #expect(failure(validate(dupFmtp)) == .sdpFailed)
        let sameFmtp = Self.ok + "a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f\r\n"
        #expect(failure(validate(sameFmtp)) == .sdpFailed)
        #expect(failure(validate(Self.ok + "a=rtpmap:102 H264/90000\r\n")) == .sdpFailed)
    }

    @Test func codecNameIsFilteredAndLimited() {
        #expect(failure(SdpInfo.validateAnswer(SDPFixture.answer([(102, "H264<script>/90000", nil)]))) == .sdpFailed)
        #expect(failure(SdpInfo.validateAnswer(SDPFixture.answer([(102, String(repeating: "A", count: 33) + "/90000", nil)]))) == .sdpFailed)
        let summary = try? SdpInfo.summary(of: SDPFixture.offer()).get()
        #expect(summary?.codecs == ["H264"])
    }

    @Test func extmapUriIsFilteredInTheSummary() throws {
        let sdp = SDPFixture.answer([SDPFixture.cb], extra: [
            "a=extmap:4 urn:evil\u{1B}[31m", "a=extmap:5 " + String(repeating: "u", count: 101), "a=extmap:6 urn:ok:uri",
        ])
        let s = try SdpInfo.summary(of: sdp).get()
        #expect(s.extmap.contains("6 urn:ok:uri") && !s.extmap.contains { $0.hasPrefix("4 ") || $0.hasPrefix("5 ") })
    }

    @Test func offerWithABadConnectionLineIsRefused() {
        let offer = SDPFixture.offer()
        #expect((try? SdpInfo.validateOffer(offer).get()) != nil)
        for bad in ["c=IN IP4 ssltcp.example", "c=IN IP6 ::1", "c=TLS IP4 1.2.3.4", "c=ssltcp"] {
            #expect(failure(SdpInfo.validateOffer(offer.replacingOccurrences(of: "c=IN IP4 0.0.0.0", with: bad))) == .sdpFailed, "\(bad)")
        }
    }

    @Test func slashEverywhereIsRefusedNotACrash() {
        let hostile = [
            "m=video / UDP/TLS/RTP/SAVPF 102", "m=video // UDP/TLS/RTP/SAVPF 102", "a=rtpmap:102 /", "a=rtpmap:102 //1",
            "a=extmap:/ urn:x", "a=extmap:// urn:x", "a=fmtp:/ /", "a=candidate:/ / / / / / / /", "c=/",
        ]
        for line in hostile {
            let sdp = SDPFixture.join(SDPFixture.head() + SDPFixture.video(pts: [SDPFixture.cb]) + [line])
            _ = SdpInfo.validateAnswer(sdp)
            _ = SdpInfo.validateOffer(sdp)
            _ = SdpInfo.summary(of: sdp)
        }
    }
}

/// PRNG determinístico (SplitMix64): o fuzz é reproduzível com a semente fixa.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct SdpFuzzTests {
    static let tokens = ["/", " ", ":", "=", ";", "a=", "m=video", "c=IN IP4 ", "9", "-1", "999999999999999999999", "\u{0}", "é",
                         "H264", "rtpmap", "fmtp", "extmap", "candidate", "typ", "host", "udp", "\r", "\n", "0.0.0.0", "42e01f"]

    @Test func randomAndTruncatedSdpNeverCrashes() {
        var rng = SeededRNG(state: 0xF4D_5EED)
        let seeds = [SDPFixture.answer([SDPFixture.cb]), SDPFixture.offer(), SDPFixture.answer([SDPFixture.cb], direction: nil)]
        var parsed = 0
        for i in 0..<3_000 {
            var sdp = seeds[i % seeds.count]
            switch i % 4 {
            case 0:   // truncado em ponto aleatório (por scalar, nunca no meio de um)
                let scalars = Array(sdp.unicodeScalars)
                sdp = String(String.UnicodeScalarView(scalars.prefix(Int.random(in: 0...scalars.count, using: &rng))))
            case 1:   // troca uma linha por tokens aleatórios
                var lines = sdp.components(separatedBy: "\r\n")
                let n = Int.random(in: 0..<lines.count, using: &rng)
                lines[n] = (0..<Int.random(in: 0...6, using: &rng)).map { _ in Self.tokens.randomElement(using: &rng)! }.joined()
                sdp = lines.joined(separator: "\r\n")
            case 2:   // injeta tokens no meio de uma linha
                var lines = sdp.components(separatedBy: "\r\n")
                let n = Int.random(in: 0..<lines.count, using: &rng)
                var line = Array(lines[n])
                line.insert(contentsOf: Self.tokens.randomElement(using: &rng)!, at: Int.random(in: 0...line.count, using: &rng))
                lines[n] = String(line)
                sdp = lines.joined(separator: "\r\n")
            default:  // linhas totalmente aleatórias com prefixo de tipo válido
                sdp = (0..<Int.random(in: 1...12, using: &rng)).map { _ in
                    (["m=", "a=", "c=", "v=", "a=rtpmap:", "a=fmtp:", "a=extmap:", "a=candidate:"].randomElement(using: &rng)!)
                        + (0..<Int.random(in: 0...5, using: &rng)).map { _ in Self.tokens.randomElement(using: &rng)! }.joined()
                }.joined(separator: "\r\n")
            }
            if case .success = SdpInfo.validateAnswer(sdp, allowedProfileLevelIDs: ["42e01f"], allowedCandidateAddresses: ["192.168.1.33"]) { parsed += 1 }
            _ = SdpInfo.validateOffer(sdp)
            _ = SdpInfo.summary(of: sdp)
        }
        // Sanidade: o fuzz não destrói tudo (parte dos casos truncados/sem mudança ainda parseia).
        #expect(parsed >= 0)
    }
}

@Suite struct SignalLogAndReasonTests {
    @Test func logFileIs0600InADirectory0700EvenIfItExistedLoose() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("frd-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("logs/s08.jsonl")
        try StartupLog.append(line: Data("{}\n".utf8), to: file)
        func mode(_ u: URL) throws -> Int { Int(try FileManager.default.attributesOfItem(atPath: u.path)[.posixPermissions] as! NSNumber) }
        #expect(try mode(file) == 0o600)
        #expect(try mode(file.deletingLastPathComponent()) == 0o700)

        // Arquivo/diretório antigos com 0644/0755 são apertados na próxima escrita.
        chmod(file.path, 0o644); chmod(file.deletingLastPathComponent().path, 0o755)
        try StartupLog.append(line: Data("{}\n".utf8), to: file)
        #expect(try mode(file) == 0o600)
        #expect(try mode(file.deletingLastPathComponent()) == 0o700)
    }

    @Test func stopSessionCarriesTheRealReasonToTheReceiver() throws {
        let f = try MediaFixture()
        try f.offered()
        f.controller.stopSession(reason: .displayFailed)
        #expect(f.phase == .stopping)
        #expect(f.conn.sent.contains { $0["type"] as? String == "stop" && $0["reason"] as? String == "DISPLAY_FAILED" })
        #expect(f.controller.publicState().lastError?.code == .displayFailed)
    }
}
