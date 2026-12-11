/// Why the server did not start, in menu language (R11: `PORT_IN_USE` com mensagem clara).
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

    public func message(_ strings: Strings = .current) -> String {
        switch self {
        case .portInUse(let port): strings(.issuePortInUse, port)
        case .invalidBind(let detail): strings(.issueInvalidBind, detail)
        case .noLocalNetwork: strings(.issueNoNetwork)
        case .tlsFiles(let path): strings(.issueTLSFiles, path)
        case .tlsInvalid(let path): strings(.issueTLSInvalid, path)
        case .other(let detail): strings(.issueOther, detail)
        }
    }
}
