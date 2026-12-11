import AppKit
import Testing
@testable import MonitorHost

@Suite struct ConnectedDotImageTests {
    @Test func isAnEightPointNonTemplateGreenDot() throws {
        let image = ConnectedDotImage.make()
        #expect(image.size == NSSize(width: 8, height: 8))
        #expect(!image.isTemplate)
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        image.draw(in: NSRect(x: 0, y: 0, width: 8, height: 8))
        NSGraphicsContext.restoreGraphicsState()
        let center = try #require(rep.colorAt(x: 4, y: 4)?.usingColorSpace(.deviceRGB))
        #expect(center.alphaComponent > 0.9)
        #expect(center.greenComponent > center.redComponent && center.greenComponent > center.blueComponent)
        #expect(rep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1 < 0.1)   // the corner stays transparent: it is a circle
    }
}
