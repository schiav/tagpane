import Foundation
import Testing

/// R-M7 guard for P66: the TCC / SMAppService lookups may only be reached through `LiveSystemStateGateway`
/// (behind `SystemStateCache`) in the menu-bar app target, so the 0.25 s tick can never query them directly.
@Suite("RM7: no direct permission queries in the app target")
struct RM7NoPermissionPollingTests {
    private static var tagpaneDir: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/Tagpane")
    }

    @Test func screenPermissionAndLoginStatusAreReadOnlyInsideTheGateway() throws {
        let files = try FileManager.default.contentsOfDirectory(at: Self.tagpaneDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(!files.isEmpty)
        var offenders: [String] = []
        for f in files {
            let text = try String(contentsOf: f, encoding: .utf8)
            for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let l = line.trimmingCharacters(in: .whitespaces)
                if l.hasPrefix("//") { continue }
                // PreferencesModel.swift holds the gateway and the (now unused) `currentPermission()` helper.
                let hitsTCC = l.contains("CGPreflightScreenCaptureAccess()") && f.lastPathComponent != "PreferencesModel.swift"
                let hitsLogin = l.contains("loginController.state") || l.contains("SystemLoginItemService().status")
                let hitsStatic = l.contains("PreferencesModel.currentPermission()")
                // The gateway lines are the only allowed ones.
                let inGateway = l.contains("func screenPermission()") || l.contains("func loginState()")
                if (hitsTCC || hitsLogin || hitsStatic) && !inGateway {
                    offenders.append("\(f.lastPathComponent):\(i + 1)")
                }
            }
        }
        #expect(offenders.isEmpty, "direct permission query outside the gateway: \(offenders)")
    }
}
