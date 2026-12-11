import Foundation
import Testing
@testable import MonitorCore

// S08b: lógica pura do envio de vídeo — taxa de stats, filtro de candidates e linha do menu.

@Suite struct SendStatsTests {
    @Test func firstSampleHasNoRate() {
        var calc = SendStatsCalculator()
        let r = calc.add(SendStatsSample(timeMs: 1_000, bytesSent: 0, framesSent: 0, qualityLimitationReason: "none"))
        #expect(r == nil)
    }

    @Test func computesFpsAndKbpsFromDeltas() throws {
        var calc = SendStatsCalculator()
        _ = calc.add(SendStatsSample(timeMs: 1_000, bytesSent: 1_000, framesSent: 10, qualityLimitationReason: "none"))
        let next = calc.add(SendStatsSample(
            timeMs: 2_000, bytesSent: 251_000, framesSent: 40, qualityLimitationReason: "bandwidth"))
        let r = try #require(next)
        #expect(r.fps == 30)
        #expect(r.kbps == 2_000)   // 250 000 B/s = 2 000 kbit/s
        #expect(r.qualityLimitationReason == "bandwidth")
    }

    @Test func nonAdvancingClockOrCounterResetYieldsNoRate() {
        var calc = SendStatsCalculator()
        _ = calc.add(SendStatsSample(timeMs: 1_000, bytesSent: 5_000, framesSent: 50, qualityLimitationReason: nil))
        let stalled = calc.add(SendStatsSample(timeMs: 1_000, bytesSent: 6_000, framesSent: 60, qualityLimitationReason: nil))
        let reset = calc.add(SendStatsSample(timeMs: 2_000, bytesSent: 10, framesSent: 1, qualityLimitationReason: nil))
        #expect(stalled == nil)
        #expect(reset == nil)
    }

    @Test func gateLogsEveryFiveSeconds() {
        var gate = MediaLogGate(intervalMs: 5_000)
        let a = gate.allow(nowMs: 0), b = gate.allow(nowMs: 4_999)
        let c = gate.allow(nowMs: 5_000), d = gate.allow(nowMs: 9_000)
        #expect([a, b, c, d] == [true, false, true, false])
    }
}

@Suite struct CandidateFilterTests {
    let sdp = [
        "v=0", "m=video 9 UDP/TLS/RTP/SAVPF 102", "c=IN IP4 0.0.0.0",
        "a=candidate:1 1 udp 2122260223 192.168.1.33 50000 typ host generation 0",
        "a=candidate:2 1 udp 2122194687 192.168.64.1 50001 typ host generation 0",
        "a=candidate:3 1 udp 2122129151 2001:db8::1 50002 typ host generation 0",
        "a=candidate:4 1 tcp 1518280447 192.168.1.33 9 typ host tcptype active generation 0",
        "a=candidate:5 1 udp 1 abcd-1234.local 50003 typ host generation 0",
        "a=end-of-candidates", "a=sendonly", "",
    ]

    @Test func keepsOnlyAllowedUdpIPv4() {
        let out = SdpCandidateFilter.keeping(sdp.joined(separator: "\r\n"), allowedAddresses: ["192.168.1.33"])
        #expect(out.contains("192.168.1.33 50000"))
        #expect(!out.contains("192.168.64.1"))
        #expect(!out.contains("2001:db8"))
        #expect(!out.contains(".local"))
        #expect(!out.contains("tcptype"))
        #expect(out.contains("a=end-of-candidates"))
        #expect(out.contains("a=sendonly"))
        #expect(out.hasSuffix("\r\n"))
    }

    @Test func preservesLFEndings() {
        let out = SdpCandidateFilter.keeping(sdp.joined(separator: "\n"), allowedAddresses: ["192.168.1.33"])
        #expect(!out.contains("\r"))
        #expect(out.contains("192.168.1.33 50000"))
    }

    @Test func emptyAllowListDropsAllCandidates() {
        let out = SdpCandidateFilter.keeping(sdp.joined(separator: "\r\n"), allowedAddresses: [])
        #expect(!out.contains("a=candidate"))
    }

    @Test func filteredOfferPassesValidation() {
        let offer = [
            "v=0", "o=- 1 2 IN IP4 127.0.0.1", "s=-", "t=0 0",
            "m=video 9 UDP/TLS/RTP/SAVPF 102", "c=IN IP4 0.0.0.0", "a=sendonly", "a=mid:0",
            "a=rtpmap:102 H264/90000",
            "a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f",
            "a=candidate:2 1 udp 2122194687 192.168.64.1 50001 typ host generation 0",
            "a=candidate:3 1 udp 2122129151 2001:db8::1 50002 typ host generation 0",
            "a=candidate:1 1 udp 2122260223 192.168.1.33 50000 typ host generation 0", "",
        ].joined(separator: "\r\n")
        let filtered = SdpCandidateFilter.keeping(offer, allowedAddresses: ["192.168.1.33"])
        if case .failure(let c) = SdpInfo.validateOffer(filtered) { Issue.record("recusou: \(c)") }
    }
}

@Suite struct StreamingMenuTests {
    @Test func streamingLineShowsFps() {
        let state = SessionPublicState(
            pin: nil, pending: nil, paired: true, phase: .streaming, source: nil, lastError: nil)
        let m = MenuPresentation.makePT(server: .running(host: "192.168.1.33", port: 8443), session: state, sendFps: 29)
        #expect(m.sessionLine == "Transmitindo, 29 fps")
        #expect(m.canStopSession)
    }

    @Test func streamingWithoutSampleYetShowsPlainText() {
        let state = SessionPublicState(
            pin: nil, pending: nil, paired: true, phase: .streaming, source: nil, lastError: nil)
        let m = MenuPresentation.makePT(server: .running(host: "h", port: 1), session: state)
        #expect(m.sessionLine == "Transmitindo")
    }
}
