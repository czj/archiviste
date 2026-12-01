import ArchivisteCore
import ServiceManagement
import SwiftUI

/// Réglages (⌘,): what is set once, in its own window with tabs, as on any Mac app. The work
/// (activity, rules, folders) stays in the main window.
struct SettingsWindow: View {
    var body: some View {
        TabView {
            Tab("Général", systemImage: "gearshape") { GeneralPane() }
            Tab("Mail", systemImage: "envelope") { MailPane() }
            Tab("Sauvegardes et ménage", systemImage: "archivebox") { CleanupPane() }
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
                Toggle("Valider chaque nom avant de renommer (fichiers déposés)", isOn: $model.settings.confirmBeforeRename)
                Toggle("Étiqueter les fichiers nommés par leur type (Facture, Relevé de compte…)", isOn: $model.settings.tagDocumentType)
            } footer: {
                Text("Une étiquette du Finder, pour les retrouver dans le Finder ou Spotlight. Les règles donnent les leurs. Retirée si vous annulez le renommage.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Ouvrir à l’ouverture de session", isOn: Binding(
                    get: { login == .enabled || login == .requiresApproval },
                    set: { on in
                        model.setLaunchAtLogin(on)
                        login = SMAppService.mainApp.status
                    }))
                if login == .requiresApproval {
                    HStack {
                        Text("À autoriser dans Réglages Système › Général › Ouverture.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Button("Ouvrir les Réglages") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                Toggle("Icône dans la barre des menus", isOn: $showInMenuBar)
                Picker("Icône dans le Dock", selection: $dock) {
                    ForEach(Presence.Dock.allCases) { Text($0.title).tag($0) }
                }
                Picker("⌘Q", selection: $onQuit) {
                    ForEach(Presence.OnQuit.allCases) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Démarrage et affichage")
            } footer: {
                if !showInMenuBar && dock != .always {
                    Text("Sans icône, Archiviste travaille en arrière-plan : rouvrez-le depuis le Finder, Spotlight ou Raycast pour retrouver cette fenêtre.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                login = SMAppService.mainApp.status  // approved meanwhile in System Settings
            }
            Section {
                // Edited as typed text, read into the list on each change: re-joining the list
                // would swallow a comma just typed.
                TextField("Mes noms", text: $myNamesText, prompt: Text("ex. Camille Martin, Martin Conseil"))
                    .onAppear { myNamesText = model.settings.myNames.joined(separator: ", ") }
                    .onChange(of: myNamesText) { _, text in
                        let names = text.commaList
                        if names != model.settings.myNames { model.settings.myNames = names }
                    }
                    // Changed elsewhere ("Revenir à config.json", config.json edited): show it, or the
                    // next keystroke would write the old names back.
                    .onChange(of: model.settings.myNames) { _, now in
                        if myNamesText.commaList != now { myNamesText = now.joined(separator: ", ") }
                    }
            } footer: {
                Text("Vous-même et vos sociétés, séparés par des virgules. Sur vos documents, vous êtes le destinataire : ces noms ne sont jamais pris pour l’émetteur.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section("Format du nom") {
                HStack(spacing: 6) {
                    ForEach([String(localized: "Date"), String(localized: "Type"), String(localized: "Émetteur"),
                             String(localized: "Détail"), String(localized: "Montant")], id: \.self) { part in
                        Chip(part, tint: .accentColor)
                    }
                }
                Text("Exemple : 2026-03-14 - Facture Kiné Durand - Séances de rééducation genou - 180.00 EUR.pdf")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("Le montant n’apparaît que pour les factures, reçus, devis, avoirs, quittances et notes de frais. Les photos et captures d’écran prennent la date de prise de vue.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Rechercher les mises à jour automatiquement", isOn: Bindable(model.updater).automatic)
                HStack {
                    Text("Version \(Updater.currentVersion)")
                    Spacer()
                    switch model.updater.state {
                    case .available(let version):
                        Button("Installer \(version)…") { model.updater.offerInstall(version) }
                    case .installing:
                        ProgressView().controlSize(.small)
                        Text("Installation…").foregroundStyle(.secondary)
                    default:
                        if model.updater.state == .upToDate { Text("À jour").foregroundStyle(.secondary) }
                        if model.updater.state == .failed { Text("Recherche impossible").foregroundStyle(.secondary) }
                        Button("Rechercher") { Task { await model.updater.check(notify: false) } }
                            .disabled(model.updater.state == .checking)
                    }
                }
            } header: {
                Text("Mises à jour")
            } footer: {
                Text("Une seule requête anonyme à GitHub, au lancement puis toutes les 12 heures. Une nouvelle version n’est installée que si vous l’acceptez, et seulement si elle est signée avec la clé de publication d’Archiviste.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section("Modèle") {
                switch model.engineState {
                case .loading: Text("Chargement…")
                case .ready:
                    Label { Text("Modèle Apple sur l’appareil, prêt") } icon: {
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
                        Button("Afficher") { model.openConfigFolder() }
                    }
                }
                if model.localKeys.isEmpty {
                    Text("Ce Mac suit config.json.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    HStack {
                        Text("Propre à ce Mac : \(model.localKeys.joined(separator: ", "))")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Button("Revenir à config.json") { model.resetLocalConfig() }
                    }
                }
                if let configError = model.configError {
                    Text(configError).font(.subheadline).foregroundStyle(.red)
                }
            } footer: {
                Text("config.json est la configuration commune (à versionner avec vos dotfiles) ; l’app ne la modifie jamais. Ce que vous changez ici va dans config.local.json, qui ne concerne que ce Mac. La commande archiviste lit les deux.")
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
                LabeledContent("Dossier des originaux") {
                    HStack {
                        Text(model.settings.backupDir).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.head).help(model.settings.backupDir)
                        Button("Changer…", action: chooseBackupDir)
                    }
                }
                Self.delayPicker("Supprimer les sauvegardes après", $model.settings.backupMaxAgeDays,
                                 [("6 mois", 180), ("1 an", 365), ("Jamais", 0)])
                Self.delayPicker("Mettre à la corbeille les autres fichiers après", $model.settings.expireMaxAgeDays,
                                 [("Jamais", 0), ("6 mois", 180), ("1 an", 365), ("18 mois", 548), ("2 ans", 730)])
            } footer: {
                Text("Chaque original est copié sous le nom « RENAME BACKUP <date> - … » avant d’être renommé. Les autres fichiers de ce dossier (rangés là à la main) peuvent aussi être mis à la corbeille après un temps, d’après leur date d’ajout.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Faire le ménage maintenant") { Task { await model.runHousekeeping() } }
                    Spacer()
                    if let last = model.lastHousekeeping { Text(last).font(.subheadline).foregroundStyle(.secondary) }
                }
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
                Text("\(days.wrappedValue) jours").tag(days.wrappedValue)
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
                Button("Ajouter un libellé…", systemImage: "plus") {
                    guard let folder = chooseFolders(canCreate: true, message: String(localized: "Dossier où enregistrer les PDF de ce libellé")).first else { return }
                    model.settings.mailLabels.append(UserConfig.MailLabel(label: "", folder: folder.path, since: Day.today().iso))
                }
            } header: {
                Text("Libellés Gmail")
            } footer: {
                Text("Vos filtres Gmail posent les libellés ; Archiviste lit leurs mails dans Apple Mail, où chaque libellé est un dossier du compte. Les PDF joints vont dans le dossier choisi, nommés comme les autres fichiers (ou par vos règles si ce dossier est surveillé). Le mail reçoit ensuite le libellé « \(MailImport.doneLabel) » et n’est plus relu, sur aucun Mac. Seuls les mails reçus depuis la date indiquée sont lus.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Enregistrer en PDF les mails sans pièce jointe PDF", isOn: $model.settings.mailBodyAsPDF)
            } footer: {
                Group {
                    if model.settings.mailBodyAsPDF {
                        Text("Le texte du mail devient un PDF, nommé et rangé comme une facture : utile pour les reçus envoyés dans le corps du mail.")
                    } else {
                        Text("Ces mails reçoivent le libellé « \(MailImport.toFetchLabel) » : la facture est à télécharger sur le site de l’expéditeur. Retrouvez-les dans Gmail sous ce libellé.")
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Relever maintenant") { Task { await mail.check() } }
                        .disabled(mail.checking || model.settings.mailLabels.isEmpty)
                    if mail.checking { ProgressView().controlSize(.small) }
                    Spacer()
                    if let status = mail.status { Text(status).font(.subheadline).foregroundStyle(.secondary) }
                }
                if let error = mail.error { Text(error).font(.subheadline).foregroundStyle(.red) }
            } footer: {
                Text("Toutes les 5 minutes, quand Mail est ouvert : Archiviste ne l’ouvre jamais lui-même. La première fois, macOS demande d’autoriser Archiviste à piloter Mail.")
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
                TextField("Libellé", text: $label.label, prompt: Text("ex. Achats, Factures/EDF"))
                Button("Retirer", systemImage: "minus.circle", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            HStack {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(label.folder).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head).help(label.folder)
                Button("Changer…") {
                    if let url = chooseFolders(canCreate: true).first { label.folder = UserConfig.abbreviate(url.path) }
                }
                Spacer()
                if let since = label.since { Text("depuis le \(since)").font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 2)
    }
}
