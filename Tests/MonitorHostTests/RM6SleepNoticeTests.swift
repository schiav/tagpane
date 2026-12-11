import Foundation
import Testing
import MonitorCore
@testable import MonitorHost

// R-M6 I1: sleep is not an iPad drop. The pure rule is covered in MonitorCoreTests (sleepResetsAPendingDrop);
// the wiring (systemWillSleep/systemDidWake -> voluntaryStop) is covered in HostControllerIntegrationTests.
@Suite struct RM6SleepNoticeTests {
    @Test func monotonicClockWithSleepVoluntaryStopRaisesNoNoticeOnWake() {
        var n = DisconnectNotice()
        let t0: TimeInterval = 3_000_000
        n.observe(streaming: true, now: t0)
        n.voluntaryStop()                                   // systemWillSleep
        n.observe(streaming: false, now: t0 + 1)            // the session ends with .hostSleep
        let raised = n.due(now: t0 + 8 * 3600)              // first tick after wake
        #expect(!raised, "the sleep must not count as 'iPad dropped for 30 s'")
    }
}
