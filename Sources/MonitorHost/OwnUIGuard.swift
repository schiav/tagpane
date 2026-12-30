import CoreGraphics
import Foundation
import MonitorCore
import os

/// One on-screen window, in global top-left coordinates.
public struct ScreenWindow: Equatable, Sendable {
    public var ownerPID: Int32
    public var frame: DisplayRect
    public var layer: Int
    public var alpha: Double
    public init(ownerPID: Int32, frame: DisplayRect, layer: Int, alpha: Double) {
        self.ownerPID = ownerPID; self.frame = frame; self.layer = layer; self.alpha = alpha
    }
}

/// Keeps the iPad from operating Tagpane itself (otherwise an allowed iPad could approve another device or
/// allow its touch). While the menu or an alert is open everything is refused; otherwise a point is refused
/// when the frontmost window there is one of ours.
public final class OwnUIGuard: Sendable {
    private struct OpenUI { var menu = false; var alerts = 0 }
    private let open = OSAllocatedUnfairLock(initialState: OpenUI())
    private let ownPID: Int32
    private let windows: @Sendable () -> [ScreenWindow]?

    /// `windows`: front to back; nil when the list cannot be read.
    public init(
        ownPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        windows: @escaping @Sendable () -> [ScreenWindow]? = OwnUIGuard.onScreenWindows
    ) {
        self.ownPID = ownPID; self.windows = windows
    }

    public func setMenuOpen(_ isOpen: Bool) { open.withLock { $0.menu = isOpen } }
    public func alertWillOpen() { open.withLock { $0.alerts += 1 } }
    public func alertDidClose() { open.withLock { $0.alerts -= 1 } }

    /// The menu alone is open: a refused click may close it (never an alert, which waits for an answer on the Mac).
    public var canDismissMenu: Bool { open.withLock { $0.menu && $0.alerts == 0 } }

    public func allows(x: Double, y: Double) -> Bool {
        if open.withLock({ $0.menu || $0.alerts > 0 }) { return false }
        // An empty list means we cannot tell what is there (a session always has at least the desktop).
        guard let list = windows(), !list.isEmpty else { return false }
        return Self.frontmost(of: list, x: x, y: y, ownPID: ownPID)?.ownerPID != ownPID
    }

    /// Other processes count only in the application layers: the system keeps screen-sized overlays above them
    /// (the Dock, at its own level) and the desktop below, and neither must decide what is under the finger.
    static func frontmost(of windows: [ScreenWindow], x: Double, y: Double, ownPID: Int32) -> ScreenWindow? {
        let applicationLayers = 0..<Int(CGWindowLevelForKey(.dockWindow))
        return windows.first { w in
            w.alpha > 0 && (w.ownerPID == ownPID || applicationLayers.contains(w.layer))
                && x >= w.frame.x && x < w.frame.x + w.frame.width && y >= w.frame.y && y < w.frame.y + w.frame.height
        }
    }

    /// Owner, bounds, layer and alpha need no Screen Recording permission (only window names do).
    public static let onScreenWindows: @Sendable () -> [ScreenWindow]? = {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        var result: [ScreenWindow] = []
        for w in info {
            // One unreadable entry could be the window under the finger: give up on the whole list.
            guard let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue,
                let alpha = (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                let bounds = w[kCGWindowBounds as String] as? NSDictionary,
                let r = CGRect(dictionaryRepresentation: bounds)
            else { return nil }
            let frame = DisplayRect(x: r.origin.x, y: r.origin.y, width: r.width, height: r.height)
            result.append(ScreenWindow(ownerPID: pid, frame: frame, layer: layer, alpha: alpha))
        }
        return result
    }
}
