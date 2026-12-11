import Foundation
import Testing
@testable import MonitorCore

@Suite struct CaptureReportTests {
    @Test func medianOddEvenAndEmpty() {
        #expect(CaptureReport.median([30, 28, 31]) == 30)
        #expect(CaptureReport.median([10, 20, 30, 40]) == 25)
        #expect(CaptureReport.median([]) == 0)
    }

    @Test func jsonCarriesRequiredFields() throws {
        let r = CaptureReport(
            result: "ok", displayID: 2, requestedWidth: 1024, requestedHeight: 768,
            effectiveWidth: 1024, effectiveHeight: 768, pixelFormat: "420v",
            seconds: 3, fpsPerSecond: [29, 30, 30], framesComplete: 89, framesNonComplete: 4,
            displaysSeen: ["id=2 1024x768"], error: nil)
        let obj = try #require(try JSONSerialization.jsonObject(with: r.jsonData()) as? [String: Any])
        #expect(obj["display_id"] as? Int == 2)
        #expect(obj["effective_width"] as? Int == 1024)
        #expect(obj["fps_per_second"] as? [Int] == [29, 30, 30])
        #expect(obj["median_fps"] as? Double == 30)
        #expect(obj["frames_dropped"] as? Int == 1) // 3 s × 30 fps − 89 completos
        #expect(obj["frames_non_complete"] as? Int == 4)
        #expect(obj["pixel_format"] as? String == "420v")
    }

    @Test func droppedNeverNegative() {
        let r = CaptureReport(
            result: "ok", displayID: 2, requestedWidth: 1024, requestedHeight: 768,
            effectiveWidth: 1024, effectiveHeight: 768, pixelFormat: "420v",
            seconds: 1, fpsPerSecond: [40], framesComplete: 40, framesNonComplete: 0, displaysSeen: [], error: nil)
        #expect(r.framesDropped == 0)
    }

    @Test func failureReportHasNullDisplayAndError() throws {
        let r = CaptureReport.failure(result: "denied", seconds: 60, displaysSeen: [], error: "userDeclined")
        let obj = try #require(try JSONSerialization.jsonObject(with: r.jsonData()) as? [String: Any])
        #expect(obj["result"] as? String == "denied")
        #expect(obj["error"] as? String == "userDeclined")
        #expect(obj["display_id"] is NSNull)
    }
}
