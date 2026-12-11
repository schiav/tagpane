import Foundation
import Testing
@testable import MonitorCore

// R-D2 (Bug Hunter): a validação nova da answer não pode recusar uma answer VÁLIDA do Safari 12.
// SDPs sintéticos (RFC 1918 / documentação). Estrutura típica de uma answer libwebrtc/WebKit recvonly.
@Suite struct AnswerCandidateFilteringTests {
    static let bind = "192.168.1.34"

    static func answer(candidates: [String], extra: [String] = []) -> String {
        ([
            "v=0", "o=- 4611731400430051337 2 IN IP4 127.0.0.1", "s=-", "t=0 0",
            "a=group:BUNDLE 0", "a=msid-semantic: WMS",
            "m=video 9 UDP/TLS/RTP/SAVPF 98 99",
            "c=IN IP4 0.0.0.0", "a=rtcp:9 IN IP4 0.0.0.0",
            "a=ice-ufrag:abcd", "a=ice-pwd:0123456789abcdef01234567",
            "a=ice-options:trickle",
            "a=fingerprint:sha-256 AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99",
            "a=setup:active", "a=mid:0",
            "a=extmap:3 urn:ietf:params:rtp-hdrext:sdes:mid",
            "a=recvonly", "a=rtcp-mux", "a=rtcp-rsize",
            "a=rtpmap:98 H264/90000",
            "a=rtcp-fb:98 goog-remb", "a=rtcp-fb:98 transport-cc", "a=rtcp-fb:98 ccm fir",
            "a=rtcp-fb:98 nack", "a=rtcp-fb:98 nack pli",
            "a=fmtp:98 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f",
            "a=rtpmap:99 rtx/90000", "a=fmtp:99 apt=98",
        ] + candidates + extra + [""]).joined(separator: "\r\n")
    }

    static let v4 = "a=candidate:1 1 udp 2122260223 192.168.1.50 54321 typ host generation 0 network-id 1 network-cost 10"

    func validate(_ sdp: String) -> Result<NegotiatedH264, SignalReason> {
        SdpInfo.validateAnswer(sdp, allowedProfileLevelIDs: ["42e01f"], allowedCandidateAddresses: [Self.bind])
    }

    /// Baseline: o caso do roteiro (host IPv4 do mesmo /24, recvonly, sha-256, 42e01f).
    @Test func realisticSafariAnswerPasses() {
        let sdp = Self.answer(candidates: [Self.v4, "a=end-of-candidates"])
        guard case .success(let n) = validate(sdp) else { Issue.record("answer válida recusada"); return }
        #expect(n.profileLevelID == "42e01f")
    }

    /// Dois candidates IPv4 do mesmo /24 (componentes RTP e RTCP, ou duas interfaces no mesmo /24).
    @Test func twoCandidatesSameSubnetPass() {
        let c2 = "a=candidate:2 1 udp 2122194687 192.168.1.77 54322 typ host generation 0"
        if case .failure(let r) = validate(Self.answer(candidates: [Self.v4, c2])) { Issue.record("recusada: \(r)") }
    }

    /// FALSO NEGATIVO provável: o iPad na Wi-Fi com IPv6 ((o provedor entrega IPv6)) coleta um host IPv6 além do IPv4.
    /// A validação nova recusa a answer inteira em vez de ignorar o candidate que o host nunca vai usar.
    @Test func answerWithAdditionalIPv6HostCandidateIsNotRefusedWholesale() {
        let v6 = "a=candidate:3 1 udp 2122129151 2804:14d:1234:5678:aaaa:bbbb:cccc:dddd 54323 typ host generation 0"
        if case .failure(let r) = validate(Self.answer(candidates: [Self.v4, v6])) {
            Issue.record("answer válida com IPv4 do /24 + um host IPv6 foi recusada (\(r)): falso negativo no G-S2")
        }
    }

    /// Idem: ULA/global IPv6 sem nenhum IPv4 não conta (não testado aqui); o caso é interface extra
    /// (celular pdp_ip0 / VPN) com IPv4 de outra sub-rede.
    @Test func answerWithAdditionalOtherSubnetHostCandidateIsNotRefusedWholesale() {
        let other = "a=candidate:4 1 udp 1686052607 100.64.12.9 54324 typ host generation 0"
        if case .failure(let r) = validate(Self.answer(candidates: [Self.v4, other])) {
            Issue.record("answer válida com IPv4 do /24 + um host de outra sub-rede (CGNAT/celular) foi recusada (\(r))")
        }
    }

    /// Safari 13+ usa mDNS (.local). O iOS 12 não, mas se o receptor mudar de navegador, a answer inteira cai.
    @Test func answerWithMdnsCandidateReportedOnlyInfo() {
        let m = "a=candidate:5 1 udp 2122260223 3f1c2d4e-0000-4000-8000-0123456789ab.local 54325 typ host generation 0"
        if case .failure(let r) = validate(Self.answer(candidates: [Self.v4, m])) {
            Issue.record("answer com IPv4 válido + mDNS recusada (\(r))")
        }
    }

    /// Answer sem nenhum candidate no SDP (ICE trickle/gathering vazio): hoje é aceita pela validação (a libwebrtc falha depois).
    @Test func answerWithoutCandidatesDocumented() {
        if case .failure(let r) = validate(Self.answer(candidates: [])) { Issue.record("sem candidates recusada: \(r)") }
    }

    /// Caso de segurança que deve continuar recusado.
    /// Regra (decisão do Hermes, 2026-12-08): candidate hostil não recusa a answer; ele é REMOVIDO
    /// antes de chegar à libwebrtc (o host não sonda IPs arbitrários). A segurança testada aqui é a remoção.
    @Test func hostileCandidateStillRefused() {
        let evil = "a=candidate:9 1 udp 2122260223 10.99.99.1 54326 typ host generation 0"
        let pub = "a=candidate:9 1 udp 2122260223 8.8.8.8 54326 typ host generation 0"
        for cands in [[evil], [Self.v4, pub]] {
            let sdp = Self.answer(candidates: cands)
            guard case .success = validate(sdp) else { Issue.record("answer recusada inteira: \(cands)"); continue }
            let f = SdpInfo.filterAnswerCandidates(sdp, allowedAddresses: [Self.bind])
            #expect(!f.sdp.contains("10.99.99.1") && !f.sdp.contains("8.8.8.8"), "candidate hostil passou ao SDP filtrado")
            #expect(f.stats.outOfSubnet == 1)
        }
    }

    /// Variantes de formato que o Safari pode emitir.
    @Test func formatVariantsPass() {
        let upper = Self.answer(candidates: [Self.v4]).replacingOccurrences(of: "sha-256", with: "sha-256")
        if case .failure(let r) = validate(upper) { Issue.record("\(r)") }
        // fingerprint no nível da sessão
        let fp = "a=fingerprint:sha-256 AA:BB"
        let sessionLevel = Self.answer(candidates: [Self.v4]).components(separatedBy: "\r\n")
            .filter { !$0.hasPrefix("a=fingerprint") }.joined(separator: "\r\n")
            .replacingOccurrences(of: "t=0 0\r\n", with: "t=0 0\r\n\(fp)\r\n")
        if case .failure(let r) = validate(sessionLevel) { Issue.record("fingerprint de sessão: \(r)") }
        // sem a=rtcp, sem rtx
        let lean = Self.answer(candidates: [Self.v4]).components(separatedBy: "\r\n")
            .filter { !$0.hasPrefix("a=rtcp:") && !$0.contains("rtx") && !$0.hasPrefix("a=fmtp:99") }
            .joined(separator: "\r\n").replacingOccurrences(of: "98 99", with: "98")
        if case .failure(let r) = validate(lean) { Issue.record("lean: \(r)") }
        // LF puro
        if case .failure(let r) = validate(Self.answer(candidates: [Self.v4]).replacingOccurrences(of: "\r\n", with: "\n")) {
            Issue.record("LF puro: \(r)")
        }
        // candidate com raddr/rport (srflx não deve existir, mas host com "tcptype" não)
        let withExt = "a=candidate:1 1 udp 2122260223 192.168.1.50 54321 typ host generation 0 ufrag abcd network-id 1"
        if case .failure(let r) = validate(Self.answer(candidates: [withExt])) { Issue.record("candidate com ufrag: \(r)") }
    }

    /// `a=extmap` com direção, `a=ssrc`, `a=msid` (Safari manda quando há track; recvonly não), `a=sctp` nunca.
    @Test func extraAttributesPass() {
        let extra = ["a=extmap:4/recvonly http://www.ietf.org/id/draft-holmer-rmcat-transport-wide-cc-extensions-01",
                     "a=extmap-allow-mixed", "a=ssrc-group:FID 1 2"]
        if case .failure(let r) = validate(Self.answer(candidates: [Self.v4], extra: extra)) { Issue.record("\(r)") }
    }
}
