import AppKit
import MonitorCore
import SwiftUI

/// Owns the two windows (one instance each; reopening just brings the existing one forward).
@MainActor
final class PreferencesWindows {
    private let model: PreferencesModel
    private var preferences: NSWindow?
    private var firstSteps: NSWindow?

    /// Called when either window becomes key (opened or refocused).
    var onFocus: (() -> Void)?
    private var focusObserver: NSObjectProtocol?

    init(model: PreferencesModel) {
        self.model = model
        focusObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let window,
                      window === self.preferences || window === self.firstSteps else { return }
                self.onFocus?()
            }
        }
    }

    func showPreferences() {
        if preferences == nil {
            preferences = makeWindow(title: Strings.current(.prefsTitle), content: PreferencesRoot(model: model), resizable: true)
        }
        bringForward(preferences)
    }

    func showFirstSteps() {
        if firstSteps == nil {
            firstSteps = makeWindow(
                title: Strings.current(.rowFirstSteps),
                content: FirstStepsView(model: model) { [weak self] in self?.firstSteps?.close() },
                resizable: false)
        }
        bringForward(firstSteps)
    }

    private func makeWindow<V: View>(title: String, content: V, resizable: Bool) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.styleMask = resizable ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func bringForward(_ window: NSWindow?) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
