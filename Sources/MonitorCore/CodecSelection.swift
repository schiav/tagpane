/// Codec de vídeo como nome + parâmetros fmtp, sem depender do WebRTC.
public struct CodecDescriptor: Equatable, Sendable {
    public let name: String
    public let parameters: [String: String]

    /// Chave sentinela posta por `init(name:fmtp:)` quando o fmtp repete uma chave com valor diferente.
    static let conflictMarker = "x-monitor-conflicting-fmtp"
    public init(name: String, parameters: [String: String]) {
        self.name = name
        self.parameters = parameters
    }

    /// Constrói a partir de uma linha fmtp ("k=v;k2=v2"). Chaves em minúsculas; espaços aparados.
    public init(name: String, fmtp: String) {
        var params: [String: String] = [:]
        var conflicting = false
        for part in fmtp.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = kv[0].trimmedASCII.lowercased()
            guard !key.isEmpty else { continue }
            let value = kv.count > 1 ? kv[1].trimmedASCII : ""
            if let old = params[key], old.lowercased() != value.lowercased() { conflicting = true }
            params[key] = value
        }
        // Chave repetida com valores diferentes é ambígua: o codec fica sem correspondência
        // possível (selectH264 → CODEC_UNAVAILABLE) em vez de "o último vence".
        if conflicting { params[Self.conflictMarker] = "1" }
        self.init(name: name, parameters: params)
    }
}

public enum CodecSelectionError: Error, Equatable, Sendable {
    case codecUnavailable

    /// Código estável para logs e respostas.
    public var code: String { "CODEC_UNAVAILABLE" }
}

public enum CodecSelection {
    /// H.264 Constrained Baseline, nível 3.1 (D5).
    public static let constrainedBaseline = "42e01f"

    /// Devolve só o H.264 com `profile-level-id` = CB e `packetization-mode=1`, ou, se
    /// CB não existir e `fallbackProfileLevelID` (ex.: "640c1f") foi informado, só o do fallback.
    /// Sem correspondência (inclusive sem H.264): `CODEC_UNAVAILABLE`.
    public static func selectH264(
        from codecs: [CodecDescriptor],
        fallbackProfileLevelID: String? = nil
    ) throws -> [CodecDescriptor] {
        let h264 = codecs.filter {
            $0.name.lowercased() == "h264"
                && $0.parameters[CodecDescriptor.conflictMarker] == nil
                && !$0.parameters.hasConflictingKeys
        }
        for wanted in [constrainedBaseline] + (fallbackProfileLevelID.map { [$0.trimmedASCII.lowercased()] } ?? []) {
            let match = h264.filter { c in
                c.parameters.normalized["profile-level-id"] == wanted
                    && c.parameters.normalized["packetization-mode"] == "1"
            }
            if !match.isEmpty { return match }
        }
        throw CodecSelectionError.codecUnavailable
    }
}

private extension Dictionary where Key == String, Value == String {
    /// Duas chaves que só diferem em caixa/espaços com valores diferentes (ordem do Dictionary decidiria o vencedor).
    var hasConflictingKeys: Bool {
        var seen: [String: String] = [:]
        for (k, v) in self {
            let key = k.trimmedASCII.lowercased(), value = v.trimmedASCII.lowercased()
            if let old = seen[key], old != value { return true }
            seen[key] = value
        }
        return false
    }
    /// Chaves e valores em minúsculas, sem espaços nas pontas.
    var normalized: [String: String] {
        var out: [String: String] = [:]
        for (k, v) in self { out[k.trimmedASCII.lowercased()] = v.trimmedASCII.lowercased() }
        return out
    }
}

private extension StringProtocol {
    var trimmedASCII: String {
        var s = Substring(self)
        while let f = s.first, f.isWhitespace { s.removeFirst() }
        while let l = s.last, l.isWhitespace { s.removeLast() }
        return String(s)
    }
}
