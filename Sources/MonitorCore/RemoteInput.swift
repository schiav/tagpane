import Foundation

/// One touch gesture from the iPad. `x`/`y` are fractions (0...1) of the video image, so
/// the receiver can never name a point outside the iPad's display; `dx`/`dy` are display points.
public enum RemoteInput: Equatable, Sendable {
    case tap(x: Double, y: Double)
    case scroll(x: Double, y: Double, dx: Double, dy: Double)
    case rightClick(x: Double, y: Double)

    /// Messages above this size are never treated as input.
    static let maxMessageBytes = 256
    /// Excess is dropped (a Wi-Fi stall delivers a burst); it never ends the session.
    static let ratePerSecond = 60
    /// Above this the sender is not our receiver (it sends about 30 per second; the margin is for the burst after a
    /// Wi-Fi stall) and the connection is closed.
    static let floodPerSecond = 1_000
    static let maxDelta = 2_000.0

    static func parse(kind: String, x: Double, y: Double, dx: Double, dy: Double) -> RemoteInput? {
        guard (0...1).contains(x), (0...1).contains(y), abs(dx) <= maxDelta, abs(dy) <= maxDelta else { return nil }
        switch kind {
        case "tap": return dx == 0 && dy == 0 ? .tap(x: x, y: y) : nil
        case "right-click": return dx == 0 && dy == 0 ? .rightClick(x: x, y: y) : nil
        case "scroll": return .scroll(x: x, y: y, dx: dx, dy: dy)
        default: return nil
        }
    }

    /// Fraction of the image -> global point, always inside `display`.
    public static func point(x: Double, y: Double, in display: DisplayRect) -> (x: Double, y: Double) {
        (display.x + min(max(x, 0) * display.width, display.width - 1),
         display.y + min(max(y, 0) * display.height, display.height - 1))
    }
}
