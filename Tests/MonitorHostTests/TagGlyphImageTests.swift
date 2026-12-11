import AppKit
import MonitorCore
import Testing
@testable import MonitorHost

@Suite struct TagGlyphImageTests {
    /// Sum of the alpha of a 4x render, a rough "ink" measure that is stable without a window server.
    private func ink(_ image: NSImage) throws -> Double {
        let px = 72
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        var total = 0.0
        for x in 0..<px { for y in 0..<px { total += Double(rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) } }
        return total
    }

    @Test func everyGlyphIsA26x16TemplateWithItsDescription() throws {
        #expect(TagGlyphImage.size == NSSize(width: 26, height: 16))
        for glyph in StatusGlyph.allCases {
            let image = TagGlyphImage.image(for: glyph, accessibilityDescription: glyph.accessibilityDescription(.ptBR))
            #expect(image.isTemplate)
            #expect(image.size == NSSize(width: 26, height: 16))
            #expect(image.accessibilityDescription == glyph.accessibilityDescription(.ptBR))
            #expect(try ink(image) > 50, "\(glyph) draws something")
        }
    }

    @Test func glyphsLookDifferent() throws {
        var inks: [StatusGlyph: Double] = [:]
        for glyph in StatusGlyph.allCases { inks[glyph] = try ink(TagGlyphImage.image(for: glyph, accessibilityDescription: nil)) }
        #expect(Set(inks.values).count == StatusGlyph.allCases.count)
        // `live` has the filled screen, `idle` only its outline; `offline` is the bare dashed outline.
        #expect(try #require(inks[.live]) > (try #require(inks[.idle])))
        #expect(try #require(inks[.offline]) < (try #require(inks[.idle])))
    }

    /// Writes the review PNGs (light and dark, 2x) when TAGPANE_GLYPH_PNG_DIR is set; otherwise a no-op.
    @Test func exportsReviewPNGsOnDemand() throws {
        guard let dir = ProcessInfo.processInfo.environment["TAGPANE_GLYPH_PNG_DIR"] else { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for glyph in StatusGlyph.allCases {
            let image = TagGlyphImage.image(for: glyph, accessibilityDescription: nil)
            let pxW = 52 + 40, pxH = 32 + 24
            let rep = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pxW * 2, pixelsHigh: pxH, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            for (i, (bg, fg)) in [(NSColor(white: 0.93, alpha: 1), NSColor(white: 0.1, alpha: 1)),
                                  (NSColor(white: 0.12, alpha: 1), NSColor(white: 0.95, alpha: 1))].enumerated() {
                let x = CGFloat(i * pxW)
                bg.setFill(); NSRect(x: x, y: 0, width: CGFloat(pxW), height: CGFloat(pxH)).fill()
                // Tint the template with the foreground (what the menu bar does), at 2x.
                let tinted = NSImage(size: NSSize(width: 52, height: 32), flipped: false) { r in
                    image.draw(in: r)
                    fg.setFill(); r.fill(using: .sourceIn)
                    return true
                }
                tinted.draw(in: NSRect(x: x + 20, y: 12, width: 52, height: 32))
            }
            NSGraphicsContext.restoreGraphicsState()
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("menubar-\(glyph.rawValue).png"))
        }
    }
}
