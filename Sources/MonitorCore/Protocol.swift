import Foundation

// Protocolo WSS v1 (porta de `src/protocol.cjs` da POC, commit c57e71d): formato exato das mensagens do
// receptor, limites, ordem da sinalização e mensagens do host. Puro: sem rede, sem relógio, sem estado.
// O receptor embutido (Resources/receiver, cópia exata da POC) define o contrato; nada aqui o altera.

/// Limites do protocolo (`CONFIG` da POC).
public enum ProtocolLimits {
    public static let version = 1
    /// `maxWsMessageBytes`: tamanho máximo, em bytes UTF-8, de uma mensagem.
    public static let maxMessageBytes = 131_072
    public static let maxSdpChars = 120_000
    public static let msgRatePerSecond = 10
    public static let msgRateWindowMs = 1_000
    public static let statsIntervalMs = 5_000
    public static let helloTimeoutMs = 5_000
    static let maxUserAgentChars = 256
}

/// Códigos de erro tipados do protocolo (`REASONS` da POC). Também são os motivos de `stop`.
public enum SignalReason: String, Error, Sendable, CaseIterable {
    case unsupportedClient = "UNSUPPORTED_CLIENT"
    case badMessage = "BAD_MESSAGE"
    case authFailed = "AUTH_FAILED"
    case rateLimited = "RATE_LIMITED"
    case busy = "BUSY"
    case userRejected = "USER_REJECTED"
    case timeout = "TIMEOUT"
    case permissionRequired = "PERMISSION_REQUIRED"
    case sourceGone = "SOURCE_GONE"
    case codecUnavailable = "CODEC_UNAVAILABLE"
    case sdpFailed = "SDP_FAILED"
    case iceFailed = "ICE_FAILED"
    case playbackBlocked = "PLAYBACK_BLOCKED"
    case tlsRequired = "TLS_REQUIRED"
    case portInUse = "PORT_IN_USE"
    case displayFailed = "DISPLAY_FAILED"
    case helperExited = "HELPER_EXITED"
    case userStop = "USER_STOP"
    case connectionLost = "CONNECTION_LOST"
    case internalError = "INTERNAL_ERROR"
    // Remembered-device flow (plan §3.3, §3.7).
    case deviceUnknown = "DEVICE_UNKNOWN"
    case deviceRevoked = "DEVICE_REVOKED"
    case replaced = "REPLACED"
    case hostSleep = "HOST_SLEEP"
    case networkChanged = "NETWORK_CHANGED"
    /// P32: a página do receptor no iPad é de uma versão anterior à que o host serve; recarregar resolve.
    case receiverOutdated = "RECEIVER_OUTDATED"
}

/// Capacidades que o receptor declara no `pair-request` (chaves fixas).
public struct ReceiverCapabilities: Equatable, Sendable {
    public let userAgent: String
    /// `null` quando o navegador não expõe `isSecureContext`; não é inferido.
    public let secureContext: Bool?
    public let rtcPeerConnection: Bool
    public let mediaStream: Bool
    public let videoSrcObject: Bool
    public let promises: Bool
    public let getStats: Bool
    /// P32: versão do receptor (`RECEIVER_VERSION` em receiver.js). Ausente em receptores antigos.
    public let receiverVersion: String?

    public init(
        userAgent: String, secureContext: Bool?, rtcPeerConnection: Bool, mediaStream: Bool,
        videoSrcObject: Bool, promises: Bool, getStats: Bool, receiverVersion: String? = nil
    ) {
        self.userAgent = userAgent
        self.secureContext = secureContext
        self.rtcPeerConnection = rtcPeerConnection
        self.mediaStream = mediaStream
        self.videoSrcObject = videoSrcObject
        self.promises = promises
        self.getStats = getStats
        self.receiverVersion = receiverVersion
    }
}

/// P32: versão do receptor servido. Fica numa constante de `js/protocol.js` (`var RECEIVER_VERSION = '...'`);
/// o `package_app.sh` troca o valor de desenvolvimento ("dev") por um hash dos arquivos na cópia do .app.
public enum ReceiverVersion {
    /// Limite do campo vindo do receptor (e da constante).
    public static let maxLength = 64

    static func isValid(_ s: String) -> Bool {
        (1...maxLength).contains(s.utf8.count)
            && s.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95 || $0 == 46 }
    }

    /// Valor de `var RECEIVER_VERSION = '...';` no texto do js/protocol.js; `nil` se ausente ou inválido.
    public static func extract(from source: String) -> String? {
        guard let r = source.range(of: "RECEIVER_VERSION = '") else { return nil }
        let rest = source[r.upperBound...]
        guard let end = rest.firstIndex(of: "'") else { return nil }
        let v = String(rest[..<end])
        return isValid(v) ? v : nil
    }

    public static func read(fromReceiverDirectory dir: URL) -> String? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("js/protocol.js")) else { return nil }
        return extract(from: String(decoding: data, as: UTF8.self))
    }
}

/// Amostra de estatísticas do receptor (chaves fixas; contadores não suportados são `nil`).
public struct StatsSample: Equatable, Sendable {
    public let timestampMs: Double
    public let videoWidth: Int
    public let videoHeight: Int
    public let framesDecoded: Double?
    public let framesDropped: Double?
    public let bytesReceived: Double?
    public let packetsLost: Double?
    public let fps: Double?
    public let currentTime: Double
    public let codec: String?
    public let iceState: String
}

/// Mensagens que o receptor (iPad) pode enviar ao host. `offer`, `paired`, `pair-pending` e `error`
/// são só do host: vindas do iPad são `BAD_MESSAGE`.
public enum SignalMessage: Equatable, Sendable {
    /// `remember` asks the host to issue a credential after approval; absent means `false`.
    case pairRequest(pin: String, capabilities: ReceiverCapabilities, remember: Bool)
    /// First message of a reconnecting remembered device. The token is a secret: never log it.
    case resume(deviceId: String, token: String, capabilities: ReceiverCapabilities)
    case receiverReady(sessionId: String)
    case answer(sessionId: String, sdp: String)
    case playing(sessionId: String, width: Int, height: Int)
    case stats(sessionId: String, sample: StatsSample)
    case stop(sessionId: String, reason: SignalReason)
    /// Touch gesture. It is an input channel into the Mac, so it is only acted on for a device the user allowed.
    case input(sessionId: String, input: RemoteInput)

    public var sessionId: String? {
        switch self {
        case .pairRequest, .resume: nil
        case .receiverReady(let s), .answer(let s, _), .playing(let s, _, _), .stats(let s, _), .stop(let s, _), .input(let s, _): s
        }
    }
}

/// Contexto da sessão para a verificação de ordem (`checkOrder`).
public struct OrderContext: Equatable, Sendable {
    public var phase: SessionPhase
    public var sessionId: String?
    public var offerSent: Bool
    public var receiverReady: Bool
    public var answered: Bool
    public var stoppedSessions: [String]

    public init(
        phase: SessionPhase, sessionId: String?, offerSent: Bool = false, receiverReady: Bool = false,
        answered: Bool = false, stoppedSessions: [String] = []
    ) {
        self.phase = phase
        self.sessionId = sessionId
        self.offerSent = offerSent
        self.receiverReady = receiverReady
        self.answered = answered
        self.stoppedSessions = stoppedSessions
    }
}

public enum OrderOutcome: Equatable, Sendable {
    case proceed
    /// `stop` de uma sessão já encerrada: aceito e sem efeito.
    case idempotent
}

public enum SignalProtocol {
    /// Entrada bruta (texto de um frame WS) → mensagem validada ou `BAD_MESSAGE`. Nunca lança.
    public static func parse(_ raw: String) -> Result<SignalMessage, SignalReason> {
        guard raw.utf8.count <= ProtocolLimits.maxMessageBytes,
            let value = try? JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8)),
            case .object(let obj) = value,
            obj["v"]?.integer == ProtocolLimits.version,
            case .string(let type)? = obj["type"]
        else { return .failure(.badMessage) }
        guard let message = message(type: type, object: obj) else { return .failure(.badMessage) }
        return .success(message)
    }

    private static func message(type: String, object o: [String: JSONValue]) -> SignalMessage? {
        func exact(_ keys: [String]) -> Bool { Set(o.keys) == Set(["v", "type"] + keys) }
        switch type {
        case "pair-request":
            let withRemember = exact(["pin", "capabilities", "remember"])
            guard withRemember || exact(["pin", "capabilities"]), let pin = o["pin"]?.pin,
                let caps = o["capabilities"]?.capabilities
            else { return nil }
            var remember = false
            if withRemember {
                guard case .bool(let b)? = o["remember"] else { return nil }
                remember = b
            }
            return .pairRequest(pin: pin, capabilities: caps, remember: remember)
        case "resume":
            guard exact(["deviceId", "token", "capabilities"]), let id = o["deviceId"]?.deviceId,
                let token = o["token"]?.deviceToken, let caps = o["capabilities"]?.capabilities
            else { return nil }
            return .resume(deviceId: id, token: token, capabilities: caps)
        case "receiver-ready":
            guard exact(["sessionId"]), let sid = o["sessionId"]?.sessionId else { return nil }
            return .receiverReady(sessionId: sid)
        case "answer":
            guard exact(["sessionId", "sdp"]), let sid = o["sessionId"]?.sessionId, let sdp = o["sdp"]?.sdp
            else { return nil }
            return .answer(sessionId: sid, sdp: sdp)
        case "playing":
            guard exact(["sessionId", "width", "height"]), let sid = o["sessionId"]?.sessionId,
                let w = o["width"]?.positiveInt, let h = o["height"]?.positiveInt
            else { return nil }
            return .playing(sessionId: sid, width: w, height: h)
        case "stats":
            guard exact(["sessionId", "sample"]), let sid = o["sessionId"]?.sessionId, let s = o["sample"]?.statsSample
            else { return nil }
            return .stats(sessionId: sid, sample: s)
        case "stop":
            guard exact(["sessionId", "reason"]), let sid = o["sessionId"]?.sessionId,
                case .string(let r)? = o["reason"], let reason = SignalReason(rawValue: r)
            else { return nil }
            return .stop(sessionId: sid, reason: reason)
        case "input":
            guard exact(["sessionId", "kind", "x", "y", "dx", "dy"]), let sid = o["sessionId"]?.sessionId,
                case .string(let kind)? = o["kind"], let x = o["x"]?.number, let y = o["y"]?.number,
                let dx = o["dx"]?.number, let dy = o["dy"]?.number,
                let input = RemoteInput.parse(kind: kind, x: x, y: y, dx: dx, dy: dy)
            else { return nil }
            return .input(sessionId: sid, input: input)
        default:
            return nil
        }
    }

    /// Ordem da sinalização (§7). Função pura: não altera o contexto; quem chama aplica o efeito.
    public static func checkOrder(_ ctx: OrderContext, _ msg: SignalMessage) -> Result<OrderOutcome, SignalReason> {
        let sameSession = ctx.sessionId != nil && msg.sessionId == ctx.sessionId
        switch msg {
        case .stop(let sid, _):
            if ctx.stoppedSessions.contains(sid) { return .success(.idempotent) }
            return sameSession ? .success(.proceed) : .failure(.authFailed)
        case .receiverReady:
            guard sameSession else { return .failure(.authFailed) }
            if ctx.phase != .negotiating || ctx.offerSent || ctx.receiverReady { return .failure(.badMessage) }
            return .success(.proceed)
        case .answer:
            guard sameSession else { return .failure(.authFailed) }
            if ctx.phase != .negotiating || !ctx.offerSent || ctx.answered { return .failure(.badMessage) }
            return .success(.proceed)
        case .playing:
            guard sameSession else { return .failure(.authFailed) }
            if !ctx.answered || !(ctx.phase == .negotiating || ctx.phase == .streaming) { return .failure(.badMessage) }
            return .success(.proceed)
        case .stats, .input:
            guard sameSession else { return .failure(.authFailed) }
            return ctx.phase == .streaming ? .success(.proceed) : .failure(.badMessage)
        case .pairRequest, .resume:
            return .failure(.badMessage)
        }
    }

    /// Socket sem hello no prazo expira (`helloExpired`). O servidor aplica isso com um timer (S06);
    /// a função fica aqui para fixar a regra e testá-la.
    public static func helloExpired(
        openedAt: Int, now: Int, helloReceived: Bool, helloTimeoutMs: Int = ProtocolLimits.helloTimeoutMs
    ) -> Bool {
        !helloReceived && now - openedAt >= helloTimeoutMs
    }
}

/// Janela móvel por socket: mensagens aceitas nos últimos `windowMs` (`createMessageRateLimiter`).
public struct MessageRateLimiter: Sendable {
    private let limit: Int
    private let windowMs: Int
    private var stamps: [Int] = []

    public init(limit: Int = ProtocolLimits.msgRatePerSecond, windowMs: Int = ProtocolLimits.msgRateWindowMs) {
        self.limit = limit
        self.windowMs = windowMs
    }

    public mutating func allow(now: Int) -> Bool {
        stamps.removeAll { $0 <= now - windowMs }
        guard stamps.count < limit else { return false }
        stamps.append(now)
        return true
    }
}

/// `stats` aceito no máximo a cada intervalo; a primeira amostra sempre passa (`createStatsGate`).
public struct StatsGate: Sendable {
    private let intervalMs: Int
    private var last: Int?

    public init(intervalMs: Int = ProtocolLimits.statsIntervalMs) { self.intervalMs = intervalMs }

    public mutating func allow(now: Int) -> Bool {
        if let last, now - last < intervalMs { return false }
        last = now
        return true
    }
}

/// Host messages for the receiver, in the format the bundled `receiver.js` expects. Technical English text: the receiver ignores it and shows its own localized text.
public enum SignalOutbound {
    private static let publicMessages: [SignalReason: String] = [
        .authFailed: "Invalid or expired code.",
        .rateLimited: "Too many attempts. Wait and ask for a new code.",
        .busy: "Another device is already pairing or connected.",
        .userRejected: "Connection declined on the Mac.",
        .userStop: "Streaming stopped.",
        .timeout: "Timed out. Ask for a new code.",
        .badMessage: "Invalid message.",
        .internalError: "Internal error.",
        .sourceGone: "The video source ended.",
        .codecUnavailable: "H.264 unavailable or not negotiated.",
        .sdpFailed: "Failed to negotiate the video (SDP).",
        .iceFailed: "Media connection failed (ICE).",
        .connectionLost: "Connection to the iPad lost.",
        .playbackBlocked: "The iPad blocked playback.",
        .deviceUnknown: "This iPad is no longer paired. Pair again.",
        .deviceRevoked: "This iPad was forgotten on the Mac. Pair again.",
        .replaced: "Another session of this iPad took over the connection.",
        .hostSleep: "Mac is asleep.",
        .networkChanged: "The Mac's network changed. Reconnecting.",
        .receiverOutdated: "Receiver out of date. Reload the page.",
    ]

    /// Short fixed text; never echoes client input or the code.
    public static func publicMessage(_ reason: SignalReason) -> String {
        String((publicMessages[reason] ?? publicMessages[.internalError]!).prefix(200))
    }

    public static func pairPending() -> String { encode(["type": "pair-pending"]) }
    /// `rememberLimit`: the receiver asked to be remembered but the device limit prevented the credential (F-RM4/S2).
    public static func paired(sessionId: String, rememberLimit: Bool = false) -> String {
        var m: [String: Any] = ["type": "paired", "sessionId": sessionId]
        if rememberLimit { m["rememberLimit"] = true }
        return encode(m)
    }
    /// Sent once after approval when the receiver asked to be remembered. Carries the secret token.
    public static func credential(deviceId: String, token: String) -> String {
        encode(["type": "credential", "deviceId": deviceId, "token": token])
    }
    public static func offer(sessionId: String, sdp: String) -> String {
        encode(["type": "offer", "sessionId": sessionId, "sdp": sdp])
    }
    public static func stop(sessionId: String, reason: SignalReason) -> String {
        encode(["type": "stop", "sessionId": sessionId, "reason": reason.rawValue])
    }
    /// Tells the receiver whether gestures go to the Mac; otherwise touches keep their plain page behaviour.
    public static func inputState(enabled: Bool) -> String { encode(["type": "input-state", "enabled": enabled]) }
    public static func error(_ reason: SignalReason) -> String {
        encode(["type": "error", "code": reason.rawValue, "message": publicMessage(reason)])
    }

    private static func encode(_ fields: [String: Any]) -> String {
        var object: [String: Any] = fields
        object["v"] = ProtocolLimits.version
        // Só String/Int/Bool: a serialização não falha.
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - JSON tipado (distingue bool, número, string e null; JSONSerialization não distingue)

enum JSONValue: Decodable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    /// Como `Number.isInteger` do JS: 1024 e 1024.0 são inteiros; 1024.5, texto e bool não.
    var integer: Int? {
        switch self {
        case .int(let i): return i
        case .double(let d) where d.isFinite && d == d.rounded() && abs(d) < 9e15: return Int(d)
        default: return nil
        }
    }

    var positiveInt: Int? { integer.flatMap { $0 > 0 ? $0 : nil } }
    var nonNegativeInt: Int? { integer.flatMap { $0 >= 0 ? $0 : nil } }

    var number: Double? {
        switch self {
        case .int(let i): Double(i)
        case .double(let d) where d.isFinite: d
        default: nil
        }
    }

    /// `null` ou número finito. O `Optional<Optional>` distingue "inválido" (nil) de "null" (.some(nil)).
    var numberOrNull: Double?? {
        if case .null = self { return .some(nil) }
        return number.map { .some($0) }
    }

    func string(maxUTF16: Int) -> String? {
        if case .string(let s) = self, s.utf16.count <= maxUTF16 { return s }
        return nil
    }

    /// 32 hexadecimais minúsculos.
    var sessionId: String? {
        guard case .string(let s) = self, s.utf8.count == 32,
            s.utf8.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) })
        else { return nil }
        return s
    }

    /// 32 lowercase hex characters (128-bit `deviceId`).
    var deviceId: String? { sessionId }

    /// 43 base64url characters, no padding (256-bit token).
    var deviceToken: String? {
        guard case .string(let s) = self, s.utf8.count == 43,
            s.utf8.allSatisfy({
                ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95
            })
        else { return nil }
        return s
    }

    /// Exatamente 6 dígitos ASCII.
    var pin: String? {
        guard case .string(let s) = self, s.utf8.count == 6, s.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return nil }
        return s
    }

    var sdp: String? {
        guard case .string(let s) = self, !s.isEmpty, s.utf16.count <= ProtocolLimits.maxSdpChars else { return nil }
        return s
    }

    var capabilities: ReceiverCapabilities? {
        guard case .object(let o) = self else { return nil }
        let boolKeys = ["rtcPeerConnection", "mediaStream", "videoSrcObject", "promises", "getStats"]
        // `receiverVersion` é opcional (receptor antigo não manda); presente, tem de ser válido.
        let base = Set(["userAgent", "secureContext"] + boolKeys)
        var version: String?
        if o.keys.contains("receiverVersion") {
            guard case .string(let v)? = o["receiverVersion"], ReceiverVersion.isValid(v)
            else { return nil }
            version = v
        }
        guard Set(o.keys).subtracting(["receiverVersion"]) == base,
            let ua = o["userAgent"]?.string(maxUTF16: ProtocolLimits.maxUserAgentChars)
        else { return nil }
        let secure: Bool?
        switch o["secureContext"] {
        case .null?: secure = nil
        case .bool(let b)?: secure = b
        default: return nil
        }
        var flags: [Bool] = []
        for k in boolKeys {
            guard case .bool(let b)? = o[k] else { return nil }
            flags.append(b)
        }
        return ReceiverCapabilities(
            userAgent: ua, secureContext: secure, rtcPeerConnection: flags[0], mediaStream: flags[1],
            videoSrcObject: flags[2], promises: flags[3], getStats: flags[4], receiverVersion: version)
    }

    var statsSample: StatsSample? {
        guard case .object(let o) = self else { return nil }
        let keys = ["timestampMs", "videoWidth", "videoHeight", "framesDecoded", "framesDropped", "bytesReceived",
                    "packetsLost", "fps", "currentTime", "codec", "iceState"]
        guard Set(o.keys) == Set(keys),
            let ts = o["timestampMs"]?.number, let w = o["videoWidth"]?.nonNegativeInt,
            let h = o["videoHeight"]?.nonNegativeInt, let fd = o["framesDecoded"]?.numberOrNull,
            let fdr = o["framesDropped"]?.numberOrNull, let br = o["bytesReceived"]?.numberOrNull,
            let pl = o["packetsLost"]?.numberOrNull, let fps = o["fps"]?.numberOrNull,
            let ct = o["currentTime"]?.number, let ice = o["iceState"]?.string(maxUTF16: 32)
        else { return nil }
        let codec: String?
        if case .null? = o["codec"] { codec = nil }
        else if let c = o["codec"]?.string(maxUTF16: 64) { codec = c }
        else { return nil }
        return StatsSample(
            timestampMs: ts, videoWidth: w, videoHeight: h, framesDecoded: fd, framesDropped: fdr,
            bytesReceived: br, packetsLost: pl, fps: fps, currentTime: ct, codec: codec, iceState: ice)
    }
}
