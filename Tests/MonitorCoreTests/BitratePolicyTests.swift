import Testing
@testable import MonitorCore

@Suite struct BitratePolicyTests {
    @Test func valuesMatchThePlan() {
        #expect(BitratePolicy.minBps == 300_000)
        #expect(BitratePolicy.startBps == 1_500_000)
        #expect(BitratePolicy.maxBps == 3_000_000)
    }

    @Test func orderingIsStrictlyIncreasing() {
        #expect(BitratePolicy.minBps > 0)
        #expect(BitratePolicy.minBps < BitratePolicy.startBps)
        #expect(BitratePolicy.startBps < BitratePolicy.maxBps)
        #expect(BitratePolicy.isConsistent)
    }

    @Test func startIsAboveTheG_S2FirstSample() {
        // G-S2 first sample was ~708 kbps (WebRTC ramp-up); the initial estimate must start above it.
        #expect(BitratePolicy.startBps > 708_000)
    }

    @Test func logFieldsAreNumbersOnly() {
        let f = BitratePolicy.logFields
        #expect(f == ["minBps": "300000", "startBps": "1500000", "maxBps": "3000000"])
        #expect(f.values.allSatisfy { $0.allSatisfy(\.isNumber) })
    }
}
