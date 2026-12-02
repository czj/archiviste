import ArchivisteCore
import QuickLook
import SwiftUI

/// The main window's pages, in sidebar order.
enum AppSection: String, CaseIterable, Identifiable {
    case activity, rules, folders
    var id: Self { self }

    var title: String {
        switch self {
        case .activity: String(localized: "Activity")
        case .rules: String(localized: "Rules")
        case .folders: String(localized: "Folders")
        }
    }

    var icon: String {
        switch self {
        case .activity: "clock.arrow.circlepath"
        case .rules: "line.3.horizontal.decrease.circle"
        case .folders: "folder"
        }
    }

    /// One color per page, as in the system's own sidebars: easier to find at a glance.
    var tint: Color {
        switch self {
        case .activity: .blue
        case .rules: .purple
        case .folders: .orange
        }
    }

    /// ⌘1 … ⌘3
    var key: KeyEquivalent { KeyEquivalent(Character(String((Self.allCases.firstIndex(of: self) ?? 0) + 1))) }
}

/// The work in one window: a sidebar of pages, the page on the right. Preferences are in
/// their own Settings window (⌘,).
/// The menu bar icon's menu opens it ("Open Archiviste"); files dropped on the icon land in it.
struct MainWindow: View {
    @Environment(AppModel.self) private var model
    @AppStorage("rulesTester") private var rulesTester = false
    @State private var columns = NavigationSplitViewVisibility.all
    /// The sidebar was hidden to make room for the rule tester: shown again when it goes.
    @State private var hidSidebar = false
    @State private var width = 0.0
    /// What the sidebar takes when shown (its ideal width).
    private let sidebarWidth = 230.0
    @AppStorage(RulesPane.testerWidthKey) private var testerWidth = 300.0

    /// The Rules page at its narrowest, the inspector's divider, the tester at its widest:
    /// it fits without the sidebar.
    static let minWidth = RulesPane.minWidth + 1 + RulesPane.testerMaxWidth

    /// The Rules page with its tester, in a window too narrow for the sidebar as well: one of
    /// them gives way. Four columns squeezed to their minimum would hide the editor under the tester.
    /// The tester counts at least its minimum width: it never opens narrower.
    private var crowded: Bool {
        model.section == .rules && rulesTester && width > 0
            && width < sidebarWidth + RulesPane.comfortableWidth + 1 + max(testerWidth, RulesPane.testerMinWidth)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(selection: Binding(get: { model.section }, set: { if let s = $0 { model.section = s } })) {
                Section("Archiviste") {
                    ForEach(AppSection.allCases) { section in
                        Label {
                            Text(section.title)
                        } icon: {
                            // White on the selection's accent fill, where a blue icon would vanish.
                            Image(systemName: section.icon)
                                .foregroundStyle(section == model.section ? Color.white : section.tint)
                        }
                        .badge(badge(section))
                        .tag(section)
                    }
                }
                let inboxes = model.settings.watchedFolders
                if !inboxes.isEmpty {
                    Section("Inboxes") {
                        ForEach(inboxes) { InboxRow(folder: $0, paused: model.paused) }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
            .safeAreaInset(edge: .bottom, spacing: 0) { status }
        } detail: {
            Group {
                switch model.section {
                case .activity: ActivityPane()
                case .rules: RulesPane()
                case .folders: FoldersPane()
                }
            }
            .navigationTitle(model.section.title)
        }
        // Shortcuts (⌘1…⌘3, ⇧⌘R…) live in the menus: AppCommands.
        // By default a menu bar app has no Dock icon nor menu bar; while this window is open it
        // gets both, so ⌘Tab finds it and Edit › Undo shows (Settings › General changes that).
        // Back to menu bar only when the window really closes: onDisappear also fires when it is
        // merely hidden or changes space, which would leave a visible window that can't be activated.
        .onAppear { Presence.applyDock(windowOpen: true) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard (note.object as? NSWindow)?.isMainWindow == true else { return }
            Presence.applyDock(windowOpen: Presence.settingsIsOpen)
        }
        .frame(minWidth: Self.minWidth, minHeight: 540)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        .onChange(of: crowded, initial: true) { _, crowded in
            if crowded, columns != .detailOnly {
                columns = .detailOnly
                hidSidebar = true
            } else if !crowded, hidSidebar {
                columns = .all
                hidSidebar = false
            }
        }
        // The sidebar shown again by hand (toolbar button, ⌃⌘S) where there is no room for both:
        // the tester closes (⌥⌘T brings it back, and the sidebar steps aside again).
        .onChange(of: columns) { _, now in
            guard now != .detailOnly else { return }
            hidSidebar = false
            if crowded { rulesTester = false }
        }
    }

    /// Files waiting or proposed; rules that can't work, with a warning sign so the number
    /// doesn't read as a total.
    private func badge(_ section: AppSection) -> Text? {
        switch section {
        case .activity:
            let n = model.items.count { $0.phase.isPending || $0.phase == .proposed }
            return n > 0 ? Text("\(n)") : nil
        case .rules:
            let n = model.rules.count { !$0.isUsable }
            return n > 0 ? Text("\(Image(systemName: "exclamationmark.triangle.fill")) \(n)").foregroundStyle(.orange) : nil
        case .folders:
            return nil
        }
    }

    /// Model state, today's count and the pause switch, on a glass card under the sidebar.
    private var status: some View {
        let today = model.recent.count { Calendar.current.isDateInToday($0.date) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                switch model.engineState {
                case .loading:
                    ProgressView().controlSize(.mini)
                    Text("Loading the model…")
                case .ready:
                    Image(systemName: "apple.intelligence").foregroundStyle(.tint)
                    Text("Model ready, on device")
                case .unavailable(let why):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(why)
                }
            }
            .font(.subheadline)
            .lineLimit(2)
            HStack {
                PauseButton()
                Spacer(minLength: 6)
                if today > 0 {
                    Text("\(today) today")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .help("Files renamed or filed today")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 10).padding(.bottom, 10)
    }
}

/// A watched folder in the sidebar: its state at a glance, a click opens it in the Finder.
private struct InboxRow: View {
    @Environment(AppModel.self) private var model
    let folder: UserConfig.Folder
    let paused: Bool

    var body: some View {
        let live = folder.enabled && !paused
        let (state, color): (String, Color) =
            !folder.enabled ? (String(localized: "Disabled"), .secondary)
            : paused ? (String(localized: "Paused"), .orange)
            : folder.relay != nil ? (String(localized: "Relay to \(folder.relay?.lastPathComponent ?? "")"), .green)
            : folder.usesModel ? (String(localized: "Rules, Then the Model"), .green)
            : (String(localized: "Rules only"), .green)
        Button { NSWorkspace.shared.open(folder.url) } label: {
            Label {
                Text(folder.name).lineLimit(1).truncationMode(.middle)
            } icon: {
                Image(systemName: folder.relay != nil ? "arrow.forward.circle" : "tray.and.arrow.down")
                    .foregroundStyle(live ? Color.accentColor : .secondary)
            }
            .badge(Text(Image(systemName: "circle.fill")).font(.system(size: 7)).foregroundStyle(color))
            .opacity(folder.enabled ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .selectionDisabled()
        .help("\(folder.path) · \(state)")
        .accessibilityValue(state)
        .contextMenu {
            Button("Open in Finder") { NSWorkspace.shared.open(folder.url) }
            Button("Folder settings…") { model.section = .folders }
        }
    }
}

/// Files in progress, then everything renamed or filed lately.
struct ActivityPane: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var targeted = false
    /// History rows picked (click, ⇧/⌘-click): Espace previews them, the context menu acts on them.
    @State private var selection: Set<RecentEntry.ID> = []
    @State private var preview: URL?
    @State private var confirmClear = false

    var body: some View {
        // Each read below filters the items: once per redraw.
        let batch = model.batch, history = history
        let busy = batch.contains { $0.phase.isPending }
        List(selection: $selection) {
            Section {
                DropZone(targeted: targeted)
                    .listRowSeparator(.hidden)
                    .selectionDisabled()
            }
            if let scan = model.tidyScan {
                Section {
                    TidyBanner(scan: scan).listRowSeparator(.hidden).selectionDisabled()
                    ForEach(model.tidyItems.filter { $0.phase != .waiting }) { ItemCard(item: $0).listRowSeparator(.hidden).selectionDisabled() }
                } header: {
                    Text("Tidy Up Now")
                }
            }
            if !batch.isEmpty {
                Section {
                    ForEach(batch) { ItemCard(item: $0).listRowSeparator(.hidden).selectionDisabled() }
                } header: {
                    HStack {
                        Text(busy ? String(localized: "In Progress · \(batch.count { !$0.phase.isPending }) of \(batch.count)")
                                  : String(localized: "Last Batch"))
                        Spacer()
                        if busy {
                            Button("Stop", systemImage: "stop.fill") { model.stop() }
                        } else {
                            Button("Clear", systemImage: "xmark.circle") { model.clear() }
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
            Section {
                if history.isEmpty {
                    Text(query.isEmpty ? String(localized: "Nothing renamed yet.")
                                       : String(localized: "No file contains “\(query)”."))
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
                ForEach(history) { entry in
                    HistoryRow(entry: entry).tag(entry.id)
                }
            } header: {
                HStack {
                    Text("History · \(model.recent.count) files")
                    Spacer()
                    if !model.recent.isEmpty {
                        Button("Clear History…", systemImage: "trash") { confirmClear = true }
                            .buttonStyle(.bordered)
                            .help("Empty this list: the files stay where they are")
                    }
                }
            }
        }
        .confirmationDialog("Clear the history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) {
                model.recent = []
                selection = []
            }
        } message: {
            Text("The files stay where they are, under their new name, and their originals in the backups. Only the option to undo them from here goes away.")
        }
        .listStyle(.inset)
        .contextMenu(forSelectionType: RecentEntry.ID.self) { ids in
            HistoryMenu(entries: model.recent.filter { ids.contains($0.id) }, preview: $preview)
        } primaryAction: { ids in
            for entry in model.recent where ids.contains(entry.id) { NSWorkspace.shared.open(entry.url) }
        }
        // Espace: Quick Look, as in the Finder; ↑/↓ then move through the previews.
        .onKeyPress(.space) {
            guard let entry = history.first(where: { selection.contains($0.id) }) else { return .ignored }
            preview = preview == nil ? entry.url : nil
            return .handled
        }
        .quickLookPreview($preview, in: history.filter { selection.count < 2 || selection.contains($0.id) }.map(\.url))
        .onPasteCommand(of: [.fileURL]) { _ in model.paste() }  // ⌘V: copied files from the Finder
        .searchable(text: $query, placement: .toolbar, prompt: "Name, old name, rule…")
        .searchFocused($searching)
        .focusedSceneValue(\.search, $searching)
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        } isTargeted: { targeted = $0 }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Tidy Up Now", systemImage: "tray.and.arrow.down") { model.tidyNow() }
                    .disabled(model.isTidying || !model.settings.watchedFolders.contains(where: \.enabled))
                    .help("Run the rules over the files already in the watched folders, with a preview before filing (⇧⌘R)")
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                Button("Choose Files…", systemImage: "plus") { model.chooseFiles() }
                    .help("Choose files to rename (⌘O)")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Show Backups", systemImage: "archivebox") { model.showBackups() }
                    .help("Open the originals folder")
            }
        }
    }

    private var history: [RecentEntry] {
        guard !query.isEmpty else { return model.recent }
        return model.recent.filter { [$0.newName, $0.oldName, $0.rule ?? "", $0.path].joined(separator: "\n").localizedStandardContains(query) }
    }
}

/// The pass over the files already there: progress, then what it found and "Tout ranger".
private struct TidyBanner: View {
    @Environment(AppModel.self) private var model
    let scan: AppModel.TidyScan

    var body: some View {
        let items = model.tidyItems
        let ready = items.count { $0.phase == .proposed }
        let reading = items.count(where: \.phase.isPending)
        let tidying = reading > 0
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: tidying ? "magnifyingglass" : ready > 0 ? "tray.full.fill" : "checkmark.circle.fill")
                .font(.system(size: 26))
                .foregroundStyle(tidying ? Color.accentColor : ready > 0 ? .orange : .green)
                .symbolEffect(.pulse, isActive: tidying)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(tidying ? String(localized: "Reading files… \(reading) left")
                     : ready > 0 ? String(localized: "\(ready) files ready to file") : String(localized: "Nothing to file"))
                    .font(.headline)
                Text(details).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if tidying {
                Button("Stop") { model.tidyDismiss() }
            } else {
                Button("Close") { model.tidyDismiss() }
                    .help("Forget these proposals: the files stay where they are")
                if ready > 0 {
                    Button("File All (\(ready))") { model.tidyAll() }
                        .buttonStyle(.borderedProminent)
                        .help("File each one as proposed below (⌘↩). Each can still be undone.")
                }
            }
        }
        .buttonStyle(.bordered)
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    private var details: String {
        let folders = (scan.folders + scan.dated).formatted(.list(type: .and))
        var parts = [String(localized: "\(scan.scanned) files in \(folders)")]
        if scan.relayed > 0 { parts.append(String(localized: "\(scan.relayed) passed on by a relay folder")) }
        if scan.noRule > 0 { parts.append(String(localized: "\(scan.noRule) without a rule, left in place")) }
        if scan.alreadyHandled > 0 { parts.append(String(localized: "\(scan.alreadyHandled) already handled or in place")) }
        return parts.joined(separator: " · ")
    }
}

private struct HistoryRow: View {
    let entry: RecentEntry

    var body: some View {
        let url = entry.url
        HStack(spacing: 12) {
            FileBadge(ext: url.pathExtension)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.newName).lineLimit(1).truncationMode(.middle)
                Text("was “\(entry.oldName)”").font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 3) {
                if let rule = entry.rule {
                    Label(rule, systemImage: "line.3.horizontal.decrease").lineLimit(1)
                } else {
                    Label("Model", systemImage: "apple.intelligence")
                }
                Text(entry.date.formatted(.relative(presentation: .named)))
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        // Separators from edge to edge: by default they start at the last text's leading edge,
        // the right-hand column here, at a different place on every row.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        // Drag the file itself out: to the Finder, a mail, a web upload.
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .help(entry.path)
    }
}

/// Right-click on history rows (the one clicked, or all those selected).
private struct HistoryMenu: View {
    @Environment(AppModel.self) private var model
    let entries: [RecentEntry]
    @Binding var preview: URL?

    var body: some View {
        let urls = entries.map(\.url)
        if !entries.isEmpty {
            Button("Open") { urls.forEach { NSWorkspace.shared.open($0) } }
            Button("Quick Look (Space)") { preview = urls.first }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
            ShareLink(items: urls) { Text("Share…") }
            Divider()
            Button("Copy Name") { copy(entries.map(\.newName)) }
            Button("Copy Path") { copy(entries.map(\.path)) }
            if let entry = entries.first, entries.count == 1 {
                Divider()
                Button("Create Rule for This Kind of File…") {
                    model.makeRule(from: entry.url, originalName: entry.oldName)
                }
            }
            Divider()
            Button(entries.count == 1 ? String(localized: "Undo Rename")
                                      : String(localized: "Undo These \(entries.count) Renames")) {
                entries.forEach(model.undo)
            }
            .help("Restore the original name and folder")
        }
    }

    private func copy(_ lines: [String]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }
}

extension MainWindow {
    static let id = "main"
}

extension OpenWindowAction {
    /// Brings the main window to the front on a page (a menu bar app is not active by itself).
    @MainActor func main(_ section: AppSection? = nil, model: AppModel) {
        if let section { model.section = section }
        NSApp.activate()
        callAsFunction(id: MainWindow.id)
    }
}
