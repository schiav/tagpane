import Foundation
import Testing
@testable import MonitorCore

// Session delivery ordering, pairing log hygiene and server error mapping (complements PendingPairingLifecycleTests).

@Suite struct SessionDeliveryTests {
    /// S1: a entrega ao `onChange` sai na ordem da mutação, também com reentrada (o `onChange`
    /// chamando o controlador, como o `monitor-serve` e o `HostController` fazem) e sem recursão.
    @Test func deliveriesAreOrderedAndReentrantCallsDoNotRecurse() {
        final class Log: @unchecked Sendable {
            let lock = NSLock()
            var phases: [SessionPhase] = []
            var depth = 0, maxDepth = 0
            func enter(_ p: SessionPhase) { lock.lock(); phases.append(p); depth += 1; maxDepth = max(maxDepth, depth); lock.unlock() }
            func leave() { lock.lock(); depth -= 1; lock.unlock() }
        }
        final class Box: @unchecked Sendable { var c: SessionController? }
        let log = Log(), box = Box()
        let c = SessionController(onChange: { s in
            log.enter(s.phase)
            if s.phase == .idle { _ = box.c?.sourceReady(SessionSource(kind: "t", width: 1, height: 1)) }
            log.leave()
        })
        box.c = c
        _ = c.sourceReady(SessionSource(kind: "t", width: 1, height: 1))
        c.stopSession()
        c.confirmStopped()
        #expect(log.phases == [.sourceReady, .stopping, .idle, .sourceReady])
        #expect(log.maxDepth == 1, "o onChange reentrante não pode ser chamado dentro do onChange")
    }

    /// B4: `pair-failed` leva o IP de origem e nunca o PIN tentado.
    @Test func pairFailedLogsSourceIPAndNeverThePin() throws {
        let f = SessionFixture(); f.ready()
        let a = f.connect("a", ip: "192.168.1.77")
        f.controller.onText(pairRequest(pin: "\"654321\""), from: a)
        let e = try #require(f.log.events.first { $0.event == "pair-failed" })
        #expect(e.details["ip"] == "192.168.1.77")
        #expect(e.code == "AUTH_FAILED")
        let line = String(decoding: e.jsonLine(), as: UTF8.self)
        #expect(!line.contains("654321") && !line.contains("123456"))
    }

    /// RC-I2: depois do `fail()` o Pairing já não tem pedido pendente.
    @Test func failOnPendingLeavesPairingWithoutPendingRequest() {
        let f = SessionFixture(); f.ready()
        let a = FakeConnection("a")
        f.controller.onOpen(a)
        f.controller.onText(pairRequest(pin: "\"123456\""), from: a)
        #expect(f.controller.publicState().pending != nil)
        f.controller.onText("{", from: a)
        #expect(f.controller.publicState().pending == nil)
    }

    /// RC-I1: o PIN que acabou de ser publicado só gera UMA mudança ao expirar (sem enxurrada a cada tick).
    @Test func expiredPinIsPushedOnlyOnce() {
        let f = SessionFixture(); f.ready()
        f.clock.advance(300_001)
        f.controller.tick()
        let n = f.changes.states.count
        f.controller.tick(); f.controller.tick()
        #expect(f.changes.states.count == n)
    }
}

@Suite struct ServerIssueMappingTests {
    @Test func invalidTLSMapsToTLSRequiredWithClearMessage() {
        let issue = ServerStartIssue.tlsInvalid("/x/tls")
        #expect(issue.code == "TLS_REQUIRED")
        #expect(issue.message(.ptBR).contains("inválidos") && issue.message(.ptBR).contains("/x/tls"))
        #expect(issue.message(.ptBR).contains("setup-tls.sh"))
    }
}
