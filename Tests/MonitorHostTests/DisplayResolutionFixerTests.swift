import Foundation
import MonitorCore
import Testing
@testable import MonitorHost

private final class FakeSwitcher: DisplayModeSwitching, @unchecked Sendable {
    var modes: [DisplayMode]
    var applied: [(DisplayMode, UInt32)] = []
    var failure: DisplayFixError?
    init(modes: [DisplayMode]) { self.modes = modes }
    func availableModes(displayID: UInt32) -> [DisplayMode] { modes }
    func apply(_ mode: DisplayMode, displayID: UInt32) throws {
        if let failure { throw failure }
        applied.append((mode, displayID))
    }
}

@Suite struct DisplayResolutionFixerTests {
    let hiDPI = DisplayMode(id: 1, width: 1920, height: 1080, pixelWidth: 3840, pixelHeight: 2160, refreshRate: 60)
    let target = DisplayMode(id: 9, width: 1024, height: 768, pixelWidth: 1024, pixelHeight: 768, refreshRate: 60)

    @Test func appliesTheExactModeToTheDisplay() throws {
        let s = FakeSwitcher(modes: [hiDPI, target])
        try DisplayResolutionFixer.fix(displayID: 7, using: s)
        #expect(s.applied.count == 1 && s.applied[0].0 == target && s.applied[0].1 == 7)
    }

    @Test func noSuitableModeAppliesNothing() {
        let s = FakeSwitcher(modes: [hiDPI])
        #expect(throws: DisplayFixError.noSuitableMode) { try DisplayResolutionFixer.fix(displayID: 7, using: s) }
        #expect(s.applied.isEmpty)
    }

    @Test func fixesTheMonitorThatIsStillTheCorrectableOne() throws {
        let s = FakeSwitcher(modes: [target])
        let status = MonitorStatus.wrongResolution(displayID: 7, pixelWidth: 3840, pixelHeight: 2160)
        #expect(try DisplayResolutionFixer.fix(displayID: 7, ifStillCorrectable: status, using: s))
        #expect(s.applied.count == 1 && s.applied[0].1 == 7)
    }

    @Test(arguments: [
        MonitorStatus.wrongResolution(displayID: 8, pixelWidth: 3840, pixelHeight: 2160), .missing, .ready,
    ])
    func staleMenuDisplayIDChangesNothing(status: MonitorStatus) throws {
        let s = FakeSwitcher(modes: [target])
        #expect(try !DisplayResolutionFixer.fix(displayID: 7, ifStillCorrectable: status, using: s))
        #expect(s.applied.isEmpty)
    }

    @Test func configurationErrorPropagates() {
        let s = FakeSwitcher(modes: [target])
        s.failure = .configurationFailed(1001)
        #expect(throws: DisplayFixError.configurationFailed(1001)) { try DisplayResolutionFixer.fix(displayID: 7, using: s) }
    }
}
