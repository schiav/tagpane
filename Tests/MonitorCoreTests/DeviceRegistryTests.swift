import Foundation
import Testing
@testable import MonitorCore

// P20: remembered-device registry (pure value). Clock and randomness are injected.

private func makeRegistry(start: Int = 1_000, maxDevices: Int = 8) -> (DeviceRegistry, Clock) {
    let clock = Clock()
    clock.ms = start
    let counter = Counter()
    let registry = DeviceRegistry(
        maxDevices: maxDevices,
        now: { clock.ms },
        randomBytes: { n in
            let i = UInt8(truncatingIfNeeded: counter.next() + 1)
            return [UInt8](repeating: i, count: n)
        }
    )
    return (registry, clock)
}

@Suite struct DeviceRegistryTests {
    @Test func issueProducesIDAndTokenWithExpectedSizes() throws {
        var (reg, _) = makeRegistry()
        let cred = try reg.issue(label: "iPad · iOS 12.5.8", ip: "192.0.2.10").get()
        #expect(cred.deviceId.count == 32)
        #expect(cred.deviceId.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        // 32 bytes in base64url without padding = 43 chars.
        #expect(cred.token.reveal().count == 43)
        #expect(!cred.token.reveal().contains { "+/=".contains($0) })
        #expect(reg.list.count == 1)
    }

    @Test func storesOnlyTheHashNeverTheToken() throws {
        var (reg, _) = makeRegistry()
        let cred = try reg.issue(label: "iPad", ip: "192.0.2.10").get()
        let json = String(decoding: try JSONEncoder().encode(reg), as: UTF8.self)
        #expect(!json.contains(cred.token.reveal()))
        #expect(json.contains("tokenHash"))
    }

    @Test func tokenIsMaskedWhenPrinted() throws {
        var (reg, _) = makeRegistry()
        let cred = try reg.issue(label: "iPad", ip: "192.0.2.10").get()
        let secret = cred.token.reveal()
        #expect(!"\(cred.token)".contains(secret))
        #expect(!String(reflecting: cred.token).contains(secret))
        #expect(!"\(cred)".contains(secret))
        var dumped = ""
        dump(cred, to: &dumped)
        #expect(!dumped.contains(secret))
    }

    @Test func verifyAcceptsRightTokenAndRejectsWrong() throws {
        var (reg, _) = makeRegistry()
        let cred = try reg.issue(label: "iPad", ip: "192.0.2.10").get()
        #expect(reg.verify(deviceId: cred.deviceId, token: cred.token.reveal()).isSuccess)
        #expect(reg.verify(deviceId: cred.deviceId, token: "wrong") == .failure(.invalidToken))
        #expect(reg.verify(deviceId: cred.deviceId, token: "") == .failure(.invalidToken))
    }

    @Test func verifyUnknownDevice() {
        let (reg, _) = makeRegistry()
        #expect(reg.verify(deviceId: String(repeating: "a", count: 32), token: "x") == .failure(.unknownDevice))
    }

    @Test func tokenOfOneDeviceDoesNotOpenAnother() throws {
        var (reg, _) = makeRegistry()
        let a = try reg.issue(label: "A", ip: "192.0.2.10").get()
        let b = try reg.issue(label: "B", ip: "192.0.2.11").get()
        #expect(a.deviceId != b.deviceId)
        #expect(reg.verify(deviceId: b.deviceId, token: a.token.reveal()) == .failure(.invalidToken))
    }

    @Test func revokeRemovesAndInvalidates() throws {
        var (reg, _) = makeRegistry()
        let cred = try reg.issue(label: "iPad", ip: "192.0.2.10").get()
        let revoked = reg.revoke(deviceId: cred.deviceId)
        #expect(revoked)
        let again = reg.revoke(deviceId: cred.deviceId)
        #expect(!again)
        #expect(reg.verify(deviceId: cred.deviceId, token: cred.token.reveal()) == .failure(.unknownDevice))
        #expect(reg.list.isEmpty)
    }

    @Test func limitOfEightDevices() throws {
        var (reg, _) = makeRegistry()
        for i in 0..<8 { _ = try reg.issue(label: "d\(i)", ip: "192.0.2.\(i + 1)").get() }
        let full = reg.issue(label: "ninth", ip: "192.0.2.99") == .failure(.limitReached)
        #expect(full)
        #expect(reg.list.count == 8)
        let first = reg.list[0]
        let revoked = reg.revoke(deviceId: first.deviceId)
        #expect(revoked)
        let issued = reg.issue(label: "ninth", ip: "192.0.2.99")
        #expect(issued.isSuccess)
    }

    @Test func markSeenUpdatesLastSeenAndIP() throws {
        var (reg, clock) = makeRegistry(start: 1_000)
        let cred = try reg.issue(label: "iPad", ip: "192.0.2.10").get()
        clock.advance(500)
        let seen = reg.markSeen(deviceId: cred.deviceId, ip: "192.0.2.20")
        #expect(seen)
        let rec = try #require(reg.list.first)
        #expect(rec.createdAt == 1_000)
        #expect(rec.lastSeenAt == 1_500)
        #expect(rec.lastIP == "192.0.2.20")
        let missing = reg.markSeen(deviceId: "nope", ip: "192.0.2.20")
        #expect(!missing)
    }

    @Test func listIsOrderedByCreation() throws {
        var (reg, clock) = makeRegistry()
        _ = try reg.issue(label: "first", ip: "192.0.2.1").get()
        clock.advance(10)
        _ = try reg.issue(label: "second", ip: "192.0.2.2").get()
        #expect(reg.list.map(\.label) == ["first", "second"])
    }

    @Test func labelIsSanitized() throws {
        var (reg, _) = makeRegistry()
        _ = try reg.issue(label: "iPad\n\u{0}\u{1b}[31m" + String(repeating: "x", count: 200), ip: "192.0.2.1").get()
        let label = try #require(reg.list.first?.label)
        #expect(label.count <= DeviceRegistry.maxLabelLength)
        #expect(!label.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) })
        var (reg2, _) = makeRegistry()
        _ = try reg2.issue(label: "   ", ip: "192.0.2.1").get()
        #expect(reg2.list.first?.label == DeviceRegistry.fallbackLabel)
    }

    @Test func codableRoundTripKeepsVersionAndVerifies() throws {
        var (reg, _) = makeRegistry()
        let cred = try reg.issue(label: "iPad", ip: "192.0.2.10").get()
        let data = try JSONEncoder().encode(reg)
        let obj = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(obj["version"] as? Int == 1)
        let back = try JSONDecoder().decode(DeviceRegistry.self, from: data)
        #expect(back.list == reg.list)
        #expect(back.verify(deviceId: cred.deviceId, token: cred.token.reveal()).isSuccess)
    }

    @Test func decodeRejectsUnknownVersionAndOversizedFile() throws {
        let future = Data(#"{"version":2,"devices":[]}"#.utf8)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(DeviceRegistry.self, from: future) }
        let rec = #"{"deviceId":"a","label":"l","tokenHash":"h","createdAt":1,"lastSeenAt":1,"lastIP":"192.0.2.1"}"#
        let many = Data(#"{"version":1,"devices":[\#(Array(repeating: rec, count: 9).joined(separator: ","))]}"#.utf8)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(DeviceRegistry.self, from: many) }
    }

    @Test func systemRandomGeneratesDistinctCredentials() throws {
        var reg = DeviceRegistry()
        let a = try reg.issue(label: "a", ip: "192.0.2.1").get()
        let b = try reg.issue(label: "b", ip: "192.0.2.2").get()
        #expect(a.deviceId != b.deviceId)
        #expect(a.token.reveal() != b.token.reveal())
    }

    /// F-RM4/S3: a duplicated deviceId on load keeps the most recently seen record.
    @Test func decodeKeepsTheMostRecentOfDuplicatedDeviceIds() throws {
        func rec(_ seen: Int, _ label: String) -> String {
            #"{"deviceId":"\#(String(repeating: "a", count: 32))","label":"\#(label)","tokenHash":"\#(String(repeating: "0", count: 64))","createdAt":1,"lastSeenAt":\#(seen),"lastIP":"192.0.2.1"}"#
        }
        let json = #"{"version":1,"devices":[\#(rec(50, "newer")),\#(rec(10, "older"))]}"#
        let reg = try JSONDecoder().decode(DeviceRegistry.self, from: Data(json.utf8))
        #expect(reg.list.count == 1)
        #expect(reg.list.first?.label == "newer")
    }
}

private extension Result {
    var isSuccess: Bool { if case .success = self { return true } else { return false } }
}
