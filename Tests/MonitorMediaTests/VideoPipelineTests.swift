import CoreMedia
import Testing
import ScreenCaptureKit
import WebRTC
@testable import MonitorMedia

@Suite struct VideoPipelineTests {
    @Test func completeFrameBecomesVideoFrameWithSampleTimestamp() throws {
        let sb = Synthetic.sampleBuffer(status: .complete, ptsSeconds: 2.25)
        let frame = try #require(VideoPipeline.convert(sb))
        #expect(frame.timeStampNs == 2_250_000_000)
        #expect(frame.width == 64 && frame.height == 48)
    }

    @Test func conversionDoesNotCopyThePixelBuffer() throws {
        let pb = Synthetic.pixelBuffer()
        let frame = try #require(VideoPipeline.convert(Synthetic.sampleBuffer(status: .complete, pixelBuffer: pb)))
        // `RTCCVPixelBuffer` só retém o CVPixelBuffer original (mesma referência), sem cópia.
        let buffer = try #require(frame.buffer as? RTCCVPixelBuffer)
        #expect(buffer.pixelBuffer === pb)
    }

    @Test(arguments: [SCFrameStatus.idle, .blank, .suspended, .started, .stopped])
    func nonCompleteFramesAreDropped(status: SCFrameStatus) {
        #expect(VideoPipeline.convert(Synthetic.sampleBuffer(status: status)) == nil)
    }

    @Test func frameWithoutStatusAttachmentIsDropped() {
        #expect(VideoPipeline.convert(Synthetic.sampleBuffer(status: nil)) == nil)
    }
}
