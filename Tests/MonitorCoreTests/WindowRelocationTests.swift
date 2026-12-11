import Testing
@testable import MonitorCore

@Suite struct WindowRelocationTests {
    // iPad display to the right of the main one; destination is the main visible frame (menu bar 25pt).
    let source = DisplayRect(x: 1440, y: 0, width: 1024, height: 768)
    let dest = DisplayRect(x: 0, y: 25, width: 1440, height: 800)

    @Test func windowFullyOnSourceKeepsSizeAndRelativeOffset() {
        let w = WindowInfo(id: 1, frame: DisplayRect(x: 1540, y: 100, width: 400, height: 300))
        let m = WindowRelocation.plan(windows: [w], source: source, destination: dest)
        #expect(m == [WindowMove(id: 1, frame: DisplayRect(x: 100, y: 125, width: 400, height: 300))])
    }

    @Test func windowCrossingTheEdgeMovesIfCenterIsOnSource() {
        let w = WindowInfo(id: 2, frame: DisplayRect(x: 1340, y: 50, width: 400, height: 300))
        #expect(WindowRelocation.plan(windows: [w], source: source, destination: dest).first?.frame
                == DisplayRect(x: 0, y: 75, width: 400, height: 300))
    }

    @Test func windowWithCenterOutsideSourceIsLeftAlone() {
        let w = WindowInfo(id: 3, frame: DisplayRect(x: 1200, y: 50, width: 400, height: 300))
        #expect(WindowRelocation.plan(windows: [w], source: source, destination: dest).isEmpty)
    }

    @Test func windowLargerThanDestinationShrinksAndStaysInside() {
        let big = DisplayRect(x: 1440, y: 0, width: 1024, height: 768)
        let small = DisplayRect(x: 0, y: 25, width: 800, height: 600)
        let m = WindowRelocation.plan(windows: [WindowInfo(id: 4, frame: big)], source: source, destination: small)
        #expect(m == [WindowMove(id: 4, frame: DisplayRect(x: 0, y: 25, width: 800, height: 600))])
    }

    @Test func windowNearBottomRightIsClampedInsideVisibleFrame() {
        let small = DisplayRect(x: 0, y: 25, width: 800, height: 600)
        let w = WindowInfo(id: 5, frame: DisplayRect(x: 2000, y: 500, width: 400, height: 250))
        let f = WindowRelocation.plan(windows: [w], source: source, destination: small)[0].frame
        #expect(f == DisplayRect(x: 400, y: 375, width: 400, height: 250))
    }

    @Test func emptyListYieldsNoMoves() {
        #expect(WindowRelocation.plan(windows: [], source: source, destination: dest).isEmpty)
    }

    @Test func degenerateInputsYieldNoMoves() {
        let w = WindowInfo(id: 6, frame: DisplayRect(x: 1500, y: 10, width: 100, height: 100))
        let nan = DisplayRect(x: .nan, y: 0, width: 10, height: 10)
        #expect(WindowRelocation.plan(windows: [w], source: nan, destination: dest).isEmpty)
        #expect(WindowRelocation.plan(windows: [w], source: source, destination: DisplayRect(x: 0, y: 0, width: 0, height: 0)).isEmpty)
        #expect(WindowRelocation.plan(windows: [WindowInfo(id: 7, frame: nan)], source: source, destination: dest).isEmpty)
    }

    @Test func cocoaVisibleFrameConvertsToTopLeftSpace() {
        // 1440x900 primary, menu bar 25pt on top, Dock 70pt at the bottom: Cocoa visible = (0,70,1440,805).
        let cocoa = DisplayRect(x: 0, y: 70, width: 1440, height: 805)
        #expect(WindowRelocation.topLeftFrame(cocoa: cocoa, primaryHeight: 900)
                == DisplayRect(x: 0, y: 25, width: 1440, height: 805))
    }
}
