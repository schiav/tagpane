import AppKit

/// Closes Tagpane's own menu from any thread, choosing no item.
@MainActor
final class MenuDismisser {
    private let menu: NSMenu
    init(menu: NSMenu) { self.menu = menu }

    /// Through the run loop, not the main dispatch queue: the queue stalls if the menu was opened from a block in it.
    nonisolated func dismiss() {
        RunLoop.main.perform(inModes: [.common, .eventTracking]) {
            MainActor.assumeIsolated { self.menu.cancelTracking() }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}
