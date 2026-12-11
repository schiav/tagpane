import Foundation
import Testing
@testable import MonitorCore

// R-D (Bug Hunter): SdpInfo hostil. Os "crash" usam exit tests (processo filho).
@Suite struct HostileSdpTests {
    static let base = SDPFixture.answer([SDPFixture.cb])

    /// RD-I2: `m=video / UDP/TLS/RTP/SAVPF 102` → `"/".split("/")` é vazio → `[0]` trapa.
    @Test func slashAsPortInMLineDoesNotCrash() async {
        await #expect(processExitsWith: .success) {
            let sdp = HostileSdpTests.base.replacingOccurrences(of: "m=video 9 ", with: "m=video / ")
            _ = SdpInfo.validateAnswer(sdp)
        }
    }
    /// RD-I2b: `a=rtpmap:102 /` (nome vazio) → mesmo `[0]`.
    @Test func slashAsRtpmapDoesNotCrash() async {
        await #expect(processExitsWith: .success) {
            let sdp = HostileSdpTests.base.replacingOccurrences(of: "a=rtpmap:102 H264/90000", with: "a=rtpmap:102 /")
            _ = SdpInfo.validateAnswer(sdp)
        }
    }
    /// RD-I2c: `a=extmap:/ urn:x` → `f[0]="/"`.
    @Test func slashAsExtmapIdDoesNotCrash() async {
        await #expect(processExitsWith: .success) {
            let sdp = HostileSdpTests.base.replacingOccurrences(of: "a=rtcp-mux", with: "a=rtcp-mux\r\na=extmap:/ urn:x")
            _ = SdpInfo.validateAnswer(sdp)
        }
    }

    /// RD-M1: fmtp duplicado para o mesmo payload (ruim primeiro, bom por último): "o último vence" aceita.
    @Test func duplicateFmtpLinesAreAmbiguousAndShouldBeRefused() {
        let sdp = HostileSdpTests.base.replacingOccurrences(
            of: "a=rtpmap:102 H264/90000",
            with: "a=rtpmap:102 H264/90000\r\na=fmtp:102 packetization-mode=1;profile-level-id=640032")
        if case .success = SdpInfo.validateAnswer(sdp, allowedProfileLevelIDs: ["42e01f"]) {
            Issue.record("answer com dois fmtp conflitantes para o pt 102 foi aceita (o último vence)")
        }
    }

    /// RD-M2: candidate com transporte que não é udp nem tcp (ssltcp/tls) passa pela validação da offer.
    @Test func offerWithSslTcpCandidateIsRefused() {
        let c = "a=candidate:1 1 ssltcp 2122260223 192.0.2.10 443 typ host generation 0"
        if case .success = SdpInfo.validateOffer(SDPFixture.offer(candidates: [c])) {
            Issue.record("offer com candidate ssltcp foi aceita")
        }
    }

    /// Contra-prova (o que está bom): hostis simples são recusados.
    @Test func plainHostileShapesAreRefused() {
        let two = SDPFixture.join(SDPFixture.head() + SDPFixture.video(pts: [SDPFixture.cb]) + SDPFixture.video(mid: "1", pts: [SDPFixture.cb]))
        #expect((try? SdpInfo.validateAnswer(two).get()) == nil)
        #expect((try? SdpInfo.validateOffer(SDPFixture.offer(candidates: ["a=candidate:1 1 udp 1 foo.local 1 typ host"])).get()) == nil)
        #expect((try? SdpInfo.validateOffer(SDPFixture.offer(candidates: ["a=candidate:1 1 tcp 1 192.0.2.10 9 typ host tcptype active"])).get()) == nil)
        #expect((try? SdpInfo.validateAnswer(Self.base + "garbage-without-equals\r\n").get()) == nil)
        #expect((try? SdpInfo.validateAnswer(String(repeating: "a=x:y\r\n", count: 2000)).get()) == nil)
        #expect((try? SdpInfo.validateAnswer(Self.base.replacingOccurrences(of: "m=video 9", with: "m=video 0")).get()) == nil)
    }
}

@Suite struct HostileAnswerSignalTests {
    /// RD-I2 ponta a ponta: um receptor pareado/aprovado derruba o PROCESSO enviando `answer` com `m=video /`.
    @Test func hostileAnswerOverTheSignalChannelDoesNotCrashTheHost() async throws {
        await #expect(processExitsWith: .success) {
            let f = try MediaFixture()
            try f.offered()
            let sdp = SDPFixture.answer([SDPFixture.cb]).replacingOccurrences(of: "m=video 9 ", with: "m=video / ")
            f.answer(sdp)
        }
    }
}
