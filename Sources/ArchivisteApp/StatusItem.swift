import AppKit
import Observation
import UniformTypeIdentifiers

/// The menu bar icon. A click shows its menu, rebuilt each time it opens (a new version first,
/// as in Blablabla); files dropped on it are renamed.
/// AppKit, because a SwiftUI MenuBarExtra can't take dropped files.
@MainActor
final class StatusItem: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let model: AppModel
    /// Opens the main window; set by the App, which holds SwiftUI's openWindow.
    var open: () -> Void = {}
    /// Opens the Settings window; set by the App, which holds SwiftUI's openSettings.
    var openSettings: () -> Void = {}

    init(model: AppModel) {
        self.model = model
        super.init()
        guard let button = item.button else { return }
        let menu = NSMenu()
        menu.delegate = self
        // An item with a target and an action is enabled unless the menu reads isEnabled.
        menu.autoenablesItems = false
        item.menu = menu
        button.toolTip = String(localized: "Archiviste · drop files here")
        // Files dropped on the icon: the status item's window forwards drags to its delegate. A
        // view laid over the button would break ⌘-dragging the icon along the menu bar.
        button.window?.registerForDraggedTypes([.fileURL])
        button.window?.delegate = self
        track()
        item.isVisible = Presence.showInMenuBar
        var dock = Presence.dock
        if dock == .always { Presence.applyDock(windowOpen: false) }
        // The settings apply at once, whoever changes them (the General page, `defaults write`).
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.item.isVisible != Presence.showInMenuBar { self.item.isVisible = Presence.showInMenuBar }
                if dock != Presence.dock {
                    dock = Presence.dock
                    Presence.applyDock()
                }
            }
        }
    }

    /// The icon follows the state: busy, paused, idle.
    private func track() {
        Task { [weak self, model] in
            let symbols = Observations {
                model.isBusy || model.isTidying ? "arrow.triangle.2.circlepath"
                    : model.paused ? "pause.circle" : "doc.text.magnifyingglass"
            }
            for await symbol in symbols {
                self?.item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Archiviste")
            }
        }
    }

    func show(_ section: AppSection?) {
        if let section { model.section = section }
        // After the status item's own event, so the activation is not lost in the click.
        DispatchQueue.main.async { [self] in
            // Cooperative activation alone is refused when another app is active; the click on
            // our icon is the user asking for us, so take the focus.
            NSApp.activate(ignoringOtherApps: true)
            if let window = NSApp.windows.first(where: \.isMainWindow) {
                // Already open (behind other apps, on another desktop, minimized): bring it here.
                window.collectionBehavior.insert(.moveToActiveSpace)
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            } else {
                open()
            }
        }
    }

    /// The Settings window, in front: a menu bar app is not active by itself.
    func showSettings() {
        DispatchQueue.main.async { [self] in
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let updater = model.updater
        // A version found by the automatic check comes first, where it is seen.
        if updater.available != nil {
            let install = entry(updater.menuTitle, "", symbol: "arrow.down.circle") { updater.checkFromMenu() }
            install.isEnabled = updater.menuEnabled
            menu.addItem(install)
            menu.addItem(.separator())
        }
        menu.addItem(entry(String(localized: "Open Archiviste"), "0", symbol: "macwindow") { [weak self] in self?.show(nil) })
        menu.addItem(entry(String(localized: "Tidy Up Now"), "", symbol: "tray.and.arrow.down") { [weak self] in
            self?.model.tidyNow()
            self?.show(.activity)
        })
        let pause = model.paused
            ? entry(String(localized: "Resume"), "", symbol: "play.circle") { [weak self] in self?.model.paused = false }
            : entry(String(localized: "Pause"), "", symbol: "pause.circle") { [weak self] in self?.model.paused = true }
        menu.addItem(pause)
        menu.addItem(.separator())
        menu.addItem(entry(String(localized: "Rules…"), "", symbol: "list.bullet") { [weak self] in self?.show(.rules) })
        menu.addItem(entry(String(localized: "Settings…"), ",", symbol: "gearshape") { [weak self] in self?.showSettings() })
        menu.addItem(.separator())
        menu.addItem(entry(String(localized: "About Archiviste"), "", symbol: "info.circle") { About.show() })
        if updater.available == nil {
            let check = entry(updater.menuTitle, "", symbol: "arrow.triangle.2.circlepath") { updater.checkFromMenu() }
            check.isEnabled = updater.menuEnabled
            menu.addItem(check)
        }
        menu.addItem(entry(String(localized: "Archiviste Help"), "", symbol: "questionmark.circle") {
            NSWorkspace.shared.open(About.readme)
        })
        menu.addItem(.separator())
        menu.addItem(entry(String(localized: "Quit Archiviste"), "q", symbol: "power") {
            AppDelegate.quitting = true
            NSApp.terminate(nil)
        })
    }

    private final class Action: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
    }

    private func entry(_ title: String, _ key: String, symbol: String,
                       _ action: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(runItem(_:)), keyEquivalent: key)
        item.target = self
        item.representedObject = Action(action)
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    @objc private func runItem(_ sender: NSMenuItem) { (sender.representedObject as? Action)?.run() }
}

/// Files dropped on the menu bar icon are renamed.
extension StatusItem: NSWindowDelegate, NSDraggingDestination {
    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        item.button?.highlight(true)
        return .copy
    }

    func draggingExited(_ sender: NSDraggingInfo?) { item.button?.highlight(false) }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        item.button?.highlight(false)
        let urls = sender.draggingPasteboard.fileURLs
        guard !urls.isEmpty else { return false }
        model.add(urls)
        show(.activity)
        return true
    }
}
