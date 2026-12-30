import ApplicationServices
import Foundation
import MonitorCore
import MonitorMedia
import os

/// One pointer event in global top-left coordinates.
public enum PointerEvent: Equatable, Sendable {
    case move(x: Double, y: Double)
    case click(x: Double, y: Double, count: Int)
    case scroll(x: Double, y: Double, dx: Int32, dy: Int32)
    case rightClick(x: Double, y: Double)
}

/// Turns touch gestures into mouse events, always inside the iPad's display, so a gesture cannot be aimed at the
/// other screens. Needs Accessibility; without it macOS silently discards the events. Work runs on one serial queue
/// (gestures arrive on the network threads).
public final class RemoteInputInjector: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.schiav.tagpane.input", qos: .userInteractive)
    private let displayBounds: @Sendable () -> DisplayRect?
    private let clock: @Sendable () -> TimeInterval
    private let post: @Sendable (PointerEvent) -> Void
    private let allows: @Sendable (Double, Double) -> Bool
    private let onRefusedClick: @Sendable () -> Void
    private struct Backlog { var generation = 0; var pending = 0 }
    /// `generation` is bumped by `discardPending`; a gesture queued under an older value is dropped.
    private let backlog = OSAllocatedUnfairLock(initialState: Backlog())
    // Only touched on `queue`.
    private var lastTap: (x: Double, y: Double, at: TimeInterval, count: Int)?
    private var lastScroll: (x: Double, y: Double, at: TimeInterval)?
    private var remainder = (dx: 0.0, dy: 0.0)
    private var ignoreUntil: TimeInterval = 0

    /// Display points from the top; generous, a false hit only costs `menuBarCooldown`.
    static let menuBarBandHeight = 40.0
    /// A menu bar click may open Tagpane's menu; the guard only learns of it at `menuWillOpen`.
    static let menuBarCooldown = 0.5
    /// Clicks take longer to post than they may arrive; beyond this the newest gestures are dropped, not delayed.
    static let maxPending = 30
    static let multiClickInterval = 0.5
    static let multiClickDistance = 24.0
    static let scrollGap = 0.3

    public init(
        displayBounds: @escaping @Sendable () -> DisplayRect? = RemoteInputInjector.iPadDisplayBounds,
        clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        post: @escaping @Sendable (PointerEvent) -> Void = RemoteInputInjector.postToSystem,
        /// Whether a gesture may act on this global point; no default, so the app cannot forget the guard.
        allows: @escaping @Sendable (Double, Double) -> Bool,
        /// A tap or right click the guard refused; nothing was posted. Scrolls do not count.
        onRefusedClick: @escaping @Sendable () -> Void = {}
    ) {
        self.displayBounds = displayBounds; self.clock = clock; self.post = post; self.allows = allows
        self.onRefusedClick = onRefusedClick
    }

    public func handle(_ input: RemoteInput) {
        let queued = backlog.withLock { b -> Int? in
            guard b.pending < Self.maxPending else { return nil }
            b.pending += 1
            return b.generation
        }
        guard let queued else { return }
        queue.async {
            let current = self.backlog.withLock { b -> Int in b.pending -= 1; return b.generation }
            guard queued == current else { return }
            self.process(input)
        }
    }

    /// Drops every gesture not yet processed (touch control turned off, session over).
    public func discardPending() { backlog.withLock { $0.generation += 1 } }

    /// Stalls the queue until `gate` is signalled (tests).
    func holdQueue(until gate: DispatchSemaphore) { queue.async { gate.wait() } }

    /// Waits for the queued gestures (tests).
    func drain() { queue.sync {} }

    private func process(_ input: RemoteInput) {
        // Read every time: the display may have moved or gone away since the last gesture.
        guard let display = displayBounds() else { return }
        let now = clock()
        guard now >= ignoreUntil else {
            lastTap = nil
            lastScroll = nil
            return
        }
        switch input {
        case .tap(let fx, let fy):
            var p = RemoteInput.point(x: fx, y: fy, in: display)
            var count = 1
            // The display may have moved since the last tap: its point is reused only while still inside.
            if let l = lastTap, display.contains(x: l.x, y: l.y), now - l.at <= Self.multiClickInterval, hypot(p.x - l.x, p.y - l.y) <= Self.multiClickDistance {
                count = l.count + 1
                p = (l.x, l.y)   // a finger never lands twice on the same pixel; a double click must
            }
            guard allows(p.x, p.y) else { lastTap = nil; onRefusedClick(); return }
            lastTap = (p.x, p.y, now, count)
            lastScroll = nil
            post(.move(x: p.x, y: p.y))
            post(.click(x: p.x, y: p.y, count: count))
            holdAfterClick(atY: p.y, in: display)
        case .rightClick(let fx, let fy):
            let p = RemoteInput.point(x: fx, y: fy, in: display)
            // A context menu (or a refusal) ends any click or scroll sequence.
            lastTap = nil
            lastScroll = nil
            guard allows(p.x, p.y) else { onRefusedClick(); return }
            post(.move(x: p.x, y: p.y))
            post(.rightClick(x: p.x, y: p.y))
            holdAfterClick(atY: p.y, in: display)
        case .scroll(let fx, let fy, let dx, let dy):
            let p = RemoteInput.point(x: fx, y: fy, in: display)
            guard allows(p.x, p.y) else { lastScroll = nil; return }
            let continues = lastScroll.map { $0.x == p.x && $0.y == p.y && now - $0.at <= Self.scrollGap } ?? false
            if !continues { remainder = (0, 0) }
            lastScroll = (p.x, p.y, now)
            lastTap = nil
            remainder.dx += dx; remainder.dy += dy
            let ix = remainder.dx.rounded(.towardZero), iy = remainder.dy.rounded(.towardZero)
            remainder.dx -= ix; remainder.dy -= iy
            guard ix != 0 || iy != 0 else { return }
            // The window under the pointer is the one that scrolls, and the Mac's own mouse may have moved it to
            // another display since the last event: bring it back every time.
            post(.move(x: p.x, y: p.y))
            post(.scroll(x: p.x, y: p.y, dx: Int32(ix), dy: Int32(iy)))
        }
    }

    /// Counted from the moment the click was sent, hence a fresh clock read.
    private func holdAfterClick(atY y: Double, in display: DisplayRect) {
        if y - display.y < Self.menuBarBandHeight { ignoreUntil = clock() + Self.menuBarCooldown }
    }

    public static let iPadDisplayBounds: @Sendable () -> DisplayRect? = {
        let (displays, primary) = DisplayEnumerator.current()
        guard let choice = try? DisplayTarget.pickExtended(displays: displays, primaryID: primary) else { return nil }
        return displays.first { $0.id == choice.displayID }?.bounds
    }

    public static let postToSystem: @Sendable (PointerEvent) -> Void = { event in
        func mouse(_ type: CGEventType, _ x: Double, _ y: Double, _ count: Int, _ button: CGMouseButton = .left) {
            let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: button)
            if count > 0 { e?.setIntegerValueField(.mouseEventClickState, value: Int64(count)) }
            e?.post(tap: .cghidEventTap)
        }
        switch event {
        case .move(let x, let y):
            mouse(.mouseMoved, x, y, 0)
        case .click(let x, let y, let count):
            mouse(.leftMouseDown, x, y, count)
            usleep(15_000)   // some controls ignore a zero-length press
            mouse(.leftMouseUp, x, y, count)
        case .rightClick(let x, let y):
            mouse(.rightMouseDown, x, y, 1, .right)
            usleep(15_000)
            mouse(.rightMouseUp, x, y, 1, .right)
        case .scroll(let x, let y, let dx, let dy):
            // Positive wheel values move the content down/right: it follows the finger.
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)
            e?.location = CGPoint(x: x, y: y)
            e?.post(tap: .cghidEventTap)
        }
    }
}
