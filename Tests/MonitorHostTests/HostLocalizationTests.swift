import Foundation
@testable import MonitorCore
import Testing
@testable import MonitorHost

/// English texts of the host-side presentation types (the pt-BR ones are covered by the existing suites).
@Suite struct HostLocalizationTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func windowMessagesPluralizeInEnglish() {
        #expect(WindowMoveMessage.make(.moved(1), strings: .en).message.hasPrefix("1 window was brought to the main display."))
        #expect(WindowMoveMessage.make(.moved(3), strings: .en).message.hasPrefix("3 windows were brought to the main display."))
        #expect(WindowMoveMessage.make(.failed(1), strings: .en).message.hasPrefix("Could not move 1 window."))
        #expect(WindowMoveMessage.make(.failed(2), strings: .en).message.hasPrefix("Could not move 2 windows."))
        #expect(WindowMoveMessage.make(.nothingToMove, strings: .en).message.hasSuffix("Windows in other Spaces are not moved."))
        #expect(WindowMoveMessage.make(.sourceDisplayMissing, strings: .en).title == "1024 × 768 monitor not found")
    }

    @Test func loginItemAndPreferencesInEnglish() {
        #expect(LoginItemPresentation.make(.enabled, strings: .en) == .init(title: "Open at login", checked: true))
        #expect(LoginItemPresentation.make(.requiresApproval, strings: .en).title == "Approve in Login Items…")
        let g = GeneralPreferences.make(login: .notRegistered, permission: .denied, monitor: .ready, strings: .en)
        #expect(g.permissionLine == "Not allowed" && g.openSettingsTitle == "Open System Settings…")
        #expect(AboutPreferences.versionLine(version: "1.0.0", build: "42", strings: .en) == "Version 1.0.0 (42)")
        #expect(AboutPreferences.versionLine(version: nil, build: nil, strings: .en) == "Development version")
    }

    @Test func firstStepsAndNetworkInEnglish() {
        let steps = FirstSteps.make(
            permission: .denied, monitor: .missing, certificateNotAfter: now.addingTimeInterval(12 * 86_400),
            address: nil, now: now, strings: .en)
        #expect(steps[0].title == "Allow Screen Recording")
        #expect(steps[1].detail == "Plug the HDMI adapter into the Mac")
        #expect(steps[2].title == "Certificate expires in 12 days")
        #expect(steps[4].detail == "Waiting for the server…")
        let n = NetworkPreferences.make(
            server: .running(host: "h.local", port: 8443, certificateNotAfter: now.addingTimeInterval(5 * 86_400 + 60)),
            interface: nil, caFileExists: true, now: now, strings: .en)
        #expect(n.certificateLine.hasPrefix("expires in 5 days · until "))
        #expect(n.networkLine == "No local network")
        let rows = DevicePreferences.rows(
            from: [DeviceRecord(deviceId: "a", label: "x", tokenHash: "h", createdAt: 0, lastSeenAt: 0, lastIP: "")],
            now: now, connectedDeviceId: "a", strings: .en)
        #expect(rows[0].lastAccess == "Connected now" && rows[0].forgetTitle == "Forget…")
    }
}
