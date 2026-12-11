import Foundation

// SDP puro (S08a): extrai o fmtp H.264 negociado da answer, valida a offer do host e produz o resumo
// seguro para log. Sem rede, sem libwebrtc, sem estado. Porta ampliada de `src/sdp-info.cjs` (POC c57e71d).
//
// O resumo NUNCA devolve endereço, porta, fingerprint, ice-ufrag/pwd, mid, ssrc nem o SDP: só contagens,
// nomes de codec, fmtp filtrado (chaves/valores curtos e alfanuméricos) e id + URI dos `a=extmap`.

public enum SdpLimits {
    /// Mesmo limite da POC (`maxSdpChars`), em caracteres (UTF-16, como `String.length` do JS).
    public static let maxChars = ProtocolLimits.maxSdpChars
    public static let maxLines = 1_000
    public static let maxLineChars = 1_024
    static let maxSummaryItems = 32
}

/// H.264 negociado na answer (a linha `a=fmtp` do payload escolhido).
public struct NegotiatedH264: Equatable, Sendable {
    public let payloadType: Int
    /// 6 hexadecimais minúsculos.
    public let profileLevelID: String
    /// Ausente na answer = 0 (RFC 6184).
    public let packetizationMode: Int
    /// Parâmetros do fmtp, chaves e valores em minúsculas, sem espaços nas pontas.
    public let parameters: [String: String]
}

public struct SdpCandidateCounts: Equatable, Sendable {
    public var total = 0
    public var ipv4 = 0
    public var ipv6 = 0
    public var mdns = 0
    public var tcp = 0
    /// Transporte que não é `udp` (tcp, ssltcp, tls…); inclui os `tcp`.
    public var nonUDP = 0
    /// Endereço que não é IP literal nem `.local` (nome de host).
    public var hostname = 0
    public var host = 0
    public var srflx = 0
    public var relay = 0
}

/// Resumo seguro para log: só o que o §9 do plano autoriza.
public struct SdpSummary: Equatable, Sendable {
    public var lines = 0
    public var video = 0
    public var audio = 0
    public var application = 0
    /// Nomes de codec do(s) m=video, em maiúsculas, sem repetição.
    public var codecs: [String] = []
    /// "pt k=v k=v" por payload do m=video (chaves ordenadas, só valores curtos alfanuméricos).
    public var fmtp: [String] = []
    /// "id uri" por `a=extmap` válido.
    public var extmap: [String] = []
    public var candidates = SdpCandidateCounts()

    /// Campos planos para `SessionLogEvent.details`.
    public var logDetails: [String: String] {
        var d: [String: String] = [
            "lines": "\(lines)", "video": "\(video)", "audio": "\(audio)", "application": "\(application)",
            "codecs": codecs.joined(separator: ","), "candidates": "\(candidates.total)",
            "ipv4": "\(candidates.ipv4)", "ipv6": "\(candidates.ipv6)", "mdns": "\(candidates.mdns)",
            "tcp": "\(candidates.tcp)",
        ]
        if !fmtp.isEmpty { d["fmtp"] = fmtp.joined(separator: " | ") }
        if !extmap.isEmpty { d["extmap"] = extmap.joined(separator: " | ") }
        return d
    }
}

public enum SdpInfo {
    // MARK: API

    /// Resumo seguro de um SDP. Falha (`SDP_FAILED`) acima dos limites ou com linha malformada.
    public static func summary(of sdp: String) -> Result<SdpSummary, SignalReason> {
        parse(sdp).map { $0.summary }
    }

    /// Answer do receptor: exatamente um m=video, nada de áudio/application, com H.264.
    /// `allowedProfileLevelIDs`: se informado, o perfil negociado precisa estar na lista (a offer só tinha esses).
    ///
    /// `allowedCandidateAddresses` (IPv4 do bind): se informado, a answer só pode trazer candidates UDP IPv4
    /// RFC 1918 do mesmo /24 de algum desses endereços, e `c=` só `0.0.0.0` ou desse mesmo /24 (F-RD: a answer
    /// nunca pode fazer o host sondar IPs arbitrários). A answer precisa ser `recvonly` e ter fingerprint.
    public static func validateAnswer(
        _ sdp: String, allowedProfileLevelIDs: [String]? = nil, allowedCandidateAddresses: [String]? = nil
    ) -> Result<NegotiatedH264, SignalReason> {
        let parsed: Parsed
        switch parse(sdp) {
        case .failure(let c): return .failure(c)
        case .success(let p): parsed = p
        }
        guard parsed.sections.count == 1, parsed.sections[0].kind == "video" else { return .failure(.sdpFailed) }
        let video = parsed.sections[0]
        guard video.port != 0 else { return .failure(.codecUnavailable) }

        // Estrutura (SDP_FAILED): direção, fingerprint, c= e candidates.
        // Candidates NÃO recusam a answer (F-RD2): `filterAnswerCandidates` remove os não permitidos, e zero
        // candidates é válido (a conectividade vem dos candidates da offer, peer-reflexive).
        guard (video.direction ?? parsed.sessionDirection) == "recvonly", parsed.hasFingerprint || video.hasFingerprint
        else { return .failure(.sdpFailed) }
        if let allowed = allowedCandidateAddresses {
            guard parsed.connectionLines.allSatisfy({ isAllowedConnection($0, allowed: allowed) })
            else { return .failure(.sdpFailed) }
        } else {
            guard parsed.connectionLines.allSatisfy({ isAllowedConnection($0, allowed: nil) }) else {
                return .failure(.sdpFailed)
            }
        }

        // Codecs: TODOS os payloads do m=video são validados (H.264 ou auxiliares), não só o primeiro.
        var negotiated: NegotiatedH264?
        for pt in video.formats {
            switch video.rtpmap[pt]?.name {
            case "H264":
                switch h264(video, pt, allowedProfileLevelIDs) {
                case .failure(let c): return .failure(c)
                case .success(let n): if negotiated == nil { negotiated = n }
                }
            case "RTX", "RED", "ULPFEC":
                continue
            default:
                return .failure(.codecUnavailable)
            }
        }
        guard let negotiated else { return .failure(.codecUnavailable) }
        return .success(negotiated)
    }

    /// Contagens do filtro da answer (sem endereços, para o log).
    public struct AnswerFilterStats: Equatable, Sendable {
        public var kept = 0, ipv6 = 0, mdns = 0, tcp = 0, outOfSubnet = 0
        public var dropped: Int { ipv6 + mdns + tcp + outOfSubnet }
    }

    /// Remove da answer as linhas `a=candidate` não permitidas: só UDP, IPv4 RFC 1918 do mesmo /24 de algum
    /// endereço de `allowedAddresses`. Nada mais no SDP é alterado.
    public static func filterAnswerCandidates(
        _ sdp: String, allowedAddresses: [String]
    ) -> (sdp: String, stats: AnswerFilterStats) {
        var stats = AnswerFilterStats()
        let eol = sdp.contains("\r\n") ? "\r\n" : "\n"
        let lines = sdp.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        let kept = lines.filter { line in
            guard line.hasPrefix("a=candidate:") else { return true }
            let f = line.split(separator: " ")
            guard f.count >= 8 else { stats.outOfSubnet += 1; return false }
            let address = String(f[4])
            if f[2].lowercased() != "udp" { stats.tcp += 1; return false }
            if address.contains(":") { stats.ipv6 += 1; return false }
            if address.lowercased().hasSuffix(".local") { stats.mdns += 1; return false }
            guard isRFC1918IPv4(address), sameSlash24(address, as: allowedAddresses) else {
                stats.outOfSubnet += 1; return false
            }
            stats.kept += 1
            return true
        }
        return (kept.joined(separator: eol), stats)
    }

    private static func h264(
        _ video: Section, _ pt: String, _ allowedProfileLevelIDs: [String]?
    ) -> Result<NegotiatedH264, SignalReason> {
        guard let payload = Int(pt) else { return .failure(.codecUnavailable) }
        let params = CodecDescriptor(name: "H264", fmtp: video.fmtp[pt] ?? "").parameters
        guard params[CodecDescriptor.conflictMarker] == nil,
            let profile = params["profile-level-id"]?.lowercased(), profile.utf8.count == 6, profile.isHex
        else { return .failure(.codecUnavailable) }
        var mode = 0
        if let raw = params["packetization-mode"] {
            guard let m = Int(raw), (0...2).contains(m) else { return .failure(.codecUnavailable) }
            mode = m
        }
        if let allowed = allowedProfileLevelIDs, !allowed.map({ $0.lowercased() }).contains(profile) {
            return .failure(.codecUnavailable)
        }
        let normalized = Dictionary(
            uniqueKeysWithValues: params.map { ($0.key.lowercased(), $0.value.lowercased()) })
        return .success(NegotiatedH264(payloadType: payload, profileLevelID: profile, packetizationMode: mode, parameters: normalized))
    }

    // MARK: Endereços (F-RD)

    /// `IN IP4 <ipv4 literal>`; com `allowed`, só `0.0.0.0` ou RFC 1918 do mesmo /24 de um deles.
    private static func isAllowedConnection(_ line: String, allowed: [String]?) -> Bool {
        let f = line.split(separator: " ", omittingEmptySubsequences: true)
        guard f.count == 3, f[0] == "IN", f[1] == "IP4" else { return false }
        let address = String(f[2])
        guard address.isIPv4Literal else { return false }
        guard let allowed else { return true }
        return address == "0.0.0.0" || (isRFC1918IPv4(address) && sameSlash24(address, as: allowed))
    }

    /// P29b: with a dynamic IP, a `c=` line is either the wildcard or exactly the address the server is bound to.
    private static func isBoundConnection(_ line: String, boundHost: String?) -> Bool {
        guard let boundHost else { return true }
        let address = line.split(separator: " ").last.map(String.init) ?? ""
        return address == "0.0.0.0" || address == boundHost
    }

    private static func octets(_ address: String) -> [Int]? {
        guard address.isIPv4Literal else { return nil }
        let o = address.split(separator: ".").compactMap { Int($0) }
        return o.count == 4 ? o : nil
    }

    static func isRFC1918IPv4(_ address: String) -> Bool {
        guard let o = octets(address) else { return false }
        return o[0] == 10 || (o[0] == 172 && (16...31).contains(o[1])) || (o[0] == 192 && o[1] == 168)
    }

    static func sameSlash24(_ address: String, as allowed: [String]) -> Bool {
        guard let a = octets(address) else { return false }
        return allowed.contains { b in
            guard let o = octets(b) else { return false }
            return o[0] == a[0] && o[1] == a[1] && o[2] == a[2]
        }
    }

    /// Offer do host: um m=video só com H.264 (CB `42e01f` pm=1, ou o fallback), `a=sendonly`, e candidates
    /// só UDP com IPv4 literal (nem `.local`, nem IPv6, nem TCP). `rtx`, `red` e `ulpfec` são toleradas como
    /// auxiliares do próprio H.264 (a libwebrtc as inclui); qualquer outro codec é `CODEC_UNAVAILABLE`.
    public static func validateOffer(
        _ sdp: String, fallbackProfileLevelID: String? = nil, boundHost: String? = nil
    ) -> Result<SdpSummary, SignalReason> {
        let parsed: Parsed
        switch parse(sdp) {
        case .failure(let c): return .failure(c)
        case .success(let p): parsed = p
        }
        guard parsed.sections.count == 1, parsed.sections[0].kind == "video",
            parsed.connectionLines.allSatisfy({ isAllowedConnection($0, allowed: nil) }),
            parsed.connectionLines.allSatisfy({ isBoundConnection($0, boundHost: boundHost) })
        else { return .failure(.sdpFailed) }
        let video = parsed.sections[0]
        guard (video.direction ?? parsed.sessionDirection) == "sendonly" else { return .failure(.sdpFailed) }

        var h264 = 0
        for pt in video.formats {
            switch video.rtpmap[pt]?.name {
            case "H264":
                let d = CodecDescriptor(name: "H264", fmtp: video.fmtp[pt] ?? "")
                guard (try? CodecSelection.selectH264(from: [d], fallbackProfileLevelID: fallbackProfileLevelID)) != nil
                else { return .failure(.codecUnavailable) }
                h264 += 1
            case "RTX", "RED", "ULPFEC":
                continue
            default:
                return .failure(.codecUnavailable)
            }
        }
        guard h264 > 0 else { return .failure(.codecUnavailable) }

        let c = parsed.candidates
        guard c.total > 0, c.ipv4 == c.total, c.tcp == 0, c.nonUDP == 0, c.ipv6 == 0, c.mdns == 0, c.hostname == 0 else {
            return .failure(.sdpFailed)
        }
        return .success(parsed.summary)
    }

    // MARK: Parser

    struct Rtpmap { let name: String }

    struct Section {
        var kind: String
        var port: Int
        var formats: [String]
        var direction: String?
        var rtpmap: [String: Rtpmap] = [:]
        var fmtp: [String: String] = [:]
        var hasFingerprint = false
    }

    struct CandidateInfo { let transport: String; let address: String }

    struct Parsed {
        var lines = 0
        var sections: [Section] = []
        var sessionDirection: String?
        var hasFingerprint = false
        /// Valor de cada `c=` (depois do `=`).
        var connectionLines: [String] = []
        var candidateList: [CandidateInfo] = []
        var candidates = SdpCandidateCounts()
        var extmap: [String] = []
        /// Todos os m=, em ordem (inclusive não-vídeo), para a contagem.
        var kinds: [String] = []

        var summary: SdpSummary {
            var s = SdpSummary()
            s.lines = lines
            s.video = kinds.filter { $0 == "video" }.count
            s.audio = kinds.filter { $0 == "audio" }.count
            s.application = kinds.filter { $0 == "application" }.count
            for sec in sections where sec.kind == "video" {
                for pt in sec.formats {
                    if let n = sec.rtpmap[pt]?.name, !s.codecs.contains(n) { s.codecs.append(n) }
                    if sec.rtpmap[pt]?.name == "H264", let f = sec.fmtp[pt] { s.fmtp.append("\(pt) \(SdpInfo.safeFmtp(f))") }
                }
            }
            s.fmtp = Array(s.fmtp.prefix(SdpLimits.maxSummaryItems))
            s.extmap = Array(extmap.prefix(SdpLimits.maxSummaryItems))
            s.candidates = candidates
            return s
        }
    }

    /// `sections` guarda só os m= que importam à validação; os demais ficam em `kinds`. Para a answer, um m=
    /// de áudio/application precisa invalidar o SDP, então toda m= entra em `sections`.
    static func parse(_ sdp: String) -> Result<Parsed, SignalReason> {
        guard !sdp.isEmpty, sdp.utf16.count <= SdpLimits.maxChars else { return .failure(.sdpFailed) }
        var raw = sdp.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
        if raw.last?.isEmpty == true { raw.removeLast() }
        guard !raw.isEmpty, raw.count <= SdpLimits.maxLines else { return .failure(.sdpFailed) }

        var p = Parsed()
        p.lines = raw.count
        for line in raw {
            let text = line.hasSuffix("\r") ? String(line.dropLast()) : String(line)
            guard text.utf16.count <= SdpLimits.maxLineChars, let kind = text.unicodeScalars.first, kind.isASCIILetter,
                text.unicodeScalars.dropFirst().first == "="
            else { return .failure(.sdpFailed) }
            let value = String(text.dropFirst(2))

            switch kind {
            case "m":
                // m=<media> <port>[/n] <proto> <fmt> ...
                let f = value.split(separator: " ", omittingEmptySubsequences: true)
                guard f.count >= 4, let port = Int(f[1].prefix { $0 != "/" }) else { return .failure(.sdpFailed) }
                p.kinds.append(String(f[0]))
                p.sections.append(Section(kind: String(f[0]), port: port, formats: f.dropFirst(3).map(String.init)))
            case "c":
                p.connectionLines.append(value)
            case "a":
                guard parseAttribute(value, into: &p) else { return .failure(.sdpFailed) }
            default:
                break
            }
        }
        return .success(p)
    }

    private static func parseAttribute(_ value: String, into p: inout Parsed) -> Bool {
        let name = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let key = String(name[0])
        let arg = name.count > 1 ? String(name[1]) : ""
        let idx = p.sections.count - 1
        switch key {
        case "sendonly", "recvonly", "sendrecv", "inactive":
            if idx >= 0 { p.sections[idx].direction = key } else { p.sessionDirection = key }
        case "rtpmap":
            // <pt> <name>/<clock>[/<params>]
            let f = arg.split(separator: " ", maxSplits: 1)
            guard idx >= 0, f.count == 2 else { return idx < 0 ? true : false }
            // Nome do codec: `[A-Za-z0-9._-]{1,32}` (vai ao log); vazio ou com outro caractere é SDP inválido.
            let name = String(f[1].prefix { $0 != "/" }).uppercased()
            guard !name.isEmpty, name.utf8.count <= 32,
                name.utf8.allSatisfy({ $0.isAlnum || $0 == 46 || $0 == 95 || $0 == 45 })
            else { return false }
            // Dois rtpmap para o mesmo payload são ambíguos.
            guard p.sections[idx].rtpmap.updateValue(Rtpmap(name: name), forKey: String(f[0])) == nil else { return false }
        case "fmtp":
            let f = arg.split(separator: " ", maxSplits: 1)
            guard idx >= 0 else { return true }
            guard f.count == 2 else { return false }
            // Dois fmtp para o mesmo payload (M1): "o último vence" não é aceitável.
            guard p.sections[idx].fmtp.updateValue(String(f[1]), forKey: String(f[0])) == nil else { return false }
        case "fingerprint":
            if idx >= 0 { p.sections[idx].hasFingerprint = true } else { p.hasFingerprint = true }
        case "extmap":
            if let e = safeExtmap(arg) { p.extmap.append(e) }
        case "candidate":
            return countCandidate(arg, into: &p.candidates, list: &p.candidateList)
        default:
            break
        }
        return true
    }

    /// `<foundation> <component> <transport> <priority> <address> <port> typ <type> ...`
    private static func countCandidate(
        _ arg: String, into c: inout SdpCandidateCounts, list: inout [CandidateInfo]
    ) -> Bool {
        let f = arg.split(separator: " ", omittingEmptySubsequences: true)
        guard f.count >= 8, f[6] == "typ" else { return false }
        c.total += 1
        if f[2].lowercased() == "tcp" { c.tcp += 1 }
        if f[2].lowercased() != "udp" { c.nonUDP += 1 }
        let address = String(f[4])
        list.append(CandidateInfo(transport: f[2].lowercased(), address: address))
        if address.contains(":") { c.ipv6 += 1 }
        else if address.lowercased().hasSuffix(".local") { c.mdns += 1 }
        else if address.isIPv4Literal { c.ipv4 += 1 }
        else { c.hostname += 1 }
        switch f[7] {
        case "host": c.host += 1
        case "srflx": c.srflx += 1
        case "relay": c.relay += 1
        default: break
        }
        return true
    }

    // MARK: Filtros do resumo

    /// "k=v;k2=v2" → "k=v k2=v2": chaves `[a-z0-9-]{1,32}` e valores `[A-Za-z0-9]{1,16}`; o resto é descartado
    /// (nunca devolve endereço: ponto, dois-pontos e barra não passam). Ordenado por chave.
    static func safeFmtp(_ fmtp: String) -> String {
        CodecDescriptor(name: "H264", fmtp: fmtp).parameters
            .filter { k, v in
                k.utf8.count <= 32 && !k.isEmpty && k.utf8.allSatisfy { $0.isLowerAlnumOrDash }
                    && v.utf8.count <= 16 && !v.isEmpty && v.utf8.allSatisfy { $0.isAlnum }
            }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.lowercased())" }
            .joined(separator: " ")
    }

    /// "<id>[/dir] <uri> ..." → "<id> <uri>" (só id numérico e URI de caracteres comuns, ≤ 100).
    static func safeExtmap(_ arg: String) -> String? {
        let f = arg.split(separator: " ", omittingEmptySubsequences: true)
        guard f.count >= 2, let id = Int(f[0].prefix { $0 != "/" }), (1...255).contains(id) else { return nil }
        let uri = f[1]
        guard uri.utf8.count <= 100, uri.utf8.allSatisfy({ $0.isAlnum || ":._/-".utf8.contains($0) }) else { return nil }
        return "\(id) \(uri)"
    }
}

private extension UInt8 {
    var isAlnum: Bool { (48...57).contains(self) || (65...90).contains(self) || (97...122).contains(self) }
    var isLowerAlnumOrDash: Bool { (48...57).contains(self) || (97...122).contains(self) || self == 45 }
}

private extension Unicode.Scalar {
    var isASCIILetter: Bool { (65...90).contains(value) || (97...122).contains(value) }
}

private extension String {
    var isHex: Bool { utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }

    /// a.b.c.d com cada parte de 1 a 3 dígitos ASCII e ≤ 255.
    var isIPv4Literal: Bool {
        let parts = split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy {
            (1...3).contains($0.utf8.count) && $0.utf8.allSatisfy { (48...57).contains($0) } && Int($0)! <= 255
        }
    }
}
