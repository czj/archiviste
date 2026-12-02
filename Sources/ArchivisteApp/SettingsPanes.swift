import ArchivisteCore
import ServiceManagement
import SwiftUI

/// Settings (⌘,): what is set once, in its own window with tabs, as on any Mac app. The work
/// (activity, rules, folders) stays in the main window.
struct SettingsWindow: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralPane() }
            Tab("Mail", systemImage: "envelope") { MailPane() }
            Tab("Backups and Cleanup", systemImage: "archivebox") { CleanupPane() }
        }
        .scenePadding(.minimum, edges: .top)
        .frame(width: 620, height: 600)
        // Like the main window: a Dock icon (and ⌘Tab) while it is open, if so set.
        .onAppear { Presence.applyDock(windowOpen: true) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard (note.object as? NSWindow)?.isSettingsWindow == true else { return }
            Presence.applyDock(windowOpen: Presence.windowIsOpen)
        }
    }
}

struct GeneralPane: View {
    @Environment(AppModel.self) private var model
    @State private var login = SMAppService.mainApp.status
    @AppStorage(Presence.menuBarKey) private var showInMenuBar = true
    @AppStorage(Presence.dockKey) private var dock = Presence.Dock.withWindow
    @AppStorage(Presence.quitKey) private var onQuit = Presence.OnQuit.ask
    @State private var myNamesText = ""

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle("Confirm each name before renaming (dropped files)", isOn: $model.settings.confirmBeforeRename)
                Toggle("Tag named files with their document type (Facture, Relevé de compte…)", isOn: $model.settings.tagDocumentType)
            } footer: {
                Text("A Finder tag, to find them again in the Finder or Spotlight. Rules give their own. Removed if you undo the rename.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Open at login", isOn: Binding(
                    get: { login == .enabled || login == .requiresApproval },
                    set: { on in
                        model.setLaunchAtLogin(on)
                        login = SMAppService.mainApp.status
                    }))
                if login == .requiresApproval {
                    HStack {
                        Text("Allow it in System Settings › General › Login Items & Extensions.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Settings") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                Toggle("Menu bar icon", isOn: $showInMenuBar)
                Picker("Dock icon", selection: $dock) {
                    ForEach(Presence.Dock.allCases) { Text($0.title).tag($0) }
                }
                Picker("⌘Q", selection: $onQuit) {
                    ForEach(Presence.OnQuit.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Startup and Appearance")
            } footer: {
                if !showInMenuBar && dock != .always {
                    Text("With no icon, Archiviste works in the background: open it again from the Finder, Spotlight or Raycast to get this window back.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                login = SMAppService.mainApp.status  // approved meanwhile in System Settings
            }
            Section {
                // Edited as typed text, read into the list on each change: re-joining the list
                // would swallow a comma just typed.
                TextField("My names", text: $myNamesText, prompt: Text("e.g. Camille Martin, Martin Consulting"))
                    .onAppear { myNamesText = model.settings.myNames.joined(separator: ", ") }
                    .onChange(of: myNamesText) { _, text in
                        let names = text.commaList
                        if names != model.settings.myNames { model.settings.myNames = names }
                    }
                    // Changed elsewhere ("Revert to config.json", config.json edited): show it, or the
                    // next keystroke would write the old names back.
                    .onChange(of: model.settings.myNames) { _, now in
                        if myNamesText.commaList != now { myNamesText = now.joined(separator: ", ") }
                    }
            } footer: {
                Text("You and your companies, separated by commas. On your documents you are the recipient: these names are never taken as the issuer.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section("Name Format") {
                HStack(spacing: 6) {
                    ForEach([String(localized: "Date"), String(localized: "Type"), String(localized: "Issuer"),
                             String(localized: "Detail"), String(localized: "Amount")], id: \.self) { part in
                        Chip(part, tint: .accentColor)
                    }
                }
                Text("Example: 2026-03-14 - Facture Kiné Durand - Séances de rééducation genou - 180.00 EUR.pdf")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("The amount only appears for invoices, receipts, quotes, credit notes, rent receipts and expense reports. Photos and screenshots take the date they were taken.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Check for updates automatically", isOn: Bindable(model.updater).automatic)
                HStack {
                    Text("Version \(Updater.currentVersion)")
                    Spacer()
                    switch model.updater.state {
                    case .available(let version):
                        Button("Install \(version)…") { model.updater.offerInstall(version) }
                    case .installing:
                        ProgressView().controlSize(.small)
                        Text("Installing…").foregroundStyle(.secondary)
                    default:
                        if model.updater.state == .upToDate { Text("Up to date").foregroundStyle(.secondary) }
                        if model.updater.state == .failed { Text("Check failed").foregroundStyle(.secondary) }
                        Button("Check for Updates") { Task { await model.updater.check(notify: false) } }
                            .disabled(model.updater.state == .checking || Release.isDevBuild)  // never updates
                    }
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("A single anonymous request to GitHub, at launch then every 12 hours. A new version is installed only if you accept it, and only if it is signed with Archiviste’s release key.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section("Model") {
                switch model.engineState {
                case .loading: Text("Loading…")
                case .ready:
                    Label { Text("Apple on-device model, ready") } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                case .unavailable(let why):
                    Label { Text(why) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                }
            }
            Section {
                LabeledContent("Configuration") {
                    HStack {
                        Text(UserConfig.abbreviate(UserConfig.directory.path)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.head)
                        Button(String(localized: "reveal-short", defaultValue: "Show in Finder",
                                      comment: "Short button revealing a file")) { model.openConfigFolder() }
                    }
                }
                if let configError = model.configError {
                    Text(configError).font(.subheadline).foregroundStyle(.red)
                }
            } footer: {
                Text("Settings and rules are saved in config.json and rules.json in this folder, which the archiviste command reads too. Earlier versions are kept in its “backups” folder.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct CleanupPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                LabeledContent("Originals folder") {
                    HStack {
                        Text(model.settings.backupDir).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.head).help(model.settings.backupDir)
                        Button("Change…", action: chooseBackupDir)
                    }
                }
                Self.delayPicker("Delete backups after", $model.settings.backupMaxAgeDays,
                                 [("6 months", 180), ("1 year", 365), ("Never", 0)])
                Self.delayPicker("Move other files to the Trash after", $model.settings.expireMaxAgeDays,
                                 [("Never", 0), ("6 months", 180), ("1 year", 365), ("18 months", 548), ("2 years", 730)])
            } footer: {
                Text("Each original is copied as “RENAME BACKUP <date> - …” before it is renamed. Other files in this folder (put there by hand) can also be moved to the Trash after a while, based on their date added.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Clean Up Now") { Task { await model.runHousekeeping() } }
                    Spacer()
                    if let last = model.lastHousekeeping { Text(last).font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            Section {
                Toggle("Back up settings and rules", isOn: $model.settings.configBackups)
                Picker("Backups to keep", selection: $model.settings.configBackupsKept) {
                    // A number written by hand in config.json, none of these, is shown as it is.
                    ForEach(Set([7, 30, 90, 365, model.settings.configBackupsKept]).sorted(), id: \.self) { n in
                        Text(n, format: .number).tag(n)
                    }
                }
                .disabled(!model.settings.configBackups)
            } footer: {
                Text("Before config.json or rules.json is changed, its previous version is copied to the “backups” folder of the configuration folder, at most once a day. Beyond the number kept, the oldest are deleted.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// Delays in days; one written by hand in config.json, none of the presets, is shown as it
    /// is rather than as a blank.
    static func delayPicker(_ title: LocalizedStringKey, _ days: Binding<Int>,
                            _ presets: [(label: LocalizedStringKey, days: Int)]) -> some View {
        Picker(title, selection: days) {
            ForEach(presets.indices, id: \.self) { i in Text(presets[i].label).tag(presets[i].days) }
            if !presets.contains(where: { $0.days == days.wrappedValue }) {
                Text("\(days.wrappedValue) days").tag(days.wrappedValue)
            }
        }
    }

    private func chooseBackupDir() {
        if let url = chooseFolders(canCreate: true).first { model.settings.backupDir = UserConfig.abbreviate(url.path) }
    }
}

/// Gmail labels read in Apple Mail: each one's PDFs to a folder.
struct MailPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        let mail = model.mail
        Form {
            Section {
                ForEach(model.settings.mailLabels.indices, id: \.self) { i in
                    // Read through the index only while it exists: a row removed is still drawn once.
                    MailLabelRow(label: Binding(
                        get: { i < model.settings.mailLabels.count ? model.settings.mailLabels[i] : UserConfig.MailLabel(label: "", folder: "") },
                        set: { if i < model.settings.mailLabels.count { model.settings.mailLabels[i] = $0 } })) {
                        model.settings.mailLabels.remove(at: i)
                    }
                }
                Button("Add a label…", systemImage: "plus") {
                    guard let folder = chooseFolders(canCreate: true, message: String(localized: "Folder to save this label’s PDFs in")).first else { return }
                    model.settings.mailLabels.append(UserConfig.MailLabel(label: "", folder: folder.path, since: Day.today().iso))
                }
            } header: {
                Text("Gmail labels")
            } footer: {
                Text("Your Gmail filters set the labels; Archiviste reads their mails in Apple Mail, where each label is a folder of the account. Attached PDFs go to the chosen folder, named like other files (or by your rules if that folder is watched). The mail then gets the “\(MailImport.doneLabel)” label and is not read again, on any Mac. Only mails received since the date shown are read.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Save mails without a PDF attachment as PDF", isOn: $model.settings.mailBodyAsPDF)
            } footer: {
                Group {
                    if model.settings.mailBodyAsPDF {
                        Text("The mail’s text becomes a PDF, named and filed like an invoice: useful for receipts sent in the body of the mail.")
                    } else {
                        Text("These mails get the “\(MailImport.toFetchLabel)” label: the invoice is to be downloaded from the sender’s site. Find them in Gmail under that label.")
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Check now") { Task { await mail.check() } }
                        .disabled(mail.checking || model.settings.mailLabels.isEmpty)
                    if mail.checking { ProgressView().controlSize(.small) }
                    Spacer()
                    if let status = mail.status { Text(status).font(.subheadline).foregroundStyle(.secondary) }
                }
                if let error = mail.error { Text(error).font(.subheadline).foregroundStyle(.red) }
            } footer: {
                Text("Every 5 minutes, while Mail is open: Archiviste never opens it itself. The first time, macOS asks to allow Archiviste to control Mail.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct MailLabelRow: View {
    @Binding var label: UserConfig.MailLabel
    var remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("", isOn: $label.enabled).labelsHidden()
                TextField("Label", text: $label.label, prompt: Text("e.g. Purchases, Invoices/EDF"))
                Button("Remove", systemImage: "minus.circle", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            HStack {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(label.folder).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head).help(label.folder)
                Button("Change…") {
                    if let url = chooseFolders(canCreate: true).first { label.folder = UserConfig.abbreviate(url.path) }
                }
                Spacer()
                if let since = label.since { Text("since \(since)").font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 2)
    }
}
