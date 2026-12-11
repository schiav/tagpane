import AppKit
import MonitorCore

/// Menu bar icon: the approved Tagpane tag, a faithful port of `GLYPHS` in design/build_prototipo.py (viewBox 0 0 64 40,
/// 26x16 pt), drawn in code as a monochrome template image (the system tints it for light/dark). One glyph per state.
public enum TagGlyphImage {
    public static let size = NSSize(width: 26, height: 16)
    private static let viewBox = NSSize(width: 64, height: 40)

    public static func image(for glyph: StatusGlyph, accessibilityDescription: String?) -> NSImage {
        let image = NSImage(size: size, flipped: true) { rect in
            draw(glyph, in: rect)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }

    /// The tag outline, point to the left: `M16 3 H58 a3 3 0 0 1 3 3 V34 a3 3 0 0 1 -3 3 H16 L3 20 Z`.
    private static func tagOutline() -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 16, y: 3))
        p.appendArc(from: NSPoint(x: 61, y: 3), to: NSPoint(x: 61, y: 37), radius: 3)
        p.appendArc(from: NSPoint(x: 61, y: 37), to: NSPoint(x: 16, y: 37), radius: 3)
        p.line(to: NSPoint(x: 16, y: 37))
        p.line(to: NSPoint(x: 3, y: 20))
        p.close()
        return p
    }

    /// `ask`: `M16 3 H44 M58 16 V34 a3 3 0 0 1 -3 3 H16 L3 20 Z M16 3 L3 20` (the top-right corner is open).
    /// Ported literally, including the `Z` that closes the second sub-path back to (58, 16).
    private static func openTagOutline() -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 16, y: 3))
        p.line(to: NSPoint(x: 44, y: 3))
        p.move(to: NSPoint(x: 58, y: 16))
        p.line(to: NSPoint(x: 58, y: 34))
        p.appendArc(from: NSPoint(x: 58, y: 37), to: NSPoint(x: 16, y: 37), radius: 3)
        p.line(to: NSPoint(x: 16, y: 37))
        p.line(to: NSPoint(x: 3, y: 20))
        // No close(): the top-right corner stays open for the badge (closing drew a stray diagonal).
        p.move(to: NSPoint(x: 16, y: 3))
        p.line(to: NSPoint(x: 3, y: 20))
        return p
    }

    private static func stroke(_ path: NSBezierPath, width: CGFloat, dash: [CGFloat]? = nil, round: Bool = true) {
        path.lineWidth = width
        path.lineJoinStyle = .round
        if round { path.lineCapStyle = .round }
        if let dash { path.setLineDash(dash, count: dash.count, phase: 0) }
        path.stroke()
    }

    private static func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
        NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
    }

    private static func screenOutline(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) {
        stroke(NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: 2, yRadius: 2), width: 3)
    }

    private static func draw(_ glyph: StatusGlyph, in rect: NSRect) {
        // SVG default `preserveAspectRatio` (meet): uniform scale, centered.
        let s = min(rect.width / viewBox.width, rect.height / viewBox.height)
        let t = NSAffineTransform()
        t.translateX(by: (rect.width - viewBox.width * s) / 2, yBy: (rect.height - viewBox.height * s) / 2)
        t.scale(by: s)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        t.concat()
        NSColor.black.set()

        switch glyph {
        case .idle:
            stroke(tagOutline(), width: 3.5, round: false)
            dot(15, 20, 3.4)
            screenOutline(x: 26, y: 12, w: 26, h: 16)
        case .live:
            stroke(tagOutline(), width: 3.5, round: false)
            dot(15, 20, 3.4)
            NSBezierPath(roundedRect: NSRect(x: 25, y: 11, width: 28, height: 18), xRadius: 2, yRadius: 2).fill()
        case .ask:
            stroke(openTagOutline(), width: 3.5)
            dot(15, 20, 3.4)
            screenOutline(x: 26, y: 14, w: 22, h: 14)
            dot(56, 6, 6)
        case .busy:
            stroke(tagOutline(), width: 3.5, round: false)
            dot(15, 20, 3.4)
            for x in [30, 40, 50] as [CGFloat] { dot(x, 20, 3) }
        case .warn:
            stroke(tagOutline(), width: 3.5, round: false)
            dot(15, 20, 3.4)
            NSBezierPath(roundedRect: NSRect(x: 37, y: 9, width: 5, height: 14), xRadius: 2.5, yRadius: 2.5).fill()
            dot(39.5, 29, 3)
        case .offline:
            stroke(tagOutline(), width: 3.5, dash: [6, 5], round: false)
            dot(15, 20, 3.4)
        }
    }
}
