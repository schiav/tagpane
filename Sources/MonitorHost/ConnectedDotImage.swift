import AppKit
import MonitorCore

/// The green "connected" dot (8 pt, `systemGreen`) shown beside a device title in the menu. Not a template: it keeps its color.
public enum ConnectedDotImage {
    public static let diameter: CGFloat = 8

    public static func make() -> NSImage {
        let image = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            NSColor.systemGreen.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = Strings.current(.connectedNow)
        return image
    }
}
