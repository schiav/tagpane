import CoreMedia
import Foundation
import MonitorCore
import Testing
@testable import MonitorMedia

// R-D (Bug Hunter): provas de concorrência do MediaEngine. Capture falsa com a MESMA semântica da
// `StreamingCapture` real: `stop()` antes de `start` terminar é no-op (stream ainda é nil) e `start`
// termina ligando a captura depois (o ator da StreamingCapture reentra nos awaits).
final class RealisticCapture: MediaCapture, @unchecked Sendable {
    private let lock = NSLock()
    private var gate: CheckedContinuation<Void, Never>?
    private var startedWaiting = false
    private(set) var running = false
    private(set) var stopCalls = 0

    func start(displayID: UInt32, onFrame: @escaping @Sendable (CMSampleBuffer) -> Void) async throws {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in lock.withLock { gate = c; startedWaiting = true } }
        lock.withLock { running = true }
    }
    func stop() async { lock.withLock { stopCalls += 1; running = false } }   // no-op se ainda não ligou: `running` já é false

    var isWaiting: Bool { lock.withLock { startedWaiting } }
    func release() { let c = lock.withLock { () -> CheckedContinuation<Void, Never>? in let g = gate; gate = nil; return g }; c?.resume() }
    var isRunning: Bool { lock.withLock { running } }
}

@Suite struct EngineLifecycleRaceTests {
    func make(_ peer: FakePeer, _ cap: RealisticCapture) -> MediaEngine {
        MediaEngine(allowedCandidateAddresses: ["192.0.2.10"], statsInterval: .milliseconds(10),
                    makePeer: { _, _ in peer }, capture: cap, log: { _, _ in }, onStats: { _ in })
    }

    /// RD-I1: `stop()` chamado enquanto `start` espera a captura (o teardown do HostController.stop() faz
    /// `mediaTask.cancel()` sem aguardar, e o app encerra/qualquer outro chamador pode fazer o mesmo).
    /// Depois que o `start` cancelado termina, a captura precisa estar DESLIGADA.
    @Test func stopDuringStartWithCancelLeavesNoCaptureRunning() async throws {
        let peer = FakePeer(), cap = RealisticCapture()
        let engine = make(peer, cap)
        let start = Task { try await engine.start(displayID: 1) }
        while !cap.isWaiting { try await Task.sleep(for: .milliseconds(5)) }
        start.cancel()
        await engine.stop()          // roda no meio do `await capture.start`
        cap.release()                // a captura termina de ligar DEPOIS do stop
        _ = try? await start.value
        #expect(await !engine.isRunning)
        #expect(!cap.isRunning, "captura (SCStream) ficou ligada depois de stop + start cancelado")
    }

    /// RD-I1b: mesmo sem cancelar, o `start` não pode ressuscitar o motor depois do `stop()`.
    @Test func startFinishingAfterStopDoesNotResurrectTheEngine() async throws {
        let peer = FakePeer(), cap = RealisticCapture()
        let engine = make(peer, cap)
        let start = Task { try await engine.start(displayID: 1) }
        while !cap.isWaiting { try await Task.sleep(for: .milliseconds(5)) }
        await engine.stop()
        cap.release()
        _ = try? await start.value
        #expect(await !engine.isRunning, "motor ficou 'running' (com peer já fechado e captura ligada) depois do stop")
        #expect(!cap.isRunning)
    }
}
