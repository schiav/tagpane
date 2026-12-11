/// Por que o servidor não subiu, em linguagem para o menu (R11: `PORT_IN_USE` com mensagem clara).
public enum ServerStartIssue: Equatable, Sendable {
    case portInUse(Int)
    case invalidBind(String)
    case noLocalNetwork
    case tlsFiles(String)
    case tlsInvalid(String)
    case other(String)

    public var code: String {
        switch self {
        case .portInUse: SignalReason.portInUse.rawValue
        case .invalidBind: "INVALID_BIND"
        case .noLocalNetwork: "NO_LOCAL_NETWORK"
        case .tlsFiles, .tlsInvalid: SignalReason.tlsRequired.rawValue
        case .other: SignalReason.internalError.rawValue
        }
    }

    public var message: String {
        switch self {
        case .portInUse(let port):
            "Porta \(port) em uso. Feche a POC (ou outro programa que use a \(port)) e abra o app de novo."
        case .invalidBind(let detail):
            "Endereço de bind inválido: \(detail)"
        case .noLocalNetwork:
            "Sem rede local. Conecte o Mac ao Wi-Fi ou à Ethernet da sua casa e abra o app de novo."
        case .tlsFiles(let path):
            "Certificado ou chave TLS ausente ou ilegível em \(path). Rode Scripts/setup-tls.sh (--renew se já existir)."
        case .tlsInvalid(let path):
            "Certificado ou chave TLS inválidos em \(path) (arquivo corrompido ou chave que não casa com o certificado). Rode Scripts/setup-tls.sh (--renew se já existir)."
        case .other(let detail):
            "Falha ao iniciar o servidor: \(detail)"
        }
    }
}
