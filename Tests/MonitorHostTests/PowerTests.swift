import Foundation
import Testing
@testable import MonitorHost

private final class FakePowerSource: PowerEventSource, @unchecked Sendable {
    var sleep: (@Sendable () -> Void)?
    var wake: (@Sendable () -> Void)?
    var cancelled = false
    func start(onSleep: @escaping @Sendable () -> Void, onWake: @escaping @Sendable () -> Void) { sleep = onSleep; wake = onWake }
    func cancel() { cancelled = true }
}

@MainActor private final class Counter { var sleeps = 0; var wakes = 0 }

@MainActor
@Suite struct PowerObserverTests {
    @Test func forwardsSleepAndWake() async throws {
        let source = FakePowerSource(), c = Counter()
        let o = PowerObserver(source: source, onSleep: { c.sleeps += 1 }, onWake: { c.wakes += 1 })
        o.start()
        source.sleep?()
        source.wake?()
        for _ in 0..<100 where c.sleeps == 0 || c.wakes == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(c.sleeps == 1 && c.wakes == 1)
        o.stop()
        #expect(source.cancelled)
    }

    @Test func systemActivityIsIdempotent() {
        let a = SystemDisplayActivity()
        a.begin(); a.begin(); a.end(); a.end()   // must not crash or leak a second token
    }
}
