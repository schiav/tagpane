import Foundation
import Testing
@testable import MonitorCore

/// P32: o menu é reaplicado a cada 0,25 s; só o que mudou pode ser tocado (o submenu "Aparelhos"
/// piscava porque era recriado a cada tick).
@Suite struct MenuChangesTests {
    let running = ServerStatus.running(host: "192.168.1.33", port: 8443)
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func state(pin: String? = nil, paired: Bool = false, phase: SessionPhase = .sourceReady) -> SessionPublicState {
        SessionPublicState(
            pin: pin.map { PairingPIN(digits: $0) }, pending: nil, paired: paired, phase: phase, source: nil, lastError: nil)
    }
    func device(_ id: String, _ label: String, lastSeenMs: Int) -> DeviceRecord {
        DeviceRecord(deviceId: id, label: label, tokenHash: "h", createdAt: 0, lastSeenAt: lastSeenMs, lastIP: "192.168.1.20")
    }
    func make(devices: [DeviceRecord], now: Date) -> MenuPresentation {
        MenuPresentation.make(server: running, session: state(), devices: devices, now: now)
    }
    var ms: Int { Int(t0.timeIntervalSince1970 * 1000) }

    @Test func firstApplyChangesEverything() {
        let m = make(devices: [], now: t0)
        #expect(m.changes(from: nil) == .all)
    }

    @Test func identicalPresentationChangesNothing() {
        let m = make(devices: [device("a", "iPad", lastSeenMs: ms)], now: t0)
        #expect(m.changes(from: m).isEmpty)
        // Um tick depois (mesmo minuto): o texto de "último acesso" é o mesmo.
        let later = make(devices: [device("a", "iPad", lastSeenMs: ms)], now: t0.addingTimeInterval(0.25))
        #expect(later.changes(from: m).isEmpty)
    }

    @Test func devicesRebuildOnlyWhenTheListChanges() {
        let a = make(devices: [device("a", "iPad", lastSeenMs: ms)], now: t0)
        let renamed = make(devices: [device("a", "iPad da sala", lastSeenMs: ms)], now: t0)
        let added = make(devices: [device("a", "iPad", lastSeenMs: ms), device("b", "Outro", lastSeenMs: ms)], now: t0)
        let aged = make(devices: [device("a", "iPad", lastSeenMs: ms)], now: t0.addingTimeInterval(3 * 60))
        let none = make(devices: [], now: t0)
        #expect(renamed.changes(from: a) == .devices)
        #expect(added.changes(from: a) == .devices)
        #expect(aged.changes(from: a) == .devices)   // "há 3 min" mudou
        #expect(none.changes(from: a) == .devices)
        #expect(a.changes(from: none) == .devices)
    }

    @Test func otherItemsReportOnlyTheirOwnChange() {
        let base = MenuPresentation.make(server: running, session: state(pin: "123456"), pairingRequested: true)
        let paired = MenuPresentation.make(server: running, session: state(paired: true, phase: .negotiating))
        let c = paired.changes(from: base)
        #expect(c.contains(.sessionLine) && c.contains(.pin) && c.contains(.stop))
        #expect(!c.contains(.pair))   // F-GP3b: "Parear novo iPad…" stays enabled with a session (it confirms first)
        let stopping = MenuPresentation.make(server: running, session: state(paired: true, phase: .stopping))
        #expect(stopping.changes(from: paired).contains(.pair))
        #expect(!c.contains(.devices) && !c.contains(.serverLine) && !c.contains(.certificate))
        let stopped = MenuPresentation.make(server: .starting, session: state())
        #expect(stopped.changes(from: base).contains(.serverLine))
    }
}
