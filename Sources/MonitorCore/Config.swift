/// Erros de validação da configuração.
public enum ConfigError: Error, Equatable, Sendable {
    case invalidHost(String)
    case invalidPort(Int)
    case emptyPath(String)
    case invalidPath(String)
}

/// Falhas da política de bind em produção (`MonitorConfig.validateForLANBind`).
public enum LANBindError: Error, Equatable, Sendable, CustomStringConvertible {
    case reservedRange(String)
    case notPrivate(String)
    case notOnLocalInterface(String)

    public var address: String {
        switch self {
        case .reservedRange(let a), .notPrivate(let a), .notOnLocalInterface(let a): a
        }
    }

    public var description: String {
        switch self {
        case .reservedRange(let a): "IP \(a) é de faixa reservada (0/8, 127/8, 169.254/16 ou 240/4); use o IP da LAN do Mac."
        case .notPrivate(let a): "IP \(a) não é privado (RFC 1918: 10/8, 172.16/12, 192.168/16); o servidor só atende na LAN."
        case .notOnLocalInterface(let a): "IP \(a) não pertence a nenhuma interface deste Mac; confira a rede (Wi-Fi/Ethernet) e o IP configurado."
        }
    }
}

/// Configuração pura do servidor: host IPv4 literal, porta e caminhos PEM de TLS.
///
/// O `init` é **permissivo de propósito** (R-B, N2/B7): valida só a sintaxe (IPv4 literal, unicast
/// e não 0.0.0.0/broadcast/multicast). Loopback (127/8), link-local (169.254/16), 0/8 e 240/4 passam,
/// porque o servidor precisa subir em 127.0.0.1 nos testes. "Bind só no IP da LAN" (R8) é uma
/// propriedade do ambiente em execução, não da sintaxe: quem sobe o servidor de verdade (o app)
/// chama `validateForLANBind()` antes do bind.
public struct MonitorConfig: Equatable, Sendable {
    public let host: String
    public let port: Int
    public let certPath: String
    public let keyPath: String

    public init(host: String, port: Int, certPath: String, keyPath: String) throws {
        guard Self.isIPv4Literal(host), Self.isUnicast(host) else { throw ConfigError.invalidHost(host) }
        guard (1...65535).contains(port) else { throw ConfigError.invalidPort(port) }
        guard !certPath.trimmed.isEmpty else { throw ConfigError.emptyPath("certPath") }
        guard !keyPath.trimmed.isEmpty else { throw ConfigError.emptyPath("keyPath") }
        guard !certPath.utf8.contains(0) else { throw ConfigError.invalidPath("certPath") }
        guard !keyPath.utf8.contains(0) else { throw ConfigError.invalidPath("keyPath") }
        self.host = host
        self.port = port
        self.certPath = certPath
        self.keyPath = keyPath
    }

    /// Política de produção (R-B N2/B7), separada do `init`: o IP tem de ser de uso privado (RFC 1918)
    /// **e** pertencer a uma interface deste Mac. Rejeita 0/8, 127/8, 169.254/16 e 240/4 antes de olhar
    /// as interfaces, com erro próprio. `localAddresses` é injetável para teste; por padrão vem de
    /// `getifaddrs`.
    public func validateForLANBind(localAddresses: [String] = LocalInterfaces.ipv4Addresses()) throws {
        guard !Self.isReservedRange(host) else { throw LANBindError.reservedRange(host) }
        guard Self.isRFC1918(host) else { throw LANBindError.notPrivate(host) }
        guard localAddresses.contains(host) else { throw LANBindError.notOnLocalInterface(host) }
    }

    /// 0/8, 127/8 (loopback), 169.254/16 (link-local) e 240/4 (reservado, classe E). Pressupõe IPv4 literal.
    static func isReservedRange(_ s: String) -> Bool {
        let o = s.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4 else { return true }
        return o[0] == 0 || o[0] == 127 || (o[0] == 169 && o[1] == 254) || o[0] >= 240
    }

    /// 10/8, 172.16/12 e 192.168/16. Pressupõe IPv4 literal.
    static func isRFC1918(_ s: String) -> Bool {
        let o = s.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4 else { return false }
        return o[0] == 10 || (o[0] == 172 && (16...31).contains(o[1])) || (o[0] == 192 && o[1] == 168)
    }

    /// Bind só em unicast (R8): rejeita 0.0.0.0 (todas as interfaces), broadcast e multicast 224.0.0.0/4.
    /// Pressupõe `isIPv4Literal(s)`.
    static func isUnicast(_ s: String) -> Bool {
        let octets = s.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return false }
        if octets == [0, 0, 0, 0] || octets == [255, 255, 255, 255] { return false }
        return !(224...239).contains(octets[0])
    }

    /// Quatro octetos decimais 0–255, só dígitos ASCII, sem zeros à esquerda.
    static func isIPv4Literal(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { p in
            guard (1...3).contains(p.count), p.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return false }
            if p.count > 1 && p.first == "0" { return false }
            return Int(p).map { $0 <= 255 } ?? false
        }
    }
}

private extension String {
    var trimmed: String {
        var s = Substring(self)
        while let f = s.first, f.isWhitespace { s.removeFirst() }
        while let l = s.last, l.isWhitespace { s.removeLast() }
        return String(s)
    }
}
