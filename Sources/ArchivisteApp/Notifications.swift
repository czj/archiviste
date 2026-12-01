import AppKit
import UserNotifications

/// The notifications for files renamed in watched folders: a click shows the file in the
/// Finder, and Annuler puts its old name back without opening the app. Also the one for a new
/// version (Updater): Installer installs it, a click checks again and offers the latest.
final class Notifications: NSObject, UNUserNotificationCenterDelegate {
    nonisolated static let renamed = "renamed"
    nonisolated static let entry = "entry"
    nonisolated static let update = "update"
    nonisolated static let version = "version"
    private static let undoAction = "undo"
    private static let revealAction = "reveal"
    private static let installAction = "install"

    private weak var model: AppModel?

    @MainActor func start(model: AppModel) {
        self.model = model
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.renamed,
                actions: [
                    UNNotificationAction(identifier: Self.undoAction, title: String(localized: "undo-rename", defaultValue: "Annuler",
                                                                                         comment: "Undo a rename (not Cancel)")),
                    UNNotificationAction(identifier: Self.revealAction, title: String(localized: "Afficher dans le Finder")),
                ],
                intentIdentifiers: []),
            UNNotificationCategory(
                identifier: Self.update,
                actions: [UNNotificationAction(identifier: Self.installAction, title: String(localized: "Installer"))],
                intentIdentifiers: []),
        ])
        center.requestAuthorization(options: [.alert]) { _, _ in }
    }

    /// Also while the app is in front: the window may be on another page.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        if let version = info[Self.version] as? String {
            await MainActor.run {
                guard let model else { return }
                switch action {
                case Self.installAction: model.updater.installNow(version)
                // Checked again: a later version may be out by now, or this one installed.
                case UNNotificationDefaultActionIdentifier: model.updater.checkFromMenu()
                default: break
                }
            }
            return
        }
        let id = info[Self.entry] as? String
        await MainActor.run {
            guard let model, let entry = model.recent.first(where: { $0.id.uuidString == id }) else { return }
            switch action {
            case Self.undoAction: model.undo(entry)
            case UNNotificationDefaultActionIdentifier, Self.revealAction: model.reveal(entry.url)
            default: break
            }
        }
    }
}
