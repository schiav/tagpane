import Testing
@testable import MonitorCore

@Suite struct CodecSelectionTests {
    static let cb = CodecDescriptor(name: "H264", fmtp: "level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f")
    static let high = CodecDescriptor(name: "H264", fmtp: "level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=640c1f")
    static let vp8 = CodecDescriptor(name: "VP8", fmtp: "")
    static let vp9 = CodecDescriptor(name: "VP9", fmtp: "profile-id=0")

    @Test func listWithoutH264FailsWithCodecUnavailable() {
        #expect(throws: CodecSelectionError.codecUnavailable) {
            try CodecSelection.selectH264(from: [Self.vp8, Self.vp9])
        }
        #expect(CodecSelectionError.codecUnavailable.code == "CODEC_UNAVAILABLE")
    }

    @Test func emptyListFails() {
        #expect(throws: CodecSelectionError.codecUnavailable) {
            try CodecSelection.selectH264(from: [])
        }
    }

    @Test func highBeforeCBReturnsOnlyCB() throws {
        let r = try CodecSelection.selectH264(from: [Self.vp8, Self.high, Self.cb, Self.vp9])
        #expect(r == [Self.cb])
    }

    @Test(arguments: [
        "Profile-Level-Id=42E01F;Packetization-Mode=1",
        " profile-level-id = 42e01f ;  packetization-mode = 1 ; level-asymmetry-allowed=1",
        "packetization-mode=1;PROFILE-LEVEL-ID=42E01f",
    ])
    func fmtpCaseAndWhitespaceAreNormalized(fmtp: String) throws {
        let c = CodecDescriptor(name: "h264", fmtp: fmtp)
        let r = try CodecSelection.selectH264(from: [c])
        #expect(r == [c])
    }

    @Test func packetizationMode0IsRejected() {
        let c = CodecDescriptor(name: "H264", fmtp: "profile-level-id=42e01f;packetization-mode=0")
        #expect(throws: CodecSelectionError.codecUnavailable) {
            try CodecSelection.selectH264(from: [c])
        }
    }

    @Test func withoutFallbackHighOnlyFails() {
        #expect(throws: CodecSelectionError.codecUnavailable) {
            try CodecSelection.selectH264(from: [Self.vp8, Self.high])
        }
    }

    @Test func fallbackIsUsedOnlyWhenConfiguredAndCBMissing() throws {
        let r = try CodecSelection.selectH264(from: [Self.vp8, Self.high], fallbackProfileLevelID: "640c1f")
        #expect(r == [Self.high])
        // Com CB presente, o fallback é ignorado.
        let r2 = try CodecSelection.selectH264(from: [Self.high, Self.cb], fallbackProfileLevelID: "640c1f")
        #expect(r2 == [Self.cb])
    }

    @Test func fmtpParsingBuildsParameters() {
        let c = CodecDescriptor(name: "H264", fmtp: "A=1; b = 2 ;;")
        #expect(c.parameters == ["a": "1", "b": "2"])
    }
}
