import Foundation
import MonitorCore
import Testing
@testable import MonitorHost

@Suite struct OwnUIGuardTests {
    private let own: Int32 = 100
    private func window(_ pid: Int32, layer: Int = 0, alpha: Double = 1) -> ScreenWindow {
        ScreenWindow(ownerPID: pid, frame: DisplayRect(x: 0, y: 0, width: 500, height: 500), layer: layer, alpha: alpha)
    }
    private func guarded(_ windows: [ScreenWindow]?) -> OwnUIGuard { OwnUIGuard(ownPID: own, windows: { windows }) }

    @Test func aVisibleOwnWindowBlocksAndACoveredOneDoesNot() {
        #expect(!guarded([window(own), window(7)]).allows(x: 10, y: 10))
        #expect(guarded([window(7), window(own)]).allows(x: 10, y: 10))
        #expect(guarded([window(own)]).allows(x: 600, y: 10))
    }

    /// The Dock keeps a screen-sized window at layer 20: it must not hide a Tagpane window below it.
    @Test func systemOverlaysAndInvisibleWindowsAreIgnored() {
        #expect(!guarded([window(7, layer: 20), window(7, alpha: 0), window(own)]).allows(x: 10, y: 10))
        #expect(!guarded([window(own, layer: 101)]).allows(x: 10, y: 10))
        #expect(guarded([window(7, layer: -10)]).allows(x: 10, y: 10))
    }

    @Test func anUnreadableWindowListDiscards() {
        #expect(!guarded(nil).allows(x: 10, y: 10))
        #expect(!guarded([]).allows(x: 10, y: 10))
    }

    @Test func onlyAMenuWithoutAnAlertCanBeDismissed() {
        let ui = guarded([window(7)])
        #expect(!ui.canDismissMenu)
        ui.setMenuOpen(true)
        #expect(ui.canDismissMenu)
        ui.alertWillOpen()
        #expect(!ui.canDismissMenu)
        ui.alertDidClose(); ui.setMenuOpen(false)
        #expect(!ui.canDismissMenu)
    }

    @Test func anOpenMenuOrAlertBlocksEverything() {
        let ui = guarded([window(7)])
        ui.setMenuOpen(true)
        #expect(!ui.allows(x: 900, y: 900))
        ui.setMenuOpen(false)
        ui.alertWillOpen(); ui.alertWillOpen(); ui.alertDidClose()
        #expect(!ui.allows(x: 10, y: 10))
        ui.alertDidClose()
        #expect(ui.allows(x: 10, y: 10))
    }
}
