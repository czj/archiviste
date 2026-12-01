import ArchivisteCore
import SwiftUI

/// The Dossiers page: the two kinds of folders Archiviste watches, kept apart.
///
/// - Inboxes (Downloads, Desktop, a scanner's folder): each file that arrives goes through the
///   rules (name, then content), else the model names it in place. Or a relay, moving it as is.
/// - Classeurs (Achats, Ventes…): each file landing at the top, by hand or from a rule, goes to its
///   year or month subfolder.
///
/// A folder is one or the other, never both.
struct FoldersPane: View {
    @Environment(AppModel.self) private var model
    /// Folders the last "Ajouter" left out because they are listed already.
    @State private var notice: String?

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                FlowDiagram()
            }
            Section {
                if model.settings.watchedFolders.isEmpty {
                    Text("No inboxes").foregroundStyle(.secondary)
                }
                ForEach($model.settings.watchedFolders) { $folder in
                    InboxRow(folder: $folder)
                }
                Button("Add an Inbox…") { report(model.addFolder()) }
            } header: {
                Label("Inboxes", systemImage: "tray.and.arrow.down")
            } footer: {
                Text("Each file that arrives goes through the rules: first those on the name, then those on the content. The first that fits renames and files it. With no rule, the model names PDFs and images in place (“Date - Type Issuer - Detail”). A relay moves its files as is to another folder, for example a scanning app’s scans to the Desktop.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("With “Rules only”, what no rule takes keeps its name: for Downloads or the Desktop, full of files to leave as they are.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                if model.settings.datedFolders.isEmpty {
                    Text("No binders").foregroundStyle(.secondary)
                }
                ForEach($model.settings.datedFolders) { $folder in
                    ClasseurRow(folder: $folder, rules: ruleCount(folder.url))
                }
                Button("Add a Binder…") { report(model.addClasseur()) }
            } header: {
                Label("Binders", systemImage: "calendar")
            } footer: {
                Text("Any file put at the top of a binder, by hand or by a rule, goes to its year or month subfolder: the document’s date, else the name’s, else the file’s. A rule filing here puts the file straight in the right place. For files already lying loose, use “Tidy Up Now” (⇧⌘R): a preview shows before anything moves.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let notice {
                Section { Label(notice, systemImage: "info.circle").foregroundStyle(.secondary) }
            }
            let others = unsortedDestinations
            if !others.isEmpty {
                Section {
                    ForEach(others, id: \.url) { dest in
                        HStack {
                            Image(systemName: "folder").foregroundStyle(.secondary).frame(width: 20)
                            FolderLabel(name: dest.url.lastPathComponent, path: UserConfig.abbreviate(dest.url.path),
                                        detail: rulesText(dest.count))
                            Spacer()
                            Button("Make It a Binder") {
                                model.settings.datedFolders.append(UserConfig.DatedFolder(path: dest.url.path))
                            }
                        }
                    }
                } header: {
                    Text("Other Rule Destinations")
                } footer: {
                    Text("These folders receive files from your rules as is, with no subfolder. A binder would sort them by year.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func report(_ already: [String]) {
        notice = already.isEmpty ? nil
            : String(localized: "Already listed: \(already.joined(separator: ", ")). A folder is either an inbox or a binder.")
    }

    /// How many enabled rules file into this folder.
    private func ruleCount(_ url: URL) -> Int {
        let path = url.standardizedFileURL.path
        return model.rules.count { $0.enabled && !$0.folder.isEmpty && UserConfig.expand($0.folder).standardizedFileURL.path == path }
    }

    /// Rule destinations that are neither a classeur nor an inbox, with their rule count.
    private var unsortedDestinations: [(url: URL, count: Int)] {
        var counts: [String: Int] = [:], order: [URL] = []
        for rule in model.rules where rule.enabled && !rule.folder.isEmpty {
            let url = UserConfig.expand(rule.folder).standardizedFileURL
            guard !model.settings.isListed(url) else { continue }
            if counts[url.path] == nil { order.append(url) }
            counts[url.path, default: 0] += 1
        }
        return order.map { ($0, counts[$0.path] ?? 0) }
    }
}

func rulesText(_ n: Int) -> String {
    switch n {
    case 0: String(localized: "no rule files here")
    case 1: String(localized: "1 rule files here")
    default: String(localized: "\(n) rules file here")
    }
}

/// What happens to a file, in one line.
private struct FlowDiagram: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Step(icon: "tray.and.arrow.down", text: "Inbox")
                Arrow()
                Step(icon: "textformat", text: "Rule on the name")
                Text("else").font(.subheadline).foregroundStyle(.secondary)
                Step(icon: "doc.text.magnifyingglass", text: "on the content")
                Arrow()
                Step(icon: "calendar", text: "Binder › 2026")
            }
            HStack(spacing: 6) {
                Text("No rule:").font(.subheadline).foregroundStyle(.secondary)
                Step(icon: "sparkles", text: "the model names the file in place")
            }
            HStack(spacing: 6) {
                Text("Put in a binder by hand:").font(.subheadline).foregroundStyle(.secondary)
                Step(icon: "calendar", text: "filed in 2026 or 2026-11")
            }
        }
        .padding(.vertical, 2)
    }

    private struct Step: View {
        let icon: String, text: LocalizedStringKey
        var body: some View {
            Chip(text, systemImage: icon, tint: .accentColor)
        }
    }

    private struct Arrow: View {
        var body: some View { Image(systemName: "arrow.forward").font(.subheadline).foregroundStyle(.secondary) }
    }
}

private struct FolderLabel: View {
    let name: String, path: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name)
            Text(path).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }
        .help(path)
    }
}

private struct InboxRow: View {
    @Environment(AppModel.self) private var model
    @Binding var folder: UserConfig.Folder

    var body: some View {
        HStack {
            Image(systemName: folder.relay == nil ? "tray.and.arrow.down" : "arrow.forward.circle")
                .foregroundStyle(.tint).frame(width: 20)
            FolderLabel(name: folder.name, path: folder.path)
            Spacer()
            Menu {
                Toggle("Rules, Then the Model", isOn: mode(usesModel: true))
                Toggle("Rules only", isOn: mode(usesModel: false))
                Divider()
                Button("Only Move To…", action: chooseRelay)
            } label: {
                Text(folder.relay.map { String(localized: "Move to \($0.lastPathComponent)") }
                     ?? (folder.usesModel ? String(localized: "Rules, Then the Model") : String(localized: "Rules only")))
            }
            .fixedSize()
            .help(folder.relay.map { String(localized: "Relay: each file that arrives is moved to \(UserConfig.abbreviate($0.path)), with no other processing") }
                  ?? (folder.usesModel ? String(localized: "The rules (name, then content), else the model, on each file that arrives")
                                       : String(localized: "The rules (name, then content) on each file that arrives; what no rule takes keeps its name")))
            Toggle("Active", isOn: $folder.enabled).labelsHidden().toggleStyle(.switch)
                .help(folder.enabled ? String(localized: "Watched: turn off to pause this folder only") : String(localized: "Paused: nothing is renamed there"))
            Button {
                model.settings.watchedFolders.removeAll { $0.path == folder.path }
            } label: { Image(systemName: "minus.circle") }
            .buttonStyle(.borderless)
            .help("Stop watching this folder (its files stay where they are)")
            .accessibilityLabel("Remove \(folder.name)")
        }
    }

    /// Checked when the folder is in this mode (not a relay); choosing it ends the relay.
    private func mode(usesModel: Bool) -> Binding<Bool> {
        Binding(get: { folder.relay == nil && folder.usesModel == usesModel }, set: { on in
            guard on else { return }
            folder.moveTo = nil
            folder.rulesOnly = usesModel ? nil : true
        })
    }

    private func chooseRelay() {
        let message = String(localized: "Where should files arriving in “\(folder.name)” go?")
        guard let url = chooseFolders(canCreate: true, message: message).first,
              !UserConfig.same(url, folder.url) else { return }
        folder.moveTo = UserConfig.abbreviate(url.path)
    }
}

private struct ClasseurRow: View {
    @Environment(AppModel.self) private var model
    @Binding var folder: UserConfig.DatedFolder
    let rules: Int

    var body: some View {
        HStack {
            Image(systemName: "calendar").foregroundStyle(.tint).frame(width: 20)
            FolderLabel(name: folder.name, path: folder.path, detail: rulesText(rules))
            Spacer()
            Picker("Subfolder", selection: $folder.subfolder) {
                Text("By Year").tag(Rule.Subfolder.year)
                Text("By Month").tag(Rule.Subfolder.yearMonth)
                Text("By quarter").tag(Rule.Subfolder.quarter)
                Text("No Subfolder").tag(Rule.Subfolder.none)
            }
            .labelsHidden().fixedSize()
            .help("2026, 2026-11, 2026-T4, or at the top (date prefix only)")
            Toggle("Date the names", isOn: $folder.datePrefix)
                .toggleStyle(.checkbox).fixedSize()
                .help("Files put here by hand: add “YYYY-MM-DD - ” before their name. Files a rule puts here keep the name it gives them.")
            Toggle("Active", isOn: $folder.enabled).labelsHidden().toggleStyle(.switch)
                .help(folder.enabled ? String(localized: "Watched: each file put at the top is sorted") : String(localized: "Not watched: rules still file here by year or by month, but nothing put here by hand is sorted"))
            Button {
                model.settings.datedFolders.removeAll { $0.path == folder.path }
            } label: { Image(systemName: "minus.circle") }
            .buttonStyle(.borderless)
            .help("Remove this binder (its files stay where they are)")
            .accessibilityLabel("Remove \(folder.name)")
        }
    }
}

/// A destination folder's sorting, from wherever it is shown (a rule's editor): the classeur's
/// setting, shared by every rule filing there and by the files put there by hand.
struct ClasseurPicker: View {
    @Environment(AppModel.self) private var model
    let folder: String

    private enum Choice: Hashable { case off, flat, year, month, quarter }

    var body: some View {
        let url = UserConfig.expand(folder)
        if model.settings.isInbox(url) {
            LabeledContent("Folder sorting") {
                Text("none: it is an inbox").foregroundStyle(.secondary)
            }
        } else {
            let choice = current(url)
            Picker("Folder sorting", selection: Binding(get: { choice }, set: { set($0, url) })) {
                Text("None").tag(Choice.off)
                Text("By Year (2026)").tag(Choice.year)
                Text("By Month (2026-11)").tag(Choice.month)
                Text("By quarter (2026-T4)").tag(Choice.quarter)
                if choice == .flat { Text("No Subfolder").tag(Choice.flat) }
            }
            .help("Setting of the “\(url.lastPathComponent)” folder (Folders page): applies to every rule filing there and to files put there by hand.")
        }
    }

    private func index(_ url: URL) -> Int? {
        model.settings.datedFolders.firstIndex { UserConfig.same($0.url, url) }
    }

    private func current(_ url: URL) -> Choice {
        guard let i = index(url) else { return .off }
        return switch model.settings.datedFolders[i].subfolder {
        case .none: .flat
        case .year: .year
        case .yearMonth: .month
        case .quarter: .quarter
        }
    }

    private func set(_ choice: Choice, _ url: URL) {
        let subfolder: Rule.Subfolder
        switch choice {
        case .off:
            if let i = index(url) { model.settings.datedFolders.remove(at: i) }
            return
        case .flat: subfolder = .none
        case .year: subfolder = .year
        case .month: subfolder = .yearMonth
        case .quarter: subfolder = .quarter
        }
        if let i = index(url) {
            model.settings.datedFolders[i].subfolder = subfolder
        } else {
            model.settings.datedFolders.append(UserConfig.DatedFolder(path: folder, subfolder: subfolder))
        }
    }
}
