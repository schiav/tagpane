import Foundation
import Testing
@testable import MonitorCore

// Porte de tests/pairing.test.cjs da POC (A03, A04, A05, A06) com relógio e aleatoriedade injetados.

final class Clock: @unchecked Sendable {   // só teste, uma thread
    var ms = 0
    func advance(_ d: Int) { ms += d }
}

final class Counter: @unchecked Sendable {
    var i = 0
    func next() -> Int { defer { i += 1 }; return i }
}

final class PairingFixture {
    var pairing: Pairing
    let clock: Clock

    init(pins: [Int] = [123_456, 789, 999_999, 424_242]) {
        let clock = Clock()
        let index = Counter()
        self.clock = clock
        self.pairing = Pairing(
            now: { clock.ms },
            randomPIN: { pins[index.next() % pins.count] },
            randomSessionID: { "0123456789abcdef0123456789abcdef" })
    }


    func pin() -> String { pairing.generatePin().reveal() }

    // O #expect captura subexpressões como valores; chamadas mutating precisam passar por métodos de classe.
    func submit(socketID: String, ip: String, candidate: String) -> Result<Void, SignalReason> {
        pairing.submit(socketID: socketID, ip: ip, candidate: candidate)
    }
    func approve(socketID: String) -> Result<String, SignalReason> { pairing.approve(socketID: socketID) }
    func reject(socketID: String) -> Result<Void, SignalReason> { pairing.reject(socketID: socketID) }
    func renewPin() -> Result<PairingPIN, SignalReason> { pairing.renewPin() }
    @discardableResult func tick() -> Bool { pairing.tick() }
    func endSession(_ id: String?) { pairing.endSession(id) }
}

func failure<T>(_ r: Result<T, SignalReason>) -> SignalReason? {
    if case .failure(let c) = r { return c }
    return nil
}

@Suite struct PairingTests {
    @Test func pinHasSixDigitsWithLeadingZeros() {
        let f = PairingFixture(pins: [789])
        let pin = f.pin()
        #expect(pin == "000789")
    }

    @Test func productionGeneratorProducesSixDigitsAndVaries() {
        var p = Pairing(now: { 0 })
        var seen = Set<String>()
        for _ in 0..<50 {
            let pin = p.generatePin().reveal()
            #expect(pin.count == 6 && pin.allSatisfy(\.isASCII) && pin.allSatisfy(\.isNumber))
            seen.insert(pin)
        }
        #expect(seen.count > 40, "um gerador criptográfico não repete tanto em 50 sorteios")
    }

    @Test func a03_wrongPinIsAuthFailedWithoutPending() {
        let f = PairingFixture(); _ = f.pin()
        #expect(failure(f.submit(socketID: "A", ip: "192.168.0.10", candidate: "111111")) == .authFailed)
        #expect(f.pairing.state.pending == nil)
    }

    @Test func a03_pinExpiresAfterTTL() {
        let f = PairingFixture(); let pin = f.pin()
        f.clock.advance(PairingSettings.default.pinTTLms)
        #expect(failure(f.submit(socketID: "A", ip: "192.168.0.10", candidate: pin)) == .authFailed)
    }

    @Test func a03_consumedPinDoesNotWorkAgain() throws {
        let f = PairingFixture(); let pin = f.pin()
        _ = try f.submit(socketID: "A", ip: "192.168.0.10", candidate: pin).get()
        let sessionID = try f.approve(socketID: "A").get()
        // R-C B5: a consumed PIN proves nothing, so an active session is not revealed as BUSY.
        #expect(failure(f.submit(socketID: "B", ip: "192.168.0.11", candidate: pin)) == .authFailed)
        f.endSession(sessionID)
        #expect(failure(f.submit(socketID: "B", ip: "192.168.0.11", candidate: pin)) == .authFailed)
    }

    @Test func a03_fiveWrongPinsFromSameIPBlockFor60sAndInvalidateThePin() {
        let f = PairingFixture(); let pin = f.pin()
        var last: SignalReason?
        for i in 0..<5 { last = failure(f.submit(socketID: "s\(i)", ip: "192.168.0.10", candidate: "111111")) }
        #expect(last == .rateLimited)
        #expect(failure(f.submit(socketID: "X", ip: "192.168.0.99", candidate: pin)) == .rateLimited)
        f.clock.advance(59_999)
        #expect(failure(f.submit(socketID: "Y", ip: "192.168.0.99", candidate: pin)) == .rateLimited)
        f.clock.advance(1)
        #expect(failure(f.submit(socketID: "Z", ip: "192.168.0.99", candidate: pin)) == .authFailed, "PIN invalidado: exige novo PIN")
    }

    @Test func a03_tenGlobalFailuresBlockEvenWithDifferentIPs() {
        let f = PairingFixture(); _ = f.pin()
        var last: SignalReason?
        for i in 0..<10 { last = failure(f.submit(socketID: "s\(i)", ip: "192.168.0.\(20 + i)", candidate: "111111")) }
        #expect(last == .rateLimited)
    }

    @Test func a04_correctPinGivesPendingNotSession() throws {
        let f = PairingFixture(); let pin = f.pin()
        try f.submit(socketID: "A", ip: "192.168.0.10", candidate: pin).get()
        #expect(f.pairing.state.pending?.socketID == "A")
        #expect(f.pairing.state.sessionID == nil)
    }

    @Test func a04_localRejectFreesSlotAndRequiresNewPin() throws {
        let f = PairingFixture(); let pin = f.pin()
        try f.submit(socketID: "A", ip: "192.168.0.10", candidate: pin).get()
        try f.reject(socketID: "A").get()
        #expect(f.pairing.state.pending == nil)
        #expect(failure(f.submit(socketID: "B", ip: "192.168.0.11", candidate: pin)) == .authFailed)
    }

    @Test func a04_approvalTimeoutAt60sFreesSlot() throws {
        let f = PairingFixture(); let pin = f.pin()
        try f.submit(socketID: "A", ip: "192.168.0.10", candidate: pin).get()
        f.clock.advance(PairingSettings.default.approvalTimeoutMs - 1)
        #expect(!f.tick())
        #expect(f.pairing.state.pending != nil)
        f.clock.advance(1)
        #expect(f.tick())
        #expect(f.pairing.state.pending == nil && f.pairing.state.sessionID == nil)
    }

    @Test func a04_renewPinInvalidatesPreviousAndOnlyWithoutPending() throws {
        let f = PairingFixture(pins: [111_111, 222_222])
        let first = f.pin()
        try f.submit(socketID: "A", ip: "192.168.0.10", candidate: first).get()
        #expect(failure(f.renewPin()) == .busy)
        try f.reject(socketID: "A").get()
        let second = try f.renewPin().get().reveal()
        #expect(second != first)
        #expect(failure(f.submit(socketID: "B", ip: "192.168.0.11", candidate: first)) == .authFailed)
    }

    @Test func a05_secondClientWithCorrectPinGetsBusyAndFirstKeepsApproval() throws {
        let f = PairingFixture(); let pin = f.pin()
        try f.submit(socketID: "A", ip: "192.168.0.10", candidate: pin).get()
        #expect(failure(f.submit(socketID: "B", ip: "192.168.0.11", candidate: pin)) == .busy)
        #expect(f.pairing.state.pending?.socketID == "A")
        #expect((try? f.approve(socketID: "A").get()) != nil)
    }

    @Test func a06_sessionIDOfAnotherSocketAuthenticatesNobody() throws {
        let f = PairingFixture(); let pin = f.pin()
        try f.submit(socketID: "A", ip: "192.168.0.10", candidate: pin).get()
        let sessionID = try f.approve(socketID: "A").get()
        #expect(sessionID.count == 32 && sessionID.allSatisfy { "0123456789abcdef".contains($0) })
        #expect(failure(f.pairing.validateSession(socketID: "A", sessionID: sessionID)) == nil)
        #expect(failure(f.pairing.validateSession(socketID: "B", sessionID: sessionID)) == .authFailed)
        #expect(failure(f.pairing.validateSession(socketID: "A", sessionID: String(repeating: "0", count: 32))) == .authFailed)
    }

    @Test func a06_sessionIDIsNotReusableAfterStop() throws {
        let f = PairingFixture(); let pin = f.pin()
        try f.submit(socketID: "A", ip: "192.168.0.10", candidate: pin).get()
        let sessionID = try f.approve(socketID: "A").get()
        f.endSession(sessionID)
        #expect(failure(f.pairing.validateSession(socketID: "A", sessionID: sessionID)) == .authFailed)
    }

    @Test func approveOrRejectOfAnotherSocketFails() throws {
        let f = PairingFixture(); let pin = f.pin()
        try f.submit(socketID: "A", ip: "192.168.0.10", candidate: pin).get()
        #expect(failure(f.approve(socketID: "B")) == .authFailed)
        #expect(failure(f.reject(socketID: "B")) == .authFailed)
        #expect(f.pairing.state.pending?.socketID == "A")
    }

    @Test func approveWithoutPendingFails() {
        let f = PairingFixture(); _ = f.pin()
        #expect(failure(f.approve(socketID: "A")) == .authFailed)
    }
}

@Suite struct PairingSecretHandlingTests {
    @Test func pinNeverAppearsInDescriptionsOrDumps() {
        var p = Pairing(now: { 0 }, randomPIN: { 424_242 })
        let pin = p.generatePin()
        for text in ["\(pin)", String(describing: pin), String(reflecting: pin), "\(p.state)", String(reflecting: p.state)] {
            #expect(!text.contains("424242"), "\(text)")
        }
        var dumped = ""
        dump(pin, to: &dumped)
        dump(p.state, to: &dumped)
        #expect(!dumped.contains("424242"))
        #expect(pin.reveal() == "424242")
    }

    @Test func constantTimeEqualityIsCorrect() {
        #expect(constantTimeEqual("123456", "123456"))
        #expect(!constantTimeEqual("123456", "123457"))
        #expect(!constantTimeEqual("123456", "12345"))
        #expect(!constantTimeEqual("", "1"))
        #expect(constantTimeEqual("", ""))
        #expect(!constantTimeEqual("123456", "123456 "))
    }

    @Test func pinEqualityUsesTheConstantTimeComparison() {
        #expect(PairingPIN(digits: "123456") == PairingPIN(digits: "123456"))
        #expect(PairingPIN(digits: "123456") != PairingPIN(digits: "654321"))
    }
}

// P30: the PIN clock must keep counting through sleep (ContinuousClock), unlike uptimeNanoseconds.
@Suite struct PairingContinuousClockTests {
    @Test func convertsContinuousClockDurationsToMilliseconds() {
        let origin = ContinuousClock.now
        #expect(Pairing.continuousMs(origin: origin, now: origin) == 0)
        #expect(Pairing.continuousMs(origin: origin, now: origin.advanced(by: .seconds(300))) == 300_000)
        #expect(Pairing.continuousMs(origin: origin, now: origin.advanced(by: .milliseconds(1500))) == 1500)
    }

    @Test func defaultClockIsMonotonic() {
        let a = Pairing.monotonicMs(), b = Pairing.monotonicMs()
        #expect(b >= a && a >= 0)
    }
}
