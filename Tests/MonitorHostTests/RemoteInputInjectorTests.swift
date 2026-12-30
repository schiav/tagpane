import Foundation
import MonitorCore
import Testing
import os
@testable import MonitorHost

// Touch control. Nothing here posts real events.
@Suite struct RemoteInputInjectorTests {
    final class Box: @unchecked Sendable {
        var events: [PointerEvent] = []
        var now = 0.0
        var display: DisplayRect? = DisplayRect(x: 1920, y: 0, width: 1024, height: 768)
        var blocked = false
    }
    private func make() -> (RemoteInputInjector, Box) {
        let b = Box()
        let injector = RemoteInputInjector(
            displayBounds: { b.display }, clock: { b.now }, post: { b.events.append($0) }, allows: { _, _ in !b.blocked })
        return (injector, b)
    }

    @Test func discardDropsWhatIsStillQueued() {
        let (i, b) = make()
        let gate = DispatchSemaphore(value: 0)
        i.holdQueue(until: gate)
        i.handle(.tap(x: 0.5, y: 0.5))
        i.discardPending()
        gate.signal()
        i.drain()
        #expect(b.events.isEmpty)
        i.handle(.tap(x: 0.5, y: 0.5)); i.drain()
        #expect(b.events.count == 2)
    }

    @Test func aGestureOnTagpaneItselfPostsNothing() {
        let (i, b) = make()
        b.blocked = true
        i.handle(.tap(x: 0.5, y: 0.5))
        i.handle(.scroll(x: 0.5, y: 0.5, dx: 0, dy: 10))
        i.drain()
        #expect(b.events.isEmpty)
    }

    /// The app closes its open menu on this signal; scrolling must not, and nothing may be posted.
    @Test func onlyRefusedClicksAreReported() {
        let (_, b) = make()
        let refused = OSAllocatedUnfairLock(initialState: 0)
        let i = RemoteInputInjector(
            displayBounds: { b.display }, clock: { b.now }, post: { b.events.append($0) }, allows: { _, _ in !b.blocked },
            onRefusedClick: { refused.withLock { $0 += 1 } })
        i.handle(.tap(x: 0.5, y: 0.5)); i.drain()
        #expect(refused.withLock { $0 } == 0)
        let sent = b.events
        b.blocked = true
        i.handle(.scroll(x: 0.5, y: 0.5, dx: 0, dy: 10)); i.drain()
        #expect(refused.withLock { $0 } == 0)
        i.handle(.tap(x: 0.5, y: 0.5))
        i.handle(.rightClick(x: 0.5, y: 0.5))
        i.drain()
        #expect(refused.withLock { $0 } == 2)
        #expect(b.events == sent)
    }

    @Test func tapMovesAndClicksOnTheIPadDisplay() {
        let (i, b) = make()
        i.handle(.tap(x: 0.5, y: 0.5)); i.drain()
        #expect(b.events == [.move(x: 2432, y: 384), .click(x: 2432, y: 384, count: 1)])
    }

    @Test func aSecondNearbyTapInTimeIsADoubleClickOnTheSamePoint() {
        let (i, b) = make()
        i.handle(.tap(x: 0.5, y: 0.5)); i.drain()
        b.now = 0.3
        i.handle(.tap(x: 0.51, y: 0.5)); i.drain()
        #expect(b.events.last == .click(x: 2432, y: 384, count: 2))
        b.now = 2
        i.handle(.tap(x: 0.5, y: 0.5)); i.drain()
        #expect(b.events.last == .click(x: 2432, y: 384, count: 1))
    }

    @Test func rightClickMovesAndClicksInsideTheIPadDisplay() {
        let (i, b) = make()
        i.handle(.rightClick(x: 1, y: 1)); i.drain()
        #expect(b.events == [.move(x: 2943, y: 767), .rightClick(x: 2943, y: 767)])
    }

    @Test func rightClickOnTagpaneOrWithoutTheDisplayPostsNothing() {
        let (i, b) = make()
        b.blocked = true
        i.handle(.rightClick(x: 0.5, y: 0.5)); i.drain()
        b.blocked = false
        b.display = nil
        i.handle(.rightClick(x: 0.5, y: 0.5)); i.drain()
        #expect(b.events.isEmpty)
    }

    @Test func rightClickRestartsTheDoubleClickCount() {
        let (i, b) = make()
        i.handle(.tap(x: 0.5, y: 0.5))
        i.handle(.rightClick(x: 0.5, y: 0.5))
        i.handle(.tap(x: 0.5, y: 0.5))
        i.drain()
        #expect(b.events.last == .click(x: 2432, y: 384, count: 1))
    }

    /// Sentinel C1: the display moved between two quick taps.
    @Test func aSecondTapNeverReusesAPointOutsideTheMovedDisplay() {
        let (i, b) = make()
        i.handle(.tap(x: 0, y: 0.5)); i.drain()
        b.display = DisplayRect(x: 1940, y: 0, width: 1024, height: 768)
        b.now = 0.2
        i.handle(.tap(x: 0, y: 0.5)); i.drain()
        #expect(b.events.last == .click(x: 1940, y: 384, count: 1))
    }

    /// Sentinel C3: a stalled queue keeps a bounded backlog and recovers.
    @Test func theBacklogIsBounded() {
        let (i, b) = make()
        let gate = DispatchSemaphore(value: 0)
        i.holdQueue(until: gate)
        for _ in 0..<500 { i.handle(.tap(x: 0.5, y: 0.5)) }
        gate.signal()
        i.drain()
        #expect(clicks(b.events) == RemoteInputInjector.maxPending)
        i.handle(.tap(x: 0.5, y: 0.5)); i.drain()
        #expect(clicks(b.events) == RemoteInputInjector.maxPending + 1)
    }

    /// Sentinel C2: the pointer is brought back before every scroll event (the Mac's mouse may have moved it).
    @Test func everyScrollFollowsAMoveToItsPointAndKeepsFractions() {
        let (i, b) = make()
        for _ in 0..<4 { i.handle(.scroll(x: 0, y: 0, dx: 0, dy: 1.5)) }
        i.drain()
        for (n, event) in b.events.enumerated() {
            if case .scroll(let x, let y, _, _) = event { #expect(n > 0 && b.events[n - 1] == .move(x: x, y: y)) }
        }
        let total = b.events.reduce(0) { if case .scroll(_, _, _, let dy) = $1 { $0 + Int(dy) } else { $0 } }
        #expect(total == 6)
    }

    private func clicks(_ events: [PointerEvent]) -> Int {
        events.filter {
            switch $0 {
            case .click, .rightClick: true
            default: false
            }
        }.count
    }

    /// The first tap may open Tagpane's own menu; the second must not reach it before `menuWillOpen`.
    @Test(arguments: [RemoteInput.tap(x: 0.9, y: 0.01), .rightClick(x: 0.9, y: 0.01)])
    func aClickOnTheMenuBarDropsEveryGestureForAWhile(first: RemoteInput) {
        let (i, b) = make()
        i.handle(first); i.drain()
        let sent = b.events
        #expect(clicks(sent) == 1)
        b.now = 0.499
        i.handle(.tap(x: 0.9, y: 0.2))
        i.handle(.rightClick(x: 0.5, y: 0.5))
        i.handle(.scroll(x: 0.5, y: 0.5, dx: 0, dy: 10))
        i.drain()
        #expect(b.events == sent)
        b.now = 0.5
        i.handle(.tap(x: 0.5, y: 0.5)); i.drain()
        #expect(clicks(b.events) == 2)
    }

    @Test func aClickBelowTheMenuBarBlocksNothing() {
        let (i, b) = make()
        i.handle(.tap(x: 0.5, y: (RemoteInputInjector.menuBarBandHeight + 1) / 768))
        i.handle(.tap(x: 0.2, y: 0.5))
        i.drain()
        #expect(clicks(b.events) == 2)
    }

    @Test func aRefusedClickOnTheMenuBarBlocksNothing() {
        let (i, b) = make()
        b.blocked = true
        i.handle(.tap(x: 0.5, y: 0)); i.drain()
        b.blocked = false
        i.handle(.tap(x: 0.5, y: 0.5)); i.drain()
        #expect(clicks(b.events) == 1)
    }

    @Test func withoutTheIPadDisplayNothingIsPosted() {
        let (i, b) = make()
        b.display = nil
        i.handle(.tap(x: 0.5, y: 0.5)); i.drain()
        #expect(b.events.isEmpty)
    }
}
