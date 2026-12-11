import Foundation
import Testing
@testable import MonitorHost

@MainActor
@Suite struct MonitorRefreshCoordinatorTests {
    private final class Log { var events: [String] = []; var pending: [(TimeInterval, @MainActor () -> Void)] = [] }

    private func make(_ log: Log) -> MonitorRefreshCoordinator {
        MonitorRefreshCoordinator(
            invalidate: { log.events.append("invalidate") },
            refresh: { log.events.append("refresh") },
            schedule: { delay, work in log.pending.append((delay, work)) })
    }

    @Test func screenChangeInvalidatesThenRefreshes() {
        let log = Log(), c = make(log)
        c.screenParametersDidChange()
        #expect(log.events == ["invalidate", "refresh"])
        #expect(log.pending.isEmpty)
    }

    @Test func fixRefreshesNowAndAgainAfterOneSecond() {
        let log = Log(), c = make(log)
        c.monitorFixApplied()
        #expect(log.events == ["invalidate", "refresh"])
        #expect(log.pending.count == 1 && log.pending[0].0 == 1.0)
        log.pending[0].1()
        #expect(log.events == ["invalidate", "refresh", "invalidate", "refresh"])
    }
}
