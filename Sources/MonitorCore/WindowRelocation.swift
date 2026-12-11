import Foundation

/// A window as seen by the planner. `id` is an opaque handle owned by the caller.
/// All frames use the global top-left coordinate space (the one AX and CoreGraphics use).
public struct WindowInfo: Equatable, Sendable {
    public var id: Int
    public var frame: DisplayRect
    public init(id: Int, frame: DisplayRect) { self.id = id; self.frame = frame }
}

/// Target frame for one window.
public struct WindowMove: Equatable, Sendable {
    public var id: Int
    public var frame: DisplayRect
    public init(id: Int, frame: DisplayRect) { self.id = id; self.frame = frame }
}

/// Pure planner: moves windows whose center lies on the source display to the destination.
public enum WindowRelocation {
    public typealias Move = WindowMove

    /// Converts a Cocoa frame (origin at the bottom-left of the primary display, as `NSScreen.visibleFrame`)
    /// to the global top-left space used by AX and CoreGraphics.
    public static func topLeftFrame(cocoa f: DisplayRect, primaryHeight: Double) -> DisplayRect {
        DisplayRect(x: f.x, y: primaryHeight - (f.y + f.height), width: f.width, height: f.height)
    }

    /// - Parameters:
    ///   - source: full bounds of the display being emptied.
    ///   - destination: the *visible* frame (menu bar and Dock excluded) of the destination display.
    /// The window keeps its size (shrunk if it does not fit) and its offset from the source origin,
    /// then is clamped so it stays entirely inside `destination`.
    public static func plan(windows: [WindowInfo], source: DisplayRect, destination: DisplayRect) -> [Move] {
        guard source.isFinite, destination.isFinite, destination.width > 0, destination.height > 0 else { return [] }
        return windows.compactMap { w in
            let f = w.frame
            guard f.isFinite, f.width > 0, f.height > 0 else { return nil }
            let cx = f.x + f.width / 2, cy = f.y + f.height / 2
            guard cx >= source.x, cx < source.x + source.width,
                  cy >= source.y, cy < source.y + source.height else { return nil }
            let width = min(f.width, destination.width)
            let height = min(f.height, destination.height)
            let x = min(max(destination.x + (f.x - source.x), destination.x), destination.x + destination.width - width)
            let y = min(max(destination.y + (f.y - source.y), destination.y), destination.y + destination.height - height)
            return Move(id: w.id, frame: DisplayRect(x: x, y: y, width: width, height: height))
        }
    }
}
