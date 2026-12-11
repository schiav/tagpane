import Foundation
import UserNotifications

/// Posts the "iPad desconectou" notification with a "Trazer janelas" button (P53b).
/// The notification permission is requested the first time a notice is about to be shown, never at launch.
@MainActor
final class DisconnectNotifier: NSObject, UNUserNotificationCenterDelegate {
    nonisolated static let categoryID = "com.schiav.tagpane.ipad-dropped"
    nonisolated static let bringActionID = "com.schiav.tagpane.bring-windows"

    /// Runs on the main actor when the user clicks "Trazer janelas".
    var onBringWindows: @MainActor () -> Void = {}

    /// UNUserNotificationCenter needs a real bundle; `swift run` binaries have none.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleURL.pathExtension == "app" ? UNUserNotificationCenter.current() : nil
    }

    /// Registers the category and the delegate. Does not prompt.
    func prepare() {
        guard let center else { return }
        center.delegate = self
        let bring = UNNotificationAction(identifier: Self.bringActionID, title: "Trazer janelas", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.categoryID, actions: [bring], intentIdentifiers: [], options: []),
        ])
    }

    func post() {
        guard let center else { return }
        Task { @MainActor in
            // Asks only while the status is undetermined; afterwards it just returns the stored answer.
            guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
            let content = UNMutableNotificationContent()
            content.title = "O iPad desconectou"
            content.body = "Janelas que ficaram na tela do iPad podem estar fora de alcance."
            content.categoryIdentifier = Self.categoryID
            // One per drop: the same identifier replaces a stale one.
            let request = UNNotificationRequest(identifier: "ipad-dropped", content: content, trigger: nil)
            try? await center.add(request)
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let isBring = response.actionIdentifier == Self.bringActionID
        Task { @MainActor in
            if isBring { self.onBringWindows() }
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner])
    }
}
