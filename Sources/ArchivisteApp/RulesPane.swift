import ArchivisteCore
import SwiftUI
import UniformTypeIdentifiers

/// Filing rules, a page of the main window: a searchable list (first match wins, drag to reorder),
/// the selected rule's editor, and a tester in the inspector that tells which rule takes a file.
///
/// Keyboard: the menus (AppCommands) for ⌘N, ⌘D, ⌥⌘↑/↓, ⌘F, ⌥⌘T, ⌥⌘O; here ⌫ delete,
/// Espace on/off, ⌘Z / ⇧⌘Z undo and redo.
struct RulesPane: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undo
    @AppStorage("rulesSort") private var sort = RuleSort.priority
    @AppStorage("rulesTester") private var showTester = false
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var tester = Tester()

    /// Minimum widths, which the main window's own minimum adds up: nothing gets clipped.
    static let listMinWidth = 200.0
    static let editorMinWidth = 330.0
    /// The editor's width before the list starts giving up its own.
    static let editorComfortableWidth = 440.0
    /// List, divider, editor.
    static let minWidth = listMinWidth + 1 + editorMinWidth
    static let comfortableWidth = 260 + 1 + editorComfortableWidth
    static let testerMinWidth = 250.0
    static let testerMaxWidth = 410.0
    /// The tester's width as last seen, under this key: the main window makes room for it.
    static let testerWidthKey = "rulesTesterWidth"

    var body: some View {
        // The width offered, not the one taken: a list wider than the room would only report its own.
        GeometryReader { space in
            HStack(spacing: 0) {
                sidebar.frame(width: shownListWidth(in: space.size.width))
                Divider().overlay { resizeHandle(in: space.size.width) }
                detail.frame(minWidth: Self.editorMinWidth, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .inspector(isPresented: $showTester) {
            TesterPanel(tester: tester, run: run)
                .inspectorColumnWidth(min: Self.testerMinWidth, ideal: 300, max: Self.testerMaxWidth)
        }
        .navigationSubtitle("\(model.rules.count) rules · by name, then by content: the first match wins")
        .searchable(text: $query, placement: .toolbar, prompt: "Name, folder, phrase…")
        .searchFocused($searching)
        .toolbar { toolbar }
        .focusedSceneValue(\.rules, commands)
        .focusedSceneValue(\.search, $searching)
        .onChange(of: undo, initial: true) { model.rulesUndo = $1 }  // every change to the rules goes there
        .task(id: model.pendingNewRule) {
            guard model.pendingNewRule else { return }
            model.pendingNewRule = false
            add()
        }
        // Drop a file anywhere on the window to see which rule takes it.
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            run(url)
            return true
        } isTargeted: { tester.targeted = $0 }
        .task(id: model.pendingTest) {
            guard let url = model.pendingTest else { return }
            model.pendingTest = nil
            run(url)
        }
    }

    // MARK: Sidebar

    /// The list's width, dragged from its edge and kept across launches: what it gets when there
    /// is room. A narrower window (or the tester opening) takes it back, down to its minimum,
    /// before the editor goes under a comfortable width.
    @AppStorage("rulesListWidth") private var listWidth = 310.0
    @State private var dragStartWidth: Double?

    private func maxListWidth(in room: Double) -> Double {
        min(720, max(Self.listMinWidth, room - Self.editorComfortableWidth - 1))
    }

    private func shownListWidth(in room: Double) -> Double {
        min(max(listWidth, Self.listMinWidth), maxListWidth(in: room))
    }

    private func resizeHandle(in room: Double) -> some View {
        Color.clear
            .frame(width: 9)
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let start = dragStartWidth ?? shownListWidth(in: room)
                    dragStartWidth = start
                    listWidth = min(max(start + drag.translation.width, Self.listMinWidth), maxListWidth(in: room))
                }
                .onEnded { _ in dragStartWidth = nil })
            .onTapGesture(count: 2) { listWidth = 310 }  // double-click: back to the default
            .help("Drag to widen the list · double-click: default width")
    }

    private var sidebar: some View {
        @Bindable var model = model
        let shown = shown
        return List(selection: $model.selectedRuleID) {
            if let error = model.rulesError {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.subheadline)
            }
            if shown.isEmpty, !query.isEmpty {
                Text("No rule contains “\(query)”").foregroundStyle(.secondary)
            }
            switch sort {
            case .priority where query.isEmpty:
                ForEach(shown, id: \.rule.id) { row($0.rule, rank: $0.rank) }
                    .onMove { from, to in model.changeRules(String(localized: "Move")) { $0.move(fromOffsets: from, toOffset: to) } }
            case .priority, .name:
                ForEach(shown, id: \.rule.id) { row($0.rule, rank: $0.rank) }
            case .folder:
                let groups = Dictionary(grouping: shown) { RuleStyle.folderKey($0.rule) }
                ForEach(groups.keys.sorted(), id: \.self) { key in
                    let rows = groups[key]!  // already by rank: grouping keeps the order of `shown`
                    Section {
                        ForEach(rows, id: \.rule.id) { row($0.rule, rank: $0.rank) }
                    } header: {
                        HStack(spacing: 6) {
                            Image(systemName: rows[0].rule.folder.isEmpty ? "mappin" : "folder.fill")
                                .foregroundStyle(RuleStyle.color(rows[0].rule))
                            Text(RuleStyle.folderTitle(rows[0].rule))
                            Spacer()
                            Text(rows.count, format: .number).monospacedDigit().foregroundStyle(.tertiary)
                        }
                        .help(rows[0].rule.folder)
                    }
                }
            }
        }
        .onDeleteCommand(perform: delete)
        .onKeyPress(.space) {
            guard let selection else { return .ignored }
            toggle(selection)
            return .handled
        }
        .animation(.snappy, value: model.rules.map(\.id))
    }

    /// (rule, its priority) in display order, filtered by the search.
    private var shown: [(rule: Rule, rank: Int)] {
        let all = model.rules.enumerated().map { (rule: $1, rank: $0 + 1) }
            .filter { query.isEmpty || RuleStyle.searchText($0.rule).localizedStandardContains(query) }
        switch sort {
        case .priority: return all
        case .name: return all.sorted { $0.rule.label.localizedStandardCompare($1.rule.label) == .orderedAscending }
        case .folder:
            return all.map { (key: RuleStyle.folderKey($0.rule), row: $0) }
                .sorted { ($0.key, $0.row.rank) < ($1.key, $1.row.rank) }
                .map(\.row)
        }
    }

    /// The destination, unless the name already says it (or the section does): then what the rule looks for.
    private func subtitle(_ rule: Rule) -> String {
        let folder = RuleStyle.folderTitle(rule)
        if sort != .folder, !rule.label.localizedStandardContains(folder) {
            return rule.folder.isEmpty ? String(localized: "stays in place") : String(localized: "→ \(folder)")
        }
        if !rule.contains.isEmpty {
            return String(localized: "contains \(rule.contains.map(RuleStyle.quoted).joined(separator: " + "))")
        }
        if !rule.site.isEmpty && rule.filename.isEmpty { return String(localized: "downloaded from \(rule.site)") }
        if rule.filename.isEmpty { return String(localized: "no condition") }
        return rule.nameMatch.map(RuleStyle.describe) ?? rule.filename
    }

    private func row(_ rule: Rule, rank: Int) -> some View {
        HStack(spacing: 10) {
            RuleIcon(rule: rule)
            VStack(alignment: .leading, spacing: 1) {
                Text(rule.label.isEmpty ? String(localized: "New Rule") : rule.label).lineLimit(1)
                Text(subtitle(rule))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if !rule.isUsable {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help(rule.hasCondition ? String(localized: "Invalid expression") : String(localized: "No condition: the rule never applies"))
            }
            if sort != .priority || !query.isEmpty {
                Text(verbatim: "#\(rank)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    .help("Rank: rules apply in order of priority")
            }
        }
        .padding(.vertical, 3)
        .opacity(rule.enabled ? 1 : 0.45)
        .tag(rule.id)
        .contextMenu {
            Button(rule.enabled ? String(localized: "Disable") : String(localized: "Enable")) { toggle(rule.id) }
            Button("Duplicate") { duplicate(rule.id) }
            Divider()
            Button("Move Up") { move(rule.id, by: -1) }.disabled(rank == 1)
            Button("Move Down") { move(rule.id, by: 1) }.disabled(rank == model.rules.count)
            if !rule.folder.isEmpty {
                Button("Show Folder in Finder") {
                    NSWorkspace.shared.open(UserConfig.expand(rule.folder))
                }
            }
            Divider()
            Button("Delete", role: .destructive) { delete(rule.id) }
        }
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        if let i = selectedIndex {
            let shown = model.rules[i]
            // Bound to the rule, not to its place: a late write (a field left as the rule is
            // deleted or moved) goes to it or nowhere, never to the rule now at that place.
            let rule = Binding<Rule>(
                get: { model.rules.indices.contains(i) && model.rules[i].id == shown.id ? model.rules[i]
                       : model.rules.first { $0.id == shown.id } ?? shown },
                set: { model.editRule(shown.id, $0) })
            RuleEditor(rule: rule, position: i + 1, count: model.rules.count,
                       move: { move(shown.id, by: $0) })
                .id(shown.id)
        } else {
            ContentUnavailableView {
                Label("No Rule Selected", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text("A rule files and renames a file based on its name or content, before the model sees it.")
            } actions: {
                Button("New Rule", action: add).buttonStyle(.borderedProminent)
                Button("Test a File…") { model.chooseTestFile() }.buttonStyle(.bordered)
            }
        }
    }

    // MARK: Toolbar and keys

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("New Rule", systemImage: "plus", action: add)
                .help("New rule, after the selected one (⌘N)")
            Button("Duplicate", systemImage: "plus.square.on.square") { selection.map(duplicate) }
                .disabled(selection == nil)
                .help("Duplicate the rule (⌘D)")
            Button("Delete", systemImage: "trash") { selection.map(delete) }
                .disabled(selection == nil)
                .help("Delete the rule (⌫, undo with ⌘Z)")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Picker("Sort By", selection: $sort) {
                    ForEach(RuleSort.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .help("Sort the list: rules still apply in order of priority")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Toggle(isOn: $showTester) {
                Label("Test", systemImage: "testtube.2")
            }
            .help("Test the rules on a file (⌥⌘T): drop it anywhere in the window")
        }
    }

    /// The Rules menu acts on the selection through this.
    private var commands: RulesCommands {
        let i = selectedIndex
        return RulesCommands(
            hasSelection: i != nil,
            selectionEnabled: i.map { model.rules[$0].enabled } ?? true,
            canMoveUp: i.map { $0 > 0 } ?? false,
            canMoveDown: i.map { $0 < model.rules.count - 1 } ?? false,
            showTester: $showTester,
            duplicate: { selection.map(duplicate) },
            toggle: { selection.map(toggle) },
            move: { step in selection.map { move($0, by: step) } },
            delete: { selection.map(delete) })
    }

    // MARK: Actions

    private var selection: Rule.ID? { model.selectedRuleID }
    private var selectedIndex: Int? { model.rules.firstIndex { $0.id == selection } }

    private func add() {
        let rule = Rule(name: String(localized: "New Rule"))
        let at = selectedIndex.map { $0 + 1 } ?? model.rules.count
        model.changeRules(String(localized: "New Rule")) { $0.insert(rule, at: at) }
        model.selectedRuleID = rule.id
        query = ""
    }

    private func duplicate(_ id: Rule.ID) {
        guard let i = model.rules.firstIndex(where: { $0.id == id }) else { return }
        var copy = model.rules[i]
        copy.id = UUID()
        copy.name = String(localized: "\(copy.label) (copy)")
        model.changeRules(String(localized: "Duplicate")) { $0.insert(copy, at: i + 1) }
        model.selectedRuleID = copy.id
    }

    private func delete() { selection.map(delete) }

    /// Deletes and selects the next rule, so ⌫ ⌫ ⌫ walks down the list.
    private func delete(_ id: Rule.ID) {
        guard let i = model.rules.firstIndex(where: { $0.id == id }) else { return }
        model.changeRules(String(localized: "Delete “\(model.rules[i].label)”")) { $0.remove(at: i) }
        if model.selectedRuleID == id {
            model.selectedRuleID = model.rules.indices.contains(i) ? model.rules[i].id : model.rules.last?.id
        }
    }

    private func toggle(_ id: Rule.ID) {
        guard let i = model.rules.firstIndex(where: { $0.id == id }) else { return }
        model.changeRules(model.rules[i].enabled ? String(localized: "Disable") : String(localized: "Enable")) { $0[i].enabled.toggle() }
    }

    private func move(_ id: Rule.ID, by step: Int) {
        guard let i = model.rules.firstIndex(where: { $0.id == id }), model.rules.indices.contains(i + step) else { return }
        model.changeRules(step < 0 ? String(localized: "Move Up") : String(localized: "Move Down")) { $0.swapAt(i, i + step) }
    }

    private func run(_ url: URL) {
        showTester = true
        tester.url = url
        tester.running = true
        Task {
            let result = await RuleTest.run(model.rules, url, readDate: model.readDate, sorted: model.settings.datedFolders)
            if tester.url == url {
                tester.result = result
                tester.running = false
            }
        }
    }
}

enum RuleSort: String, CaseIterable, Identifiable {
    case priority, folder, name
    var id: Self { self }
    var title: String {
        switch self {
        case .priority: String(localized: "Priority")
        case .folder: String(localized: "Destination Folder")
        case .name: String(localized: "Rule Name")
        }
    }
    var icon: String {
        switch self {
        case .priority: "list.number"
        case .folder: "folder"
        case .name: "textformat.abc"
        }
    }
}

/// Colors and labels shared by the sidebar, the editor and the tester.
enum RuleStyle {
    private static let palette: [Color] = [.blue, .purple, .pink, .orange, .teal, .green, .indigo, .mint, .cyan, .brown, .red, .yellow]

    /// One color per destination folder, stable from one launch to the next (hashValue is not).
    static func color(_ rule: Rule) -> Color {
        guard !rule.folder.isEmpty else { return .gray }
        let hash = rule.folder.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return palette[Int(hash % UInt32(palette.count))]
    }

    /// Sorted by folder name; the full path keeps two folders of the same name apart.
    static func folderKey(_ rule: Rule) -> String {
        rule.folder.isEmpty ? "" : URL(fileURLWithPath: rule.folder).lastPathComponent.lowercased() + "\u{0}" + rule.folder
    }

    static func folderTitle(_ rule: Rule) -> String {
        rule.folder.isEmpty ? String(localized: "In Place") : URL(fileURLWithPath: rule.folder).lastPathComponent
    }

    /// A phrase between the language's quotation marks: « … » in French, “…” in English.
    static func quoted(_ text: String) -> String { String(localized: "“\(text)”") }

    /// "name: “Facture” … “Power UP” · PDF"
    static func describe(_ match: NameMatch) -> String {
        var parts: [String] = []
        if !match.cleanWords.isEmpty {
            parts.append(String(localized: "name: \(match.cleanWords.map(quoted).joined(separator: " … "))"))
        }
        switch match.kind {
        case .any: break
        case .custom: parts.append(match.extensions.joined(separator: ", "))
        default: parts.append(match.kind.title)
        }
        return parts.joined(separator: " · ")
    }

    static func searchText(_ rule: Rule) -> String {
        ([rule.label, rule.folder, rule.filename, rule.rename, rule.from] + rule.contains + rule.tags).joined(separator: "\n")
    }
}

/// A small colored tile: the folder's color, a glyph for "by name" or "by content".
struct RuleIcon: View {
    let rule: Rule
    var size: CGFloat = 26

    var body: some View {
        let color = RuleStyle.color(rule)
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(color.gradient)
            .overlay {
                Image(systemName: rule.needsText ? "doc.text.magnifyingglass" : "textformat")
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .saturation(rule.enabled ? 1 : 0)
            .help(rule.needsText ? String(localized: "By content") : String(localized: "By name"))
            .accessibilityElement()
            .accessibilityLabel(rule.needsText ? String(localized: "By content") : String(localized: "By name"))
    }
}

// MARK: Tester

@Observable final class Tester {
    var url: URL?
    var result: RuleTest?
    var running = false
    var targeted = false
}

/// What the rules would do with one file.
struct RuleTest {
    var file: String
    var match: Rules.Match?
    var nameable: Bool
    /// Earlier rules whose name pattern fits but whose text is missing phrases.
    var nearMisses: [String]
    /// How the content conditions read it; nil when no rule looks at the content.
    var reading: RuleText.Reading?
    /// Where it was downloaded from (the Finder's "Provenance").
    var origins: [String] = []

    static func run(_ rules: [Rule], _ url: URL, readDate: Rules.DateReader?, sorted: [UserConfig.DatedFolder]) async -> RuleTest {
        let misses = await Rules.nearMisses(rules, for: url).map { i, rule, missing in
            String(localized: "Rule \(i + 1) “\(rule.label)”: missing \(missing.map(RuleStyle.quoted).joined(separator: ", "))")
        }
        var note: [String] = []
        if Marker.isMarked(url), let original = Marker.originalName(url) {
            note.append(String(localized: "Already handled by Archiviste (was “\(original)”): the app leaves it alone, only the archiviste --force command takes it again"))
        }
        var reading: RuleText.Reading?
        if rules.contains(where: { $0.enabled && $0.needsText }) { reading = await RuleText.reading(url) }
        return RuleTest(file: url.lastPathComponent, match: await Rules.firstMatch(rules, for: url, readDate: readDate, sorted: sorted),
                        nameable: Config.isSupported(url), nearMisses: note + misses, reading: reading,
                        origins: DownloadOrigin.addresses(url))
    }

    /// How the text was read, or why there is none.
    static func describe(_ r: RuleText.Reading) -> String {
        let n = r.text?.count ?? 0
        return switch r.source {
        case .pdfText: String(localized: "Content: PDF text (\(n) characters)")
        case .pdfOCR: String(localized: "Content: scanned PDF, read by OCR (\(n) characters)")
        case .imageOCR: String(localized: "Content: image read by OCR (\(n) characters)")
        case .document: String(localized: "Content: text document (\(n) characters)")
        case .spreadsheet: String(localized: "Content: spreadsheet (\(n) characters)")
        case .presentation: String(localized: "Content: presentation (\(n) characters)")
        case .iWork: String(localized: "Content: iWork document preview (\(n) characters)")
        case .plainText: String(localized: "Content: text file (\(n) characters)")
        case .unsupported: String(localized: "Content unreadable: a format with no text, only rules on the name or origin apply")
        case .empty: String(localized: "Content unreadable: no text found (blank page, iWork document saved without a preview…)")
        }
    }
}

private struct TesterPanel: View {
    @Environment(AppModel.self) private var model
    let tester: Tester
    let run: (URL) -> Void
    @AppStorage(RulesPane.testerWidthKey) private var width = 300.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                dropZone
                if let result = tester.result, let url = tester.url, !tester.running {
                    outcome(result, url: url)
                }
            }
            .padding(14)
        }
        // Only widths the inspector can settle at (not those it passes through while closing),
        // and only real changes: each write updates the main window.
        .onGeometryChange(for: Double.self) { $0.size.width.rounded() } action: { now in
            if now >= RulesPane.testerMinWidth, abs(now - width) >= 1 { width = now }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 6) {
            if tester.running {
                ProgressView().controlSize(.small)
                Text("Reading \(tester.url?.lastPathComponent ?? "…")").font(.subheadline).lineLimit(1).truncationMode(.middle)
            } else {
                Image(systemName: "arrow.down.doc").font(.system(size: 26, weight: .light)).foregroundStyle(.tint)
                Text("Drop a file").font(.headline)
                Text("in the window, or ⌥⌘O").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 110)
        .background(Color.accentColor.opacity(tester.targeted ? 0.18 : 0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.accentColor.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        }
        .animation(.snappy, value: tester.targeted)
    }

    @ViewBuilder private func outcome(_ result: RuleTest, url: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            FileRow(name: result.file, detail: String(localized: "file tested"))
            if let match = result.match {
                Image(systemName: "arrow.down").foregroundStyle(.secondary).frame(width: 26)
                FileRow(name: match.name, detail: UserConfig.abbreviate(match.folder.path))
                Button {
                    // By id: the list may have been reordered since the test.
                    model.selectedRuleID = model.rules.contains { $0.id == match.rule.id } ? match.rule.id : nil
                } label: {
                    HStack(spacing: 8) {
                        RuleIcon(rule: match.rule, size: 20)
                        Text("Rule \(match.index + 1) · \(match.rule.label)").lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show this rule")
                if match.dateSource != .unused {
                    Label(match.dateSource == .document ? String(localized: "Document date, read by the model: \(match.date)")
                          : match.dateSource == .name ? String(localized: "Date already in the name: \(match.date)")
                          : String(localized: "No date in the document: file date, \(match.date)"),
                          systemImage: "calendar")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                Label(result.nameable ? String(localized: "No rule: the model will name it")
                                      : String(localized: "No rule: the file won’t be touched"),
                      systemImage: "minus.circle")
                    .foregroundStyle(.secondary)
            }
            if let reading = result.reading {
                Label(RuleTest.describe(reading), systemImage: reading.text == nil ? "doc.questionmark" : "doc.text")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if !result.origins.isEmpty {
                Label(String(localized: "Downloaded from \(result.origins.joined(separator: " · "))"), systemImage: "globe")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle)
            }
            if !result.nearMisses.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Almost").font(.headline)
                    ForEach(result.nearMisses, id: \.self) { Text($0).font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            Button(result.match == nil ? String(localized: "Create Rule from This File") : String(localized: "Create Variant for This File")) {
                model.makeRule(from: url, suggestion: result.match.map(Suggestion.init))
            }
            .buttonStyle(.bordered)
        }
        .textSelection(.enabled)
    }
}

/// A file as the history shows it: badge, name, a line of detail.
struct FileRow: View {
    let name: String
    let detail: String

    var body: some View {
        HStack(spacing: 10) {
            FileBadge(ext: (name as NSString).pathExtension)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(2).truncationMode(.middle)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
        }
    }
}

// MARK: Editor

/// One rule: when (name pattern, phrases in the text), then (folder, name). The destination's
/// year or month subfolder is the folder's setting, shown and changeable here.
private struct RuleEditor: View {
    @Environment(AppModel.self) private var model
    @Binding var rule: Rule
    let position: Int
    let count: Int
    let move: (Int) -> Void
    @State private var phrasesText = ""
    /// Edited as typed text, read into the list on each change (re-joining would swallow a comma just typed).
    @State private var tagsText = ""

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    RuleIcon(rule: rule, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("Rule name", text: $rule.name, prompt: Text("e.g. OVH invoices"))
                            .labelsHidden()
                            .textFieldStyle(.plain)
                            .font(.title2.weight(.semibold))
                        Group {
                            if rule.needsText {
                                Text("Priority \(position) of \(count) · reads the content: tried after the rules on the name")
                            } else {
                                Text("Priority \(position) of \(count) · on the name: tried before the rules on the content")
                            }
                        }
                        .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ControlGroup {
                        Button("Move Up", systemImage: "chevron.up") { move(-1) }.disabled(position == 1)
                        Button("Move Down", systemImage: "chevron.down") { move(1) }.disabled(position == count)
                    }
                    .labelStyle(.iconOnly)
                    .fixedSize()
                    .help("Change the priority (⌥⌘↑ / ⌥⌘↓)")
                    Toggle("Enabled", isOn: $rule.enabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .help(rule.enabled ? String(localized: "Enabled (Space in the list to toggle)") : String(localized: "Disabled"))
                }
                .padding(.vertical, 4)
            }
            Section {
                RuleNameEditor(rule: $rule)
                VStack(alignment: .leading, spacing: 3) {
                    Text("The text contains (all these phrases, one per line)")
                    TextEditor(text: $phrasesText)
                        .font(.body.monospaced())
                        .frame(minHeight: 54, maxHeight: 110)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 2).padding(.vertical, 4)
                        .background(.background, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                        .accessibilityLabel("The text contains")
                        .onChange(of: phrasesText) { _, text in
                            let phrases = Self.phrases(text)
                            if phrases != rule.contains { rule.contains = phrases }
                        }
                    Text("Case and accents ignored. PDFs (scans too), images, Word, Excel, PowerPoint, OpenDocument, Pages, Numbers, Keynote, text files.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    TextField("Downloaded from", text: $rule.from, prompt: Text("e.g. impots.gouv.fr"))
                    Text("Part of the page or file address, like “Where from” in the Finder’s Get Info. Empty: wherever it comes from.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } header: {
                Label("When", systemImage: "line.3.horizontal.decrease")
            } footer: {
                if !rule.hasCondition {
                    Text("Add a name, a phrase or an origin: with no condition, the rule never applies.")
                        .font(.subheadline).foregroundStyle(.orange)
                }
            }
            Section {
                LabeledContent("File in") {
                    HStack {
                        Text(rule.folder.isEmpty ? String(localized: "the same folder") : rule.folder)
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                        Button("Choose…", action: chooseFolder)
                        if !rule.folder.isEmpty {
                            Button { rule.folder = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary)
                                .help("Leave the file where it is")
                        }
                    }
                }
                if !rule.folder.isEmpty {
                    ClasseurPicker(folder: rule.folder)
                }
                TextField("Rename to", text: $rule.rename, prompt: Text("keep the file name"))
                Toggle("Prefix with the document date (YYYY-MM-DD - …)", isOn: $rule.datePrefix)
                TextField("Finder tags", text: $tagsText, prompt: Text("e.g. Invoices, To pay"))
                    .onChange(of: tagsText) { _, text in
                        let tags = text.commaList
                        if tags != rule.tags { rule.tags = tags }
                    }
            } header: {
                Label("Then", systemImage: "arrow.turn.down.right")
            } footer: {
                Group {
                    if rule.subfolder != .none && !rule.folder.isEmpty
                        && UserConfig.DatedFolder.find(UserConfig.expand(rule.folder), in: model.settings.datedFolders) == nil {
                        if rule.subfolder == .year {
                            Text("This rule still files into a year subfolder itself (old format). Choose a sorting for the folder to replace it.")
                        } else {
                            Text("This rule still files into a month subfolder itself (old format). Choose a sorting for the folder to replace it.")
                        }
                    } else {
                        Text("Sorting by year or by month belongs to the folder: it applies to every rule filing there and to files put there by hand (Folders page). The date is the document’s, read by the model; failing that, the file’s creation date. The original is backed up as for a rename.")
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Section("Example") {
                FileRow(name: "invoice_2026_1185.pdf", detail: "~/Downloads")
                FileRow(name: example.name, detail: example.folder)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            phrasesText = rule.contains.joined(separator: "\n")
            tagsText = rule.tags.joined(separator: ", ")
        }
        .onDisappear { model.endRuleEdit() }
        // Changed from outside the fields (⌘Z, rules.json edited): show it, or the next keystroke
        // would write the old text back.
        .onChange(of: rule.contains) { _, now in
            if Self.phrases(phrasesText) != now { phrasesText = now.joined(separator: "\n") }
        }
        .onChange(of: rule.tags) { _, now in
            if tagsText.commaList != now { tagsText = now.joined(separator: ", ") }
        }
    }

    static func phrases(_ text: String) -> [String] { text.components(separatedBy: .newlines).filter { !$0.isEmpty } }

    private var example: (name: String, folder: String) {
        let sample = UserConfig.expand("~/Downloads/invoice_2026_1185.pdf")
        let d = rule.destination(for: sample, date: Day.today().iso, sorted: model.settings.datedFolders)
        return (d.name, UserConfig.abbreviate(d.folder.path))
    }

    private func chooseFolder() {
        if let url = chooseFolders(canCreate: true).first { rule.folder = UserConfig.abbreviate(url.path) }
    }
}
