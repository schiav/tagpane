import Foundation
import NIOConcurrencyHelpers
import NIOCore
import NIOEmbedded
import NIOHTTP1
import NIOWebSocket
@testable import MonitorNet

let testHost = "192.168.1.33"
let testPort = 8443
let testIdentity = ServerIdentity(publicHost: testHost, port: testPort)
var testHostHeader: String { "\(testHost):\(testPort)" }
var testOrigin: String { "https://\(testHost):\(testPort)" }

/// Diretório Resources/receiver do repositório (a partir deste arquivo).
let receiverDirectory: URL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/receiver", isDirectory: true)

func testRoutes() -> RouteTable {
    RouteTable(assets: [
        "/": Asset(contentType: "text/html; charset=utf-8", body: Array("<html>ok</html>".utf8)),
        "/js/main.js": Asset(contentType: "application/javascript; charset=utf-8", body: Array("var a=1;".utf8)),
        "/js/connection.js": Asset(contentType: "application/javascript; charset=utf-8", body: Array("var b=1;".utf8)),
        "/js/storage.js": Asset(contentType: "application/javascript; charset=utf-8", body: Array("var c=1;".utf8)),
        "/css/style.css": Asset(contentType: "text/css; charset=utf-8", body: Array("a{}".utf8)),
        "/css/tokens.css": Asset(contentType: "text/css; charset=utf-8", body: Array(":root{}".utf8)),
        "/icons/apple-touch-icon-152.png": Asset(contentType: "image/png", body: [0x89, 0x50, 0x4E, 0x47]),
    ])
}

/// Captura o que o handler de texto recebeu.
final class Received: Sendable {
    private let box = NIOLockedValueBox<[String]>([])
    var texts: [String] { box.withLockedValue { $0 } }
    func add(_ s: String) { box.withLockedValue { $0.append(s) } }
}

struct Harness {
    let channel: EmbeddedChannel
    let gate: SlotGate
    let received: Received

    var loop: EmbeddedEventLoop { channel.embeddedEventLoop }

    init(
        limits: ServerLimits = .default, unauthMax: Int? = nil, markHelloOnText: Bool = false,
        remoteIP: String = "192.168.1.50", perIP: KeyedSlotGate? = nil, gate sharedGate: SlotGate? = nil,
        onOpen: @escaping SignalOpenHandler = { _ in }, onClose: @escaping SignalCloseHandler = { _ in }
    ) throws {
        let gate = sharedGate ?? SlotGate(max: unauthMax ?? limits.maxUnauthSockets)
        let received = Received()
        let env = PipelineEnvironment(
            routes: testRoutes(), identity: testIdentity, limits: limits, unauthGate: gate,
            onText: { text, conn in
                received.add(text)
                if markHelloOnText { conn.markHello() }
            },
            onOpen: onOpen, onClose: onClose,
            unauthPerIP: perIP ?? KeyedSlotGate(maxPerKey: limits.maxUnauthSocketsPerIP))
        let ch = EmbeddedChannel()
        try ch.pipeline.syncOperations.configureMonitorPipeline(environment: env)
        try ch.connect(to: SocketAddress(ipAddress: remoteIP, port: 50000)).wait()
        self.channel = ch
        self.gate = gate
        self.received = received
    }

    func send(_ s: String) throws { try send(bytes: Array(s.utf8)) }
    func send(bytes: [UInt8]) throws {
        var buf = channel.allocator.buffer(capacity: bytes.count)
        buf.writeBytes(bytes)
        try channel.writeInbound(buf)
        loop.run()
    }

    /// Todo o outbound acumulado.
    func outboundBytes() throws -> [UInt8] {
        var out: [UInt8] = []
        while let b = try channel.readOutbound(as: ByteBuffer.self) { out += b.readableBytesView }
        return out
    }
    func outboundText() throws -> String { String(decoding: try outboundBytes(), as: UTF8.self) }
    func advance(_ t: TimeAmount) { loop.advanceTime(by: t) }
}

func request(
    _ method: String = "GET", _ path: String = "/", host: String? = testHostHeader,
    extra: [String] = [], body: String = ""
) -> String {
    var lines = ["\(method) \(path) HTTP/1.1"]
    if let host { lines.append("Host: \(host)") }
    lines += extra
    if !body.isEmpty { lines.append("Content-Length: \(body.utf8.count)") }
    return lines.joined(separator: "\r\n") + "\r\n\r\n" + body
}

func upgradeRequest(
    path: String = "/signal", host: String? = testHostHeader, origin: String? = testOrigin
) -> String {
    var extra = ["Upgrade: websocket", "Connection: Upgrade",
                 "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==", "Sec-WebSocket-Version: 13"]
    if let origin { extra.append("Origin: \(origin)") }
    return request("GET", path, host: host, extra: extra)
}

struct ParsedResponse {
    let status: Int
    let headers: [String: String]   // chaves em minúsculas
    let body: String
    init?(_ raw: String) {
        let parts = raw.components(separatedBy: "\r\n\r\n")
        guard let head = parts.first else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2, let code = Int(first[1]) else { return nil }
        status = code
        var h: [String: String] = [:]
        for l in lines.dropFirst() {
            guard let i = l.firstIndex(of: ":") else { continue }
            h[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        headers = h
        body = parts.dropFirst().joined(separator: "\r\n\r\n")
    }
}

// MARK: WebSocket (cliente falso)

/// Frame de cliente (mascarado) serializado pelo próprio encoder do NIO.
func clientFrame(_ opcode: WebSocketOpcode, payload: [UInt8], fin: Bool = true) throws -> [UInt8] {
    let enc = EmbeddedChannel(handler: WebSocketFrameEncoder())
    var data = enc.allocator.buffer(capacity: payload.count)
    data.writeBytes(payload)
    let f = WebSocketFrame(fin: fin, opcode: opcode, maskKey: WebSocketMaskingKey([1, 2, 3, 4]), data: data)
    try enc.writeOutbound(f)
    var out: [UInt8] = []
    while let b = try enc.readOutbound(as: ByteBuffer.self) { out += b.readableBytesView }
    return out
}

struct ServerFrame: Equatable {
    let opcode: UInt8
    let payload: [UInt8]
    var closeCode: UInt16? { payload.count >= 2 ? UInt16(payload[0]) << 8 | UInt16(payload[1]) : nil }
}

/// Lê frames do servidor (sem máscara).
func parseServerFrames(_ bytes: [UInt8]) -> [ServerFrame] {
    var i = 0
    var out: [ServerFrame] = []
    while i + 2 <= bytes.count {
        let op = bytes[i] & 0x0F
        var len = Int(bytes[i + 1] & 0x7F)
        i += 2
        if len == 126 {
            guard i + 2 <= bytes.count else { break }
            len = Int(bytes[i]) << 8 | Int(bytes[i + 1])
            i += 2
        }
        guard i + len <= bytes.count else { break }
        out.append(ServerFrame(opcode: op, payload: Array(bytes[i..<i + len])))
        i += len
    }
    return out
}

/// Faz o upgrade e descarta a resposta 101.
func openWebSocket(_ h: Harness) throws {
    try h.send(upgradeRequest())
    let text = try h.outboundText()
    precondition(text.hasPrefix("HTTP/1.1 101"), "upgrade falhou: \(text)")
}
