import Foundation
import Testing
@testable import MonitorCore

@Suite struct ScreenRecordingProbeTests {
    private struct Boom: LocalizedError {
        var errorDescription: String? { "usuário recusou" }
    }

    private func decode(_ data: Data) throws -> [String: Any] {
        #expect(data.last == UInt8(ascii: "\n"))
        let obj = try JSONSerialization.jsonObject(with: data)
        return try #require(obj as? [String: Any])
    }

    @Test func grantedRecordsDisplayCountAndNoError() throws {
        let now = Date(timeIntervalSince1970: 1_796_735_464)
        let r = try decode(ScreenRecordingProbe.reportLine(now: now, result: .success(2)))
        #expect(r["screen_recording"] as? String == "granted")
        #expect(r["displays"] as? Int == 2)
        #expect(r["ts"] as? String == "2026-12-08T13:11:04Z")
        #expect(r["event"] as? String == "s04_screen_recording_probe")
        #expect(r["error"] == nil)
    }

    @Test func grantedWithZeroDisplaysStaysGranted() throws {
        let r = try decode(ScreenRecordingProbe.reportLine(now: Date(), result: .success(0)))
        #expect(r["screen_recording"] as? String == "granted")
        #expect(r["displays"] as? Int == 0)
    }

    @Test func deniedRecordsErrorAndZeroDisplays() throws {
        let err = NSError(domain: "com.apple.ScreenCaptureKit.SCStreamErrorDomain", code: -3801,
                          userInfo: [NSLocalizedDescriptionKey: "Usuário recusou TCC"])
        let r = try decode(ScreenRecordingProbe.reportLine(now: Date(), result: .failure(err)))
        #expect(r["screen_recording"] as? String == "denied")
        #expect(r["displays"] as? Int == 0)
        let e = try #require(r["error"] as? [String: Any])
        #expect(e["domain"] as? String == "com.apple.ScreenCaptureKit.SCStreamErrorDomain")
        #expect(e["code"] as? Int == -3801)
        #expect(e["description"] as? String == "Usuário recusou TCC")
    }

    @Test func deniedWithSwiftErrorUsesLocalizedDescription() throws {
        let r = try decode(ScreenRecordingProbe.reportLine(now: Date(), result: .failure(Boom())))
        let e = try #require(r["error"] as? [String: Any])
        #expect(e["description"] as? String == "usuário recusou")
    }

    @Test func outputIsSingleLine() throws {
        let data = ScreenRecordingProbe.reportLine(now: Date(), result: .failure(Boom()))
        #expect(data.filter { $0 == UInt8(ascii: "\n") }.count == 1)
    }
}
