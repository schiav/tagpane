import Foundation
import Testing
@testable import MonitorCore

// Pending pairing lifecycle, client message parsing and pairing log (spike findings turned into tests). Cada teste descreve o comportamento ESPERADO;
// os que falham hoje trazem o ID do achado no nome (RC-I1...) e ficam vermelhos até a correção.

@Suite struct PendingPairingLifecycleTests {
    /// RC-I1: o PIN expira por relógio (300 s), mas o controlador só avisa a UI quando algo muda.
    /// `publicState()` já esconde o PIN vencido, porém ninguém empurra esse estado: o menu continua
    /// mostrando um PIN morto até a próxima mudança. No G-S1, o operador abre o menu minutos depois
    /// de o app subir e digita no iPad um PIN que o host já recusa (AUTH_FAILED).
    @Test func RC_I1_expiredPinIsPushedToTheUI() {
        let f = SessionFixture(); f.ready()
        #expect(f.changes.states.last?.pin != nil)             // base: o PIN foi publicado
        f.clock.advance(300_001)
        #expect(f.controller.publicState().pin == nil)         // o snapshot sabe que expirou…
        f.controller.tick()                                     // …e o relógio da UI (250 ms) roda
        #expect(f.changes.states.last?.pin == nil, "a UI nunca é avisada de que o PIN expirou")
    }

    /// RC-I2: pedido pendente cujo socket já foi fechado pelo host (mensagem inválida → error + 1008)
    /// continua "pendente" no Pairing até o `onClose` chegar. Nessa janela, Aprovar tem sucesso:
    /// o host envia `paired` depois do `error`/close e vai a NEGOTIATING com uma sessão morta.
    @Test func RC_I2_approveIsRefusedWhenPendingSocketIsAlreadyClosing() {
        let f = SessionFixture(); f.ready()
        let a = FakeConnection("a")          // sem onClose: o transporte ainda não avisou o fechamento
        f.controller.onOpen(a)
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        #expect(a.lastType == "pair-pending")
        f.controller.onText("{", from: a)    // lixo no estado pending → error BAD_MESSAGE + close 1008
        #expect(a.closed == .policyViolation)
        let before = a.sent.count
        let r = f.controller.approve()       // clique em Aprovar na janela
        let sentPaired = a.sent.dropFirst(before).contains { ($0["type"] as? String) == "paired" }
        #expect(!sentPaired, "paired enviado a um socket que o host já mandou fechar")
        if case .success = r { Issue.record("approve() devolveu sucesso para um pedido cujo socket já está fechando") }
        #expect(f.controller.publicState().phase != .negotiating)
    }

    /// RC-I2 (variante): Recusar na mesma janela.
    @Test func RC_I2_rejectOnClosingPendingDoesNotSendSecondError() {
        let f = SessionFixture(); f.ready()
        let a = FakeConnection("a")
        f.controller.onOpen(a)
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        f.controller.onText("{", from: a)
        let errors = a.sent.filter { ($0["type"] as? String) == "error" }.count
        #expect(errors == 1)
        _ = f.controller.reject()
        #expect(a.sent.filter { ($0["type"] as? String) == "error" }.count == 1)
    }

    /// Estresse: a UI (approve/stop do menu) e o event loop (onClose) disputam o controlador. O último
    /// estado entregue ao `onChange` tem de ser o estado final. Hoje o snapshot é lido DEPOIS de soltar
    /// o lock e entregue sem ordenação, então um snapshot velho pode ser entregue por último.
    @Test func RC_S1_lastDeliveredStateEqualsFinalState() async {
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var last: SessionPublicState?
            func set(_ s: SessionPublicState) { lock.lock(); last = s; lock.unlock() }
            func get() -> SessionPublicState? { lock.lock(); defer { lock.unlock() }; return last }
        }
        var stale = 0
        let iterations = 3_000
        for i in 0..<iterations {
            let box = Box()
            let pairing = Pairing(randomPIN: { 123_456 }, randomSessionID: { String(repeating: "c", count: 32) })
            let c = SessionController(pairing: pairing, onChange: { box.set($0) })
            _ = c.sourceReady(SessionSource(kind: "t", width: 1, height: 1))
            let a = FakeConnection("a\(i)")
            c.onOpen(a)
            c.onText(pairRequest(pin: "\"123456\""), from: a)
            await withTaskGroup(of: Void.self) { g in
                g.addTask { _ = c.approve() }
                g.addTask { c.onClose(a) }
                g.addTask { c.stopSession() }
            }
            if box.get() != c.publicState() { stale += 1 }
        }
        #expect(stale == 0, "\(stale)/\(iterations) rodadas terminaram com a UI num estado velho")
    }
}

/// Paridade de parse com a POC (`JSON.parse` do Node). Sonda: o que o JS aceita, o Swift tem de aceitar.
@Suite struct ClientMessageParsingTests {
    private let sid = String(repeating: "a", count: 32)

    @Test func nestedArrayBombIsRejectedWithoutCrash() {
        let bomb = String(repeating: "[", count: 60_000) + String(repeating: "]", count: 60_000)
        let raw = "{\"v\":1,\"type\":\"stop\",\"sessionId\":\"\(sid)\",\"reason\":\(bomb)}"
        #expect(raw.utf8.count < ProtocolLimits.maxMessageBytes)
        #expect(SignalProtocol.parse(raw) == .failure(.badMessage))
    }

    /// JS: chave duplicada vale a última. Aqui tem de ao menos ser decidido de forma estável.
    @Test func duplicateKeyUsesLastValueLikeJS() {
        let raw = "{\"v\":1,\"type\":\"stop\",\"sessionId\":\"\(sid)\",\"reason\":\"NOPE\",\"reason\":\"USER_STOP\"}"
        // RC-M1 (menor, divergência conhecida): o Swift recusa (mais estrito); o receptor real nunca emite duplicata.
        withKnownIssue("RC-M1: chave duplicada: POC aceita (vale a última), Swift recusa") {
            #expect(SignalProtocol.parse(raw) == .success(.stop(sessionId: sid, reason: .userStop)))
        }
    }

    /// JS aceita `\ud800` solto em string (vira U+D800 na string JS); o userAgent é livre.
    @Test func loneSurrogateInUserAgentLikeJS() {
        let c = caps(userAgent: "x\\ud800y")
        let r = SignalProtocol.parse(pairRequest(pin: "\"123456\"", capabilities: c))
        // RC-M1 (menor, divergência conhecida): surrogate solto no userAgent.
        withKnownIssue("RC-M1: \\ud800 solto: POC aceita, Swift recusa") {
            if case .failure = r { Issue.record("POC aceita; Swift recusou") }
        }
    }
}

/// RC-I3: o log do S07 recebe linhas de várias threads (2 event loops do NIO + main). `StartupLog.append`
/// faz `seekToEnd` + `write` sem O_APPEND e sem lock, então duas escritas simultâneas gravam no mesmo
/// offset e uma pisa na outra: linhas perdidas ou misturadas no `.local/logs/s07.jsonl`, que é a
/// evidência do gate G-S1.
@Suite struct PairingLogTests {
    @Test func RC_I3_concurrentAppendsLoseNoLine() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rc-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("s07.jsonl")
        let writers = 8, perWriter = 150
        await withTaskGroup(of: Void.self) { g in
            for w in 0..<writers {
                g.addTask {
                    // thread real por escritor (o Task do grupo pode ficar na mesma thread)
                    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                        Thread.detachNewThread {
                            for i in 0..<perWriter {
                                let line = Data("{\"w\":\(w),\"i\":\(i),\"pad\":\"\(String(repeating: "x", count: 60))\"}\n".utf8)
                                try? StartupLog.append(line: line, to: file)
                            }
                            c.resume()
                        }
                    }
                }
            }
        }
        let text = try String(contentsOf: file, encoding: .utf8)
        let valid = text.split(separator: "\n").filter {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) != nil
        }.count
        #expect(valid == writers * perWriter, "\(valid) de \(writers * perWriter) linhas íntegras")
    }
}
