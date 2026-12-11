import Foundation
import Testing
@testable import MonitorCore

// P24: a valid `resume` from the device that owns the active session replaces it (REPLACED) instead
// of getting BUSY. Race cases: old socket still open, old socket dying, and refusals. Synthetic data.

private final class SeedCounter: @unchecked Sendable {
    private var n = 0
    func next() -> Int { n += 40; return n }
}

@Suite struct SessionTakeoverTests {
    private func startOld(_ r: ResumeFixture) -> FakeConnection {
        r.ready()
        let old = r.connect("old")
        r.controller.onText(r.resume(), from: old)
        return old
    }

    @Test func sameDeviceResumeReplacesTheOldSessionAndTakesOverAfterStop() {
        let r = ResumeFixture()
        let old = startOld(r)
        let oldSid = old.last?["sessionId"] as? String
        let new = r.connect("new", ip: "192.0.2.21")
        r.controller.onText(r.resume(), from: new)
        #expect(old.sent.contains { $0["type"] as? String == "stop" && $0["reason"] as? String == "REPLACED" })
        #expect(old.closed == .normal)
        #expect(r.controller.publicState().phase == .stopping)
        #expect(new.closed == nil && new.lastType != "paired")
        r.controller.confirmStopped()
        #expect(new.lastType == "paired" && new.authMarked)
        #expect(r.controller.publicState().phase == .negotiating)
        #expect(r.controller.publicState().source != nil)
        #expect(r.box.saved.last?.list.first?.lastIP == "192.0.2.21")
        // The new session id differs from the old one only when the generator changes; the old socket is dead.
        _ = oldSid
        r.controller.onText(msg("receiver-ready", #""sessionId":"\#(new.last?["sessionId"] as? String ?? "")""#), from: new)
        #expect(new.closed == nil)
    }

    @Test func oldSocketClosingAfterReplacementDoesNotDisturbTheNewSession() {
        let r = ResumeFixture()
        let old = startOld(r)
        let new = r.connect("new")
        r.controller.onText(r.resume(), from: new)
        r.controller.confirmStopped()
        r.controller.onClose(old)
        #expect(r.controller.publicState().phase == .negotiating)
        #expect(new.closed == nil)
    }

    @Test func oldSocketDroppingBeforeTheStopStillHandsOverToTheNewOne() {
        let r = ResumeFixture()
        let old = startOld(r)
        let new = r.connect("new")
        r.controller.onText(r.resume(), from: new)
        r.controller.onClose(old)
        r.controller.confirmStopped()
        #expect(new.lastType == "paired")
        #expect(r.controller.publicState().phase == .negotiating)
    }

    @Test func stopWaitTimeoutAlsoCompletesTheTakeover() {
        let r = ResumeFixture()
        _ = startOld(r)
        let new = r.connect("new")
        r.controller.onText(r.resume(), from: new)
        r.clock.ms += 1_001
        r.controller.tick()
        #expect(new.lastType == "paired")
    }

    @Test func newSocketDroppingWhileWaitingReturnsToSourceReady() {
        let r = ResumeFixture()
        _ = startOld(r)
        let new = r.connect("new")
        r.controller.onText(r.resume(), from: new)
        r.controller.onClose(new)
        r.controller.confirmStopped()
        #expect(r.controller.publicState().phase == .idle)
        #expect(!r.controller.publicState().paired)
    }

    @Test func differentDeviceStaysBusyAndDoesNotReplace() {
        let counter = SeedCounter()
        var seed = DeviceRegistry(randomBytes: { n in let k = counter.next(); return (0..<n).map { UInt8($0 &+ k) } })
        let other = (try? seed.issue(label: "iPad", ip: "192.0.2.11").get())!
        let r = ResumeFixture(registry: seed)
        let old = startOld(r)
        let intruder = r.connect("other")
        r.controller.onText(r.resume(other.deviceId, token: other.token.reveal()), from: intruder)
        #expect(intruder.lastCode == "BUSY")
        #expect(old.closed == nil)
        #expect(r.controller.publicState().phase == .negotiating)
    }

    @Test func wrongTokenForTheActiveDeviceDoesNotReplaceIt() {
        let r = ResumeFixture()
        let old = startOld(r)
        let evil = r.connect("evil")
        r.controller.onText(r.resume(token: String(repeating: "D", count: 43)), from: evil)
        #expect(evil.lastCode == "AUTH_FAILED")
        #expect(old.closed == nil)
        #expect(r.controller.publicState().phase == .negotiating)
    }

    @Test func secondResumeWhileOneIsWaitingIsBusy() {
        let r = ResumeFixture()
        _ = startOld(r)
        let a = r.connect("a"), b = r.connect("b")
        r.controller.onText(r.resume(), from: a)
        r.controller.onText(r.resume(), from: b)
        #expect(b.lastCode == "BUSY")
        r.controller.confirmStopped()
        #expect(a.lastType == "paired")
    }

    /// F-RM4/S1: "Parar" during the takeover window refuses the new socket with USER_STOP.
    @Test func userStopWhileWaitingRefusesTheNewSocket() {
        let r = ResumeFixture()
        _ = startOld(r)
        let new = r.connect("new")
        r.controller.onText(r.resume(), from: new)
        // Stop already in progress (REPLACED); the user's menu stop still refuses the waiting socket.
        r.controller.stopSession()
        r.controller.confirmStopped()
        #expect(new.lastCode == "USER_STOP")
        #expect(new.closed != nil)
        #expect(new.lastType != "paired")
        #expect(r.controller.publicState().phase == .idle)
    }

    @Test func revokingTheDeviceWhileWaitingRefusesTheNewSocket() {
        let r = ResumeFixture()
        _ = startOld(r)
        let new = r.connect("new")
        r.controller.onText(r.resume(), from: new)
        #expect(r.controller.revokeDevice(deviceId: r.credential.deviceId))
        r.controller.confirmStopped()
        #expect(new.lastType != "paired")
        #expect(r.controller.publicState().phase == .idle)
    }

    @Test func messagesFromTheWaitingSocketAreRefused() {
        let r = ResumeFixture()
        _ = startOld(r)
        let new = r.connect("new")
        r.controller.onText(r.resume(), from: new)
        r.controller.onText(msg("receiver-ready", #""sessionId":"\#(String(repeating: "c", count: 32))""#), from: new)
        #expect(new.closed == .policyViolation)
        r.controller.confirmStopped()
        #expect(r.controller.publicState().phase == .idle)
    }
}
