import Dispatch
import Foundation
import MonitorCore
import MonitorNet

// Executável de teste do servidor + pareamento, sem UI. Uso:
//   monitor-serve --host 192.168.1.33 --port 8443 --tls-dir <dir com server.crt e server.key> [--receiver-dir Resources/receiver]
//                 [--control-stdin]
// Com --control-stdin lê comandos linha a linha (o PIN só sai quando pedido; é harness de teste, o app
// real não tem esse canal): pin | approve | reject | renew | stop | state | quit.
// Respostas em stdout (`PIN <dígitos>`, `OK`, `ERR <CÓDIGO>`, `STATE <json>`); o log JSONL da sessão vai
// para stderr (sem PIN).

func report(_ r: Result<Void, SignalReason>) -> String {
    switch r {
    case .success: "OK"
    case .failure(let code): "ERR \(code.rawValue)"
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("monitor-serve: \(message)\n".utf8))
    exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
var options: [String: String] = [:]
while !args.isEmpty {
    let key = args.removeFirst()
    if key == "--control-stdin" { options[key] = "1"; continue }
    guard ["--host", "--port", "--tls-dir", "--receiver-dir"].contains(key), !args.isEmpty else {
        fail("uso: --host IPv4 --port N --tls-dir DIR [--receiver-dir DIR] [--control-stdin]")
    }
    options[key] = args.removeFirst()
}
guard let host = options["--host"], let portText = options["--port"], let port = Int(portText),
    let tlsDir = options["--tls-dir"]
else { fail("faltam argumentos: --host, --port, --tls-dir") }

let config: MonitorConfig
do {
    config = try MonitorConfig(
        host: host, port: port,
        certPath: (tlsDir as NSString).appendingPathComponent("server.crt"),
        keyPath: (tlsDir as NSString).appendingPathComponent("server.key"))
} catch { fail("configuração inválida: \(error)") }

let receiverDir = URL(fileURLWithPath: options["--receiver-dir"] ?? "Resources/receiver", isDirectory: true)

// Re-arma a fonte quando a sessão volta a IDLE (como o app faz); `box` fecha o ciclo controlador ↔ callback.
final class SessionBox: @unchecked Sendable { var controller: SessionController? }   // escrito uma vez, antes de qualquer conexão
let box = SessionBox()
let session = SessionController(
    log: { event in FileHandle.standardError.write(event.jsonLine()) },
    onChange: { state in
        if state.phase == .idle { _ = box.controller?.sourceReady(SessionSource(kind: "pairing-only", width: 1024, height: 768)) }
    })
box.controller = session

do {
    let server = try await MonitorServer.start(
        config: config, receiverDirectory: receiverDir,
        onText: { text, conn in session.onText(text, from: conn) },
        onOpen: { conn in session.onOpen(conn) },
        onClose: { conn in session.onClose(conn) })
    _ = session.sourceReady(SessionSource(kind: "pairing-only", width: 1024, height: 768))
    print("monitor-serve: ouvindo em https://\(config.host):\(server.port)/ (Ctrl-C encerra)")
    fflush(stdout)

    // Relógio do pareamento (aprovação, parada, PIN expirado). RC-M3: loop de Task fora do main actor
    // (um DispatchSource aqui herdaria o isolamento do top-level e chamaria código @MainActor numa fila global).
    let ticker = Task.detached { @Sendable in
        while !Task.isCancelled {
            session.tick()
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    if options["--control-stdin"] != nil {
        Thread.detachNewThread {
            while let line = readLine() {
                switch line.trimmingCharacters(in: .whitespaces) {
                case "pin":
                    if let pin = session.publicState().pin { print("PIN \(pin.reveal())") } else { print("ERR NO_PIN") }
                case "approve": print(report(session.approve()))
                case "reject": print(report(session.reject()))
                case "renew":
                    switch session.renewPin() {
                    case .success(let pin): print("PIN \(pin.reveal())")
                    case .failure(let code): print("ERR \(code.rawValue)")
                    }
                case "stop": session.stopSession(); print("OK")
                case "state":
                    let st = session.publicState()
                    print("STATE phase=\(st.phase.rawValue) paired=\(st.paired) pending=\(st.pending != nil) pin=\(st.pin != nil)")
                case "quit": Task { try? await server.stop() }
                default: print("ERR UNKNOWN_COMMAND")
                }
                fflush(stdout)
            }
        }
    }

    signal(SIGINT, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    let sources = [SIGINT, SIGTERM].map { sig -> any DispatchSourceSignal in
        let s = DispatchSource.makeSignalSource(signal: sig, queue: .global())
        s.setEventHandler { @Sendable in Task { try? await server.stop() } }
        s.resume()
        return s
    }
    try await server.waitUntilClosed()
    withExtendedLifetime(sources) {}
    ticker.cancel()
    print("monitor-serve: encerrado")
} catch {
    fail("falha ao iniciar: \(error)")
}
