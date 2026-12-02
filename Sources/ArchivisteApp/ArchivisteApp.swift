import SwiftUI

/// A menu bar app: closing its window must not quit it.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Opens the main window; set by the App, which holds SwiftUI's openWindow.
    var open: () -> Void = {}

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Opening the app again (Finder, Spotlight, Raycast, the Dock) shows its window: the way
    /// back when both the menu bar icon and the Dock icon are hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        open()
        return false
    }

    /// Set by an explicit "Quit Archiviste" (menu bar icon): no question then.
    static var quitting = false

    /// ⌘Q on a menu bar app usually means "close this", rarely "stop watching my folders": ask
    /// (or do what was chosen once and for all). A quit sent by the system (logout, the Dock's
    /// Quit, `osascript`) arrives as an Apple event and goes through untouched.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let event = NSAppleEventManager.shared().currentAppleEvent
        if Self.quitting || event?.eventID == kAEQuitApplication { return .terminateNow }
        switch Presence.onQuit {
        case .quit: return .terminateNow
        case .background:
            Presence.goBackground()
            return .terminateCancel
        case .ask:
            let alert = NSAlert()
            alert.messageText = String(localized: "Quit Archiviste?")
            alert.informativeText = String(localized: """
                In the background, it keeps watching your folders, with no window. \
                If it quits, it catches up at the next launch on whatever arrived in the meantime.
                """)
            alert.addButton(withTitle: String(localized: "Keep Running"))
            alert.addButton(withTitle: String(localized: "Quit"))
            alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "Don’t ask again (can be changed in Settings › General)")
            let answer = alert.runModal()
            let remember = alert.suppressionButton?.state == .on
            switch answer {
            case .alertFirstButtonReturn:
                if remember { Presence.onQuit = .background }
                Presence.goBackground()
                return .terminateCancel
            case .alertSecondButtonReturn:
                if remember { Presence.onQuit = .quit }
                return .terminateNow
            default:
                return .terminateCancel
            }
        }
    }
}

@main
struct ArchivisteApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel
    @State private var status: StatusItem
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    init() {
        Legacy.migrate()
        Presence.register()
        let model = AppModel()
        _model = State(initialValue: model)
        _status = State(initialValue: StatusItem(model: model))
    }

    var body: some Scene {
        // The menu bar icon's menu opens the main window; Settings… the Settings window.
        let _ = status.open = { [openWindow] in openWindow(id: MainWindow.id) }
        let _ = delegate.open = { [status] in status.show(nil) }
        let _ = status.openSettings = { [openSettings] in openSettings() }

        Window("Archiviste", id: MainWindow.id) {
            MainWindow().environment(model)
        }
        .defaultSize(width: 1180, height: 720)
        // `-openAtLaunch YES` on the command line opens it right away (handy to look at a build).
        .defaultLaunchBehavior(UserDefaults.standard.bool(forKey: "openAtLaunch") ? .presented : .suppressed)
        .restorationBehavior(.disabled)
        .commands { AppCommands(model: model) }

        Settings {
            SettingsWindow().environment(model)
        }
    }
}
