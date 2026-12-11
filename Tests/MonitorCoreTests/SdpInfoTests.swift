import Foundation
import Testing
@testable import MonitorCore

// S08a: SdpInfo. Todos os SDPs são SINTÉTICOS (escritos à mão para o teste; endereços de documentação
// RFC 5737 / RFC 3849; fingerprint, ufrag e pwd falsos). Nada vem de sessão real.

enum SDPFixture {
    static let fakeSecrets = ["AA:BB:CC:DD:SYNTHETIC-FP", "ufragSYN1", "pwdSYNTHETIC0123456789ab"]

    /// Cabeçalho de sessão comum. `ip` aparece em `o=` (fora do resumo, de propósito).
    static func head(extra: [String] = []) -> [String] {
        [
            "v=0", "o=- 4611731400430051336 2 IN IP4 198.51.100.7", "s=-", "t=0 0",
            "a=group:BUNDLE 0", "a=ice-options:trickle",
        ] + extra
    }

    static func ice() -> [String] {
        ["a=ice-ufrag:ufragSYN1", "a=ice-pwd:pwdSYNTHETIC0123456789ab", "a=fingerprint:sha-256 AA:BB:CC:DD:SYNTHETIC-FP"]
    }

    /// m=video com H.264 (e rtx opcional) e a direção pedida.
    static func video(
        mid: String = "0", port: Int = 9, pts: [(Int, String, String?)], direction: String? = "sendonly",
        candidates: [String] = [], extmaps: [String] = ["a=extmap:3 urn:ietf:params:rtp-hdrext:sdes:mid"]
    ) -> [String] {
        var l = ["m=video \(port) UDP/TLS/RTP/SAVPF " + pts.map { String($0.0) }.joined(separator: " "), "c=IN IP4 0.0.0.0"]
        l += ice()
        l += ["a=mid:\(mid)"] + extmaps
        if let direction { l.append("a=\(direction)") }
        l.append("a=rtcp-mux")
        for (pt, name, fmtp) in pts {
            l.append("a=rtpmap:\(pt) \(name)")
            if let fmtp { l.append("a=fmtp:\(pt) \(fmtp)") }
        }
        return l + candidates
    }

    static let cb = (102, "H264/90000", Optional("level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f"))
    static let cand = "a=candidate:1 1 udp 2122260223 192.0.2.10 54321 typ host generation 0"

    static func join(_ lines: [String], crlf: Bool = true) -> String {
        lines.joined(separator: crlf ? "\r\n" : "\n") + (crlf ? "\r\n" : "\n")
    }

    static func answer(_ pts: [(Int, String, String?)], direction: String? = "recvonly", extra: [String] = []) -> String {
        join(head() + video(pts: pts, direction: direction) + extra)
    }

    static func offer(
        _ pts: [(Int, String, String?)] = [cb], direction: String? = "sendonly", candidates: [String] = [cand]
    ) -> String {
        join(head() + video(pts: pts, direction: direction, candidates: candidates))
    }
}

@Suite struct SdpAnswerTests {
    @Test func safari12AnswerWithConstrainedBaselineYieldsFmtp() throws {
        let sdp = SDPFixture.answer([SDPFixture.cb])
        let h = try SdpInfo.validateAnswer(sdp).get()
        #expect(h.payloadType == 102)
        #expect(h.profileLevelID == "42e01f")
        #expect(h.packetizationMode == 1)
        #expect(h.parameters["level-asymmetry-allowed"] == "1")
    }

    @Test func highProfileAnswerIsReportedAndCanBeRefusedAgainstTheOffer() throws {
        let high = (104, "H264/90000", Optional("packetization-mode=1;profile-level-id=640c1f"))
        let sdp = SDPFixture.answer([high])
        let h = try SdpInfo.validateAnswer(sdp).get()
        #expect(h.profileLevelID == "640c1f" && h.packetizationMode == 1)
        #expect(failure(SdpInfo.validateAnswer(sdp, allowedProfileLevelIDs: ["42e01f"])) == .codecUnavailable)
        #expect((try? SdpInfo.validateAnswer(sdp, allowedProfileLevelIDs: ["42e01f", "640c1f"]).get()) != nil)
    }

    @Test func answerWithoutVideoIsSdpFailed() {
        let sdp = SDPFixture.join(SDPFixture.head())
        #expect(failure(SdpInfo.validateAnswer(sdp)) == .sdpFailed)
    }

    @Test func answerWithVideoButNoH264IsCodecUnavailable() {
        let vp8 = SDPFixture.answer([(96, "VP8/90000", nil)])
        #expect(failure(SdpInfo.validateAnswer(vp8)) == .codecUnavailable)
        // m=video com porta 0: mídia recusada pelo receptor.
        let rejected = SDPFixture.join(SDPFixture.head() + SDPFixture.video(port: 0, pts: [SDPFixture.cb]))
        #expect(failure(SdpInfo.validateAnswer(rejected)) == .codecUnavailable)
    }

    @Test func answerWithH264WithoutProfileOrWithGarbageProfileIsCodecUnavailable() {
        let noFmtp = SDPFixture.answer([(102, "H264/90000", nil)])
        #expect(failure(SdpInfo.validateAnswer(noFmtp)) == .codecUnavailable)
        let bad = SDPFixture.answer([(102, "H264/90000", "packetization-mode=1;profile-level-id=zzzzzz")])
        #expect(failure(SdpInfo.validateAnswer(bad)) == .codecUnavailable)
        let badMode = SDPFixture.answer([(102, "H264/90000", "packetization-mode=x;profile-level-id=42e01f")])
        #expect(failure(SdpInfo.validateAnswer(badMode)) == .codecUnavailable)
    }

    @Test func packetizationModeDefaultsToZeroWhenAbsent() throws {
        let sdp = SDPFixture.answer([(102, "H264/90000", "profile-level-id=42e01f")])
        #expect(try SdpInfo.validateAnswer(sdp).get().packetizationMode == 0)
    }

    @Test func answerWithAudioOrDataChannelIsSdpFailed() {
        let audio = ["m=audio 9 UDP/TLS/RTP/SAVPF 111", "c=IN IP4 0.0.0.0", "a=mid:1", "a=recvonly", "a=rtpmap:111 opus/48000/2"]
        #expect(failure(SdpInfo.validateAnswer(SDPFixture.answer([SDPFixture.cb], extra: audio))) == .sdpFailed)
        let app = ["m=application 9 UDP/DTLS/SCTP webrtc-datachannel", "c=IN IP4 0.0.0.0", "a=mid:2", "a=sctp-port:5000"]
        #expect(failure(SdpInfo.validateAnswer(SDPFixture.answer([SDPFixture.cb], extra: app))) == .sdpFailed)
    }

    @Test func answerWithTwoVideoMLinesIsSdpFailed() {
        let second = SDPFixture.video(mid: "1", pts: [SDPFixture.cb], direction: "recvonly")
        #expect(failure(SdpInfo.validateAnswer(SDPFixture.answer([SDPFixture.cb], extra: second))) == .sdpFailed)
    }

    @Test func crlfAndLfAreEquivalent() throws {
        let lines = SDPFixture.head() + SDPFixture.video(pts: [SDPFixture.cb], direction: "recvonly")
        let a = try SdpInfo.validateAnswer(SDPFixture.join(lines, crlf: true)).get()
        let b = try SdpInfo.validateAnswer(SDPFixture.join(lines, crlf: false)).get()
        #expect(a == b)
        // sem quebra final
        #expect((try? SdpInfo.validateAnswer(lines.joined(separator: "\n")).get()) == a)
    }

    @Test func fmtpWithSpacesAndUppercaseIsNormalized() throws {
        let fmtp = "level-asymmetry-allowed=1; Packetization-Mode=1 ;  PROFILE-LEVEL-ID=42E01F"
        let sdp = SDPFixture.answer([(102, "h264/90000", fmtp)])
        let h = try SdpInfo.validateAnswer(sdp).get()
        #expect(h.profileLevelID == "42e01f" && h.packetizationMode == 1)
    }

    @Test func firstH264InTheAnswerPayloadListWins() throws {
        let pts: [(Int, String, String?)] = [
            (97, "rtx/90000", "apt=102"), SDPFixture.cb, (104, "H264/90000", "packetization-mode=1;profile-level-id=640c1f"),
        ]
        #expect(try SdpInfo.validateAnswer(SDPFixture.answer(pts)).get().payloadType == 102)
    }
}

@Suite struct SdpOfferTests {
    @Test func validOfferWithCbAndIPv4CandidatesPasses() throws {
        let s = try SdpInfo.validateOffer(SDPFixture.offer()).get()
        #expect(s.video == 1 && s.audio == 0 && s.application == 0)
        #expect(s.candidates.total == 1 && s.candidates.ipv4 == 1 && s.candidates.host == 1)
        #expect(s.codecs == ["H264"])
    }

    @Test func rtxAndFecAuxiliariesAreTolerated() throws {
        let pts: [(Int, String, String?)] = [SDPFixture.cb, (103, "rtx/90000", "apt=102"), (116, "ulpfec/90000", nil)]
        #expect((try? SdpInfo.validateOffer(SDPFixture.offer(pts)).get()) != nil)
    }

    @Test func offerWithOtherCodecsOrOtherH264ProfilesIsCodecUnavailable() {
        #expect(failure(SdpInfo.validateOffer(SDPFixture.offer([SDPFixture.cb, (96, "VP8/90000", nil)]))) == .codecUnavailable)
        let high = (104, "H264/90000", Optional("packetization-mode=1;profile-level-id=640c1f"))
        #expect(failure(SdpInfo.validateOffer(SDPFixture.offer([high]))) == .codecUnavailable)
        let pm0 = (105, "H264/90000", Optional("packetization-mode=0;profile-level-id=42e01f"))
        #expect(failure(SdpInfo.validateOffer(SDPFixture.offer([pm0]))) == .codecUnavailable)
        #expect(failure(SdpInfo.validateOffer(SDPFixture.offer([SDPFixture.cb, high]))) == .codecUnavailable)
    }

    @Test func configuredFallbackProfileIsAccepted() throws {
        let high = (104, "H264/90000", Optional("packetization-mode=1;profile-level-id=640C1F"))
        #expect((try? SdpInfo.validateOffer(SDPFixture.offer([high]), fallbackProfileLevelID: "640c1f").get()) != nil)
    }

    @Test func offerMustBeSendonly() {
        for dir in ["recvonly", "sendrecv", "inactive"] {
            #expect(failure(SdpInfo.validateOffer(SDPFixture.offer(direction: dir))) == .sdpFailed, "\(dir)")
        }
        #expect(failure(SdpInfo.validateOffer(SDPFixture.offer(direction: nil))) == .sdpFailed)
    }

    @Test func sessionLevelSendonlyIsInheritedByTheVideoSection() throws {
        let lines = SDPFixture.head(extra: ["a=sendonly"]) + SDPFixture.video(pts: [SDPFixture.cb], direction: nil, candidates: [SDPFixture.cand])
        #expect((try? SdpInfo.validateOffer(SDPFixture.join(lines)).get()) != nil)
    }

    @Test func mdnsIPv6TcpHostnameAndMissingCandidatesAreRefused() {
        let mdns = "a=candidate:1 1 udp 2122260223 3f2b9c1e-0000-4000-8000-000000000000.local 54321 typ host"
        let v6 = "a=candidate:1 1 udp 2122260223 2001:db8::1 54321 typ host"
        let tcp = "a=candidate:2 1 tcp 1518280447 192.0.2.10 9 typ host tcptype active"
        let name = "a=candidate:1 1 udp 2122260223 mac.example.test 54321 typ host"
        let badIP = "a=candidate:1 1 udp 2122260223 192.0.2.999 54321 typ host"
        let short = "a=candidate:1 1 udp 2122260223"
        for bad in [mdns, v6, tcp, name, badIP, short] {
            #expect(failure(SdpInfo.validateOffer(SDPFixture.offer(candidates: [SDPFixture.cand, bad]))) == .sdpFailed, "\(bad)")
        }
        #expect(failure(SdpInfo.validateOffer(SDPFixture.offer(candidates: []))) == .sdpFailed)
    }

    @Test func uppercaseMdnsSuffixAndIPv6ConnectionLineAreRefused() {
        let mdns = "a=candidate:1 1 UDP 2122260223 ABC.LOCAL 54321 typ host"
        #expect(failure(SdpInfo.validateOffer(SDPFixture.offer(candidates: [mdns]))) == .sdpFailed)
        let lines = SDPFixture.head() + SDPFixture.video(pts: [SDPFixture.cb], candidates: [SDPFixture.cand]).map {
            $0 == "c=IN IP4 0.0.0.0" ? "c=IN IP6 ::" : $0
        }
        #expect(failure(SdpInfo.validateOffer(SDPFixture.join(lines))) == .sdpFailed)
    }

    @Test func offerWithAudioApplicationOrTwoVideosIsRefused() {
        let audio = ["m=audio 9 UDP/TLS/RTP/SAVPF 111", "a=rtpmap:111 opus/48000/2", "a=sendonly"]
        let two = SDPFixture.video(mid: "1", pts: [SDPFixture.cb], candidates: [SDPFixture.cand])
        let base = SDPFixture.head() + SDPFixture.video(pts: [SDPFixture.cb], candidates: [SDPFixture.cand])
        #expect(failure(SdpInfo.validateOffer(SDPFixture.join(base + audio))) == .sdpFailed)
        #expect(failure(SdpInfo.validateOffer(SDPFixture.join(base + two))) == .sdpFailed)
        #expect(failure(SdpInfo.validateOffer(SDPFixture.join(SDPFixture.head()))) == .sdpFailed)
    }
}

@Suite struct SdpLimitsAndSummaryTests {
    @Test func oversizedSdpIsRefusedByCharsAndEmptyToo() {
        let atLimit = String(repeating: "a", count: SdpLimits.maxChars)
        #expect(failure(SdpInfo.validateAnswer(atLimit + "x")) == .sdpFailed)
        #expect(failure(SdpInfo.validateAnswer("")) == .sdpFailed)
        #expect(failure(SdpInfo.summary(of: atLimit + "x")) == .sdpFailed)
    }

    @Test func tooManyLinesOrTooLongLineIsRefused() {
        let many = (SDPFixture.head() + SDPFixture.video(pts: [SDPFixture.cb], direction: "recvonly"))
            + Array(repeating: "a=x-filler:1", count: SdpLimits.maxLines)
        #expect(failure(SdpInfo.validateAnswer(SDPFixture.join(many))) == .sdpFailed)
        let long = SDPFixture.head() + ["a=x-long:" + String(repeating: "z", count: SdpLimits.maxLineChars)]
        #expect(failure(SdpInfo.summary(of: SDPFixture.join(long))) == .sdpFailed)
    }

    @Test func malformedLinesAreRefused() {
        for junk in ["not an sdp line", "x", "=novalue", "1=digit", "a", "m=video"] {
            let lines = SDPFixture.head() + [junk] + SDPFixture.video(pts: [SDPFixture.cb], direction: "recvonly")
            #expect(failure(SdpInfo.validateAnswer(SDPFixture.join(lines))) == .sdpFailed, "\(junk)")
        }
    }

    @Test func binaryGarbageNeverThrows() {
        #expect(failure(SdpInfo.validateAnswer("\u{0}\u{1}\u{2}\r\n\r\n\u{FFFD}")) == .sdpFailed)
        #expect(failure(SdpInfo.validateOffer("v=0\r\n")) != nil)
    }

    @Test func logSummaryHasFmtpExtmapAndCountsButNoSecrets() throws {
        let extmaps = ["a=extmap:3 urn:ietf:params:rtp-hdrext:sdes:mid", "a=extmap:4/sendonly http://www.webrtc.org/experiments/rtp-hdrext/abs-send-time"]
        let sdp = SDPFixture.join(SDPFixture.head() + SDPFixture.video(
            pts: [SDPFixture.cb], candidates: [SDPFixture.cand, "a=candidate:2 1 udp 1 203.0.113.9 5000 typ srflx raddr 192.0.2.10 rport 54321"],
            extmaps: extmaps))
        let s = try SdpInfo.summary(of: sdp).get()
        #expect(s.video == 1 && s.codecs == ["H264"])
        #expect(s.fmtp == ["102 level-asymmetry-allowed=1 packetization-mode=1 profile-level-id=42e01f"])
        #expect(s.extmap == ["3 urn:ietf:params:rtp-hdrext:sdes:mid", "4 http://www.webrtc.org/experiments/rtp-hdrext/abs-send-time"])
        #expect(s.candidates.total == 2 && s.candidates.host == 1 && s.candidates.srflx == 1)

        let rendered = String(describing: s) + s.logDetails.values.joined(separator: "|") + s.logDetails.keys.joined(separator: "|")
        for secret in SDPFixture.fakeSecrets + ["192.0.2.10", "203.0.113.9", "198.51.100.7", "fingerprint", "ice-ufrag", "ice-pwd"] {
            #expect(!rendered.contains(secret), "vazou \(secret)")
        }
        #expect(s.logDetails["video"] == "1" && s.logDetails["candidates"] == "2")
    }

    @Test func hostileFmtpAndExtmapAreFilteredOutOfTheSummary() throws {
        let fmtp = "packetization-mode=1;profile-level-id=42e01f;x-evil=198.51.100.99;y=<script>;z=" + String(repeating: "a", count: 200)
        let sdp = SDPFixture.join(SDPFixture.head() + SDPFixture.video(
            pts: [(102, "H264/90000", fmtp)], extmaps: ["a=extmap:5 urn:x 198.51.100.77:99 secret", "a=extmap:abc nonsense", "a=extmap:6 uri with\u{1}ctl"]))
        let s = try SdpInfo.summary(of: sdp).get()
        let rendered = String(describing: s)
        #expect(!rendered.contains("198.51.100") && !rendered.contains("<script>") && !rendered.contains("secret"))
        #expect(s.fmtp.joined().contains("profile-level-id=42e01f"))
    }

    @Test func summaryCountsMediaAndCandidateKinds() throws {
        let sdp = SDPFixture.join(SDPFixture.head() + SDPFixture.video(pts: [SDPFixture.cb], candidates: [
            SDPFixture.cand, "a=candidate:2 1 udp 1 2001:db8::2 5000 typ host", "a=candidate:3 1 tcp 1 192.0.2.10 9 typ host",
            "a=candidate:4 1 udp 1 xyz.local 5000 typ host", "a=candidate:5 1 udp 1 192.0.2.4 5000 typ relay",
        ]) + ["m=audio 9 UDP/TLS/RTP/SAVPF 111", "a=rtpmap:111 opus/48000/2"])
        let s = try SdpInfo.summary(of: sdp).get()
        #expect(s.audio == 1 && s.video == 1)
        let c = s.candidates
        #expect(c.total == 5 && c.ipv4 == 3 && c.ipv6 == 1 && c.mdns == 1 && c.tcp == 1 && c.relay == 1 && c.host == 4)
    }
}

@Suite struct OfferBoundHostTests {
    private func offer(c: String) -> String {
        SDPFixture.offer().replacingOccurrences(of: "c=IN IP4 0.0.0.0", with: "c=IN IP4 \(c)")
    }

    @Test func wildcardAndBoundAddressPass() {
        #expect((try? SdpInfo.validateOffer(offer(c: "0.0.0.0"), boundHost: "192.0.2.10").get()) != nil)
        #expect((try? SdpInfo.validateOffer(offer(c: "192.0.2.10"), boundHost: "192.0.2.10").get()) != nil)
    }

    @Test func otherAddressIsRefusedOnlyWhenABindIsGiven() {
        if case .failure(let r) = SdpInfo.validateOffer(offer(c: "192.0.2.77"), boundHost: "192.0.2.10") { #expect(r == .sdpFailed) }
        else { Issue.record("expected sdpFailed") }
        #expect((try? SdpInfo.validateOffer(offer(c: "192.0.2.77")).get()) != nil)
    }
}
