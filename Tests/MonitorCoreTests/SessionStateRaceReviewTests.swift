import Foundation
import Testing
@testable import MonitorCore

// R-M4a (bug-hunter): state/race probes for P20–P24. Synthetic data only.

private final class OrderedHookLog: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    private var _saved: [DeviceRegistry] = []
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    var saved: [DeviceRegistry] { lock.lock(); defer { lock.unlock() }; return _saved }
    /// The first invocation parks (a slow disk write); later ones return at once.
    func hook(_ r: DeviceRegistry) {
        lock.lock(); calls += 1; let mine = calls; lock.unlock()
        if mine == 1 { entered.signal(); release.wait() }
        lock.lock(); _saved.append(r); lock.unlock()
    }
}

@Suite struct SessionStateRaceReviewTests {
    /// B1: `devicesHook` runs after the lock is released and is not serialized, so a slow hook for an
    /// older snapshot can land after a newer one. Here: the credential's snapshot (device present)
    /// is written AFTER the revoke snapshot (device absent) → the persisted file resurrects a device
    /// the user already forgot.
    @Test func persistedRegistryNeverGoesBackInTimeAfterRevoke() throws {
        let log = OrderedHookLog()
        let clock = Clock()
        let c = SessionController(
            pairing: Pairing(now: { clock.ms }, randomPIN: { 123_456 }), now: { clock.ms },
            onDevicesChanged: { log.hook($0) })
        _ = c.sourceReady(SessionFixture.source)
        let conn = FakeConnection("a", ip: "192.0.2.30"); c.onOpen(conn)
        c.onText(msg("pair-request", #""pin":"123456","capabilities":\#(caps()),"remember":true"#), from: conn)

        let t = Thread { _ = c.approve() }
        t.start()
        #expect(log.entered.wait(timeout: .now() + 5) == .success)  // approve: state mutated, hook parked
        let id = try #require(c.deviceList().first?.deviceId)
        #expect(c.revokeDevice(deviceId: id))  // newer snapshot (empty) saved first
        log.release.signal()
        while !t.isFinished { usleep(1000) }

        // Whatever was written last must be the final state: no device.
        #expect(log.saved.last?.list.isEmpty == true)
    }

    /// I1: revoke while a takeover `resume` is parked. The waiting socket must be told why
    /// (DEVICE_REVOKED) and closed; today it is silently left open in state `new`.
    @Test func revokingWhileResumeIsParkedTellsTheWaitingSocket() {
        let r = ResumeFixture()
        r.ready()
        let old = r.connect("old")
        r.controller.onText(r.resume(), from: old)
        let new = r.connect("new")
        r.controller.onText(r.resume(), from: new)
        #expect(r.controller.revokeDevice(deviceId: r.credential.deviceId))
        r.controller.confirmStopped()
        #expect(new.lastCode == "DEVICE_REVOKED")
        #expect(new.closed != nil)
    }
}
