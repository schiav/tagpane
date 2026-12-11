import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
@testable import MonitorMedia
import MonitorCore

enum Synthetic {
    /// NV12 (420v), como o SCStream entrega.
    static func pixelBuffer(width: Int = 64, height: Int = 48) -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs, &pb)
        return pb!
    }

    /// `status`: valor bruto de `SCFrameStatus` no anexo (nil = sem anexo).
    static func sampleBuffer(
        status: SCFrameStatus?, ptsSeconds: Double = 1.5, pixelBuffer: CVPixelBuffer? = pixelBuffer()
    ) -> CMSampleBuffer {
        var format: CMVideoFormatDescription?
        let pb = pixelBuffer ?? Self.pixelBuffer()
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: CMTime(seconds: ptsSeconds, preferredTimescale: 1_000_000_000),
            decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: pb, formatDescription: format!, sampleTiming: &timing, sampleBufferOut: &sb)
        if let status, let sb,
           let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true) as? [NSMutableDictionary] {
            arr[0][SCStreamFrameInfo.status.rawValue] = status.rawValue
        }
        return sb!
    }
}

/// Offers sintéticas (IPs de documentação RFC 5737/3849).
enum FakeSdp {
    static let goodOffer = [
        "v=0", "o=- 1 2 IN IP4 127.0.0.1", "s=-", "t=0 0",
        "m=video 9 UDP/TLS/RTP/SAVPF 102", "c=IN IP4 0.0.0.0", "a=sendonly", "a=mid:0",
        "a=rtpmap:102 H264/90000",
        "a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f",
        "a=candidate:1 1 udp 2122260223 192.0.2.10 50000 typ host generation 0", "",
    ].joined(separator: "\r\n")
    static let ipv6Offer = goodOffer.replacingOccurrences(of: "192.0.2.10", with: "2001:db8::1")
    static let goodAnswer = [
        "v=0", "o=- 1 2 IN IP4 127.0.0.1", "s=-", "t=0 0",
        "m=video 9 UDP/TLS/RTP/SAVPF 102", "c=IN IP4 0.0.0.0", "a=fingerprint:sha-256 AA:BB", "a=recvonly", "a=mid:0",
        "a=rtpmap:102 H264/90000",
        "a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f", "",
    ].joined(separator: "\r\n")
    static let highAnswer = goodAnswer.replacingOccurrences(of: "42e01f", with: "640c1f")
}
