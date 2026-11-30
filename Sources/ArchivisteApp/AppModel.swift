import AppKit
import Observation
import OSLog
import ArchivisteCore
import ServiceManagement
import SwiftUI
import UserNotifications

struct RecentEntry: Codable, Identifiable {
    var id = UUID()
    var oldName: String
    /// Where it was before; nil in entries saved before this was kept (then: its current folder).
    var oldFolder: String?
    var path: String
    var date: Date
    /// The rule that filed it; nil when the model named it.
    var rule: String?
    /// The file as it was left (volume and inode): undo moves it back only if it is still that one.
    /// nil in entries saved before this was kept.
    var identity: FileIdentity?
    /// Finder tags Archiviste added; undo takes them off.
    var tags: [String]?
    var newName: String { url.lastPathComponent }
    var url: URL { URL(fileURLWithPath: path) }
}

extension RecentEntry {
    /// An `identity` this build cannot read (an earlier shape of it) becomes nil, as in entries
    /// saved before it was kept: one entry that fails would make the whole history unreadable,
    /// and the app would then save it empty.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        oldName = try c.decode(String.self, forKey: .oldName)
        oldFolder = try c.decodeIfPresent(String.self, forKey: .oldFolder)
        path = try c.decode(String.self, forKey: .path)
        date = try c.decode(Date.self, forKey: .date)
        rule = try c.decodeIfPresent(String.self, forKey: .rule)
        identity = try? c.decodeIfPresent(FileIdentity.self, forKey: .identity)
        tags = try c.decodeIfPresent([String].self, forKey: .tags)
    }
}

/// One file going through the pipeline.
@Observable
final class Item: Identifiable {
    enum Phase: Equatable {
        case waiting, reading, analyzing, proposed, done, unchanged, cancelled
        case skipped(String), failed(String)
        var isPending: Bool {
            switch self {
            case .waiting, .reading, .analyzing: true
            default: false
            }
        }
    }

    let id = UUID()
    let originalName: String
    /// Where the file was before anything happened to it (a rule may move it elsewhere).
    let originalFolder: URL
    let source: String?  // watched folder name, nil for a drop
    /// Found by "Ranger maintenant" among the files already there: rules only, always proposed first.
    let tidy: Bool
    /// Set for a loose file in a dated destination folder: this one rule instead of all of them.
    let dating: Rule?
    /// From an inbox set to "rules only": no rule, no change (the model is not asked).
    let rulesOnly: Bool
    var url: URL
    var phase: Phase = .waiting
    var suggestion: Suggestion?
    var took: TimeInterval?
    /// The file as Archiviste left it, for a safe undo.
    @ObservationIgnored var identity: FileIdentity?
    /// Finder tags Archiviste added to it.
    @ObservationIgnored var addedTags: [String] = []
    @ObservationIgnored var extraction: Task<Extracted, Error>?

    init(url: URL, source: String?, phase: Phase = .waiting, tidy: Bool = false, dating: Rule? = nil,
         rulesOnly: Bool = false) {
        self.url = url
        self.phase = phase
        self.source = source
        self.tidy = tidy
        self.dating = dating
        self.rulesOnly = rulesOnly
        originalName = url.lastPathComponent
        originalFolder = url.deletingLastPathComponent()
    }
}

enum EngineState: Equatable { case loading, ready, unavailable(String) }

@Observable
final class AppModel {
    var engineState: EngineState = .loading
    var items: [Item] = []
    var recent: [RecentEntry] = [] { didSet { save(recent, "recent") } }
    /// ~/.config/archiviste/config.json and config.local.json; changes from the settings window
    /// are written back to config.local.json.
    var settings = UserConfig() {
        didSet {
            guard settings != oldValue else { return }
            if oldValue.watchedFolders != settings.watchedFolders || oldValue.datedFolders != settings.datedFolders {
                syncWatchers()
            }
            if loaded { saveConfig() }  // loading the file must not rewrite it
        }
    }
    /// Filing rules (rules.json), tried before the model; the Rules tab edits them.
    var rules: [Rule] = [] {
        didSet {
            guard rules != oldValue, loaded, rulesError == nil else { return }
            do { try Rules.save(rules) } catch { rulesError = String(localized: "Enregistrement impossible : \(error.localizedDescription)") }
        }
    }
    /// rules.json exists but can't be read: shown, and nothing is written.
    var rulesError: String?
    /// A config file exists but can't be read: shown, and nothing is written.
    var configError: String?
    /// Settings this Mac overrides in config.local.json.
    var localKeys: [String] = []
    @ObservationIgnored private var configSource: DispatchSourceFileSystemObject?
    var lastHousekeeping: String?

    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var engine: Engine?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var watchers: [String: FolderWatcher] = [:]
    @ObservationIgnored private var housekeepingLoop: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "com.github.czj.archiviste", category: "app")
    /// Files a rule files to a disk or a share that is not connected: they wait for it.
    @ObservationIgnored private var waitingForVolume: [Item] = []
    /// What relay folders could not pass on (destination → files), for the same reason.
    @ObservationIgnored private var relayWaiting: [URL: [URL]] = [:]
    /// Volumes already said to be missing (once each, until they come back).
    @ObservationIgnored private var missingVolumes: Set<String> = []
    @ObservationIgnored private var mountObserver: (any NSObjectProtocol)?

    /// Dropped files and arrivals; "Ranger maintenant" keeps its own list (`tidyItems`).
    var batch: [Item] { items.filter { !$0.tidy } }
    var isBusy: Bool { batch.contains { $0.phase.isPending } }
    var backupDir: URL { settings.backupURL }
    var hasBundle: Bool { Bundle.main.bundleIdentifier != nil }
    @ObservationIgnored private let notifications = Notifications()

    init() {
        reloadConfig()
        watchConfig()
        recent = load("recent") ?? []
        do {
            engine = try Engine()
            engineState = .ready
        } catch EngineError.unavailable(let reason) {
            // ArchivisteCore's message stays French (the CLI's); this one follows the app's language.
            engineState = .unavailable(String(localized: "Modèle Apple indisponible (\(reason)). Activez Apple Intelligence dans Réglages Système › Apple Intelligence et Siri."))
        } catch {
            engineState = .unavailable(error.localizedDescription)
        }
        syncWatchers()
        housekeepingLoop = Task { [weak self] in  // at launch, then daily
            while !Task.isCancelled {
                await self?.runHousekeeping()
                try? await Task.sleep(for: .seconds(86400))
            }
        }
        if hasBundle { notifications.start(model: self) }
        mountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] note in
            let volume = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            MainActor.assumeIsolated { self?.volumesChanged(mounted: volume) }
        }
    }

    // MARK: Queue

    /// Files arriving at the top of a classeur, by hand or from elsewhere: to their year or month
    /// subfolder. No marker check: a file renamed earlier still has to be sorted (and a cloud drive
    /// drops the marker anyway). Only loose files at the top get here; the subfolders are not watched.
    /// A name already dated is left as it is (only moved): no preview here, and others may drop
    /// files in a shared folder. "Ranger maintenant", with its preview, may still correct it.
    private func sort(_ urls: [URL], into folder: UserConfig.DatedFolder) {
        var rule = folder.rule
        rule.keepsNameDate = true
        for url in urls where Config.isFileForRules(url) && !isQueued(url) {
            items.append(Item(url: url, source: folder.name, dating: rule))
        }
        trimFinished()
        startWorker()
    }

    /// Files dropped, chosen or pasted (folders: their files), or arriving in a watched folder.
    func add(_ urls: [URL], source: String? = nil, rulesOnly: Bool = false) {
        var files: [URL] = []
        for url in urls {
            // A package (.rtfd, a Pages file saved as a package) is one document, not a folder:
            // filing the files inside would break it. It goes on as one file, and is turned down.
            let kind = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            if kind?.isDirectory == true, kind?.isPackage != true {
                let inside = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                                                                           options: .skipsHiddenFiles)) ?? []
                files += inside.sorted { $0.lastPathComponent < $1.lastPathComponent }
            } else {
                files.append(url)
            }
        }
        // Any file may match a rule; only PDFs and images can be named by the model.
        for url in files where (Config.isSupported(url) && !rulesOnly || !rules.isEmpty) && Config.isFileForRules(url) {
            guard !isQueued(url) else { continue }
            if Marker.isMarked(url) {  // renamed or filed by Archiviste before, whatever its name now
                if source == nil { items.append(Item(url: url, source: nil, phase: .skipped(String(localized: "déjà traité")))) }
                continue
            }
            items.removeAll { $0.url == url && $0.phase == Self.stuckPhase }  // a stalled copy that came through after all
            items.append(Item(url: url, source: source, rulesOnly: rulesOnly))
        }
        trimFinished()
        startWorker()
    }

    /// The next file to read. "Ranger maintenant" only proposes, so its files go on even when paused.
    private func nextItem() -> Item? { items.first { $0.phase == .waiting && (!paused || $0.tidy) } }

    private func startWorker() {
        if worker == nil, nextItem() != nil { worker = Task { await drain() } }
    }

    /// A watched folder adds cards for as long as the app runs (days, weeks): the oldest finished
    /// ones go past this many (they stay in the history). Files still to read or to confirm stay.
    static let keptCards = 100

    private func trimFinished() {
        var extra = items.count { !$0.tidy && !$0.phase.isPending && $0.phase != .proposed } - Self.keptCards
        guard extra > 0 else { return }
        items.removeAll { item in
            guard extra > 0, !item.tidy, !item.phase.isPending, item.phase != .proposed else { return false }
            extra -= 1
            return true
        }
    }

    // MARK: Ranger maintenant

    /// What the last "Ranger maintenant" found besides the files to file.
    struct TidyScan: Equatable {
        var folders: [String]
        var scanned = 0
        var alreadyHandled = 0
        var noRule = 0
        /// Files a relay folder passed on (they are then among the scanned ones of their new folder).
        var relayed = 0
        /// Destination folders whose loose files were looked at for dating.
        var dated: [String] = []
    }

    var tidyScan: TidyScan?
    var tidyItems: [Item] { items.filter(\.tidy) }
    var tidyReady: [Item] { tidyItems.filter { $0.phase == .proposed } }
    var isTidying: Bool { tidyItems.contains { $0.phase.isPending } }

    /// Runs the rules over the files already in the watched folders, like the old Raycast script,
    /// and proposes each match. Nothing moves before "Tout ranger"; the model renames nothing here.
    func tidyNow() {
        guard !tidyScanning else { return }
        tidyScanning = true
        items.removeAll { $0.tidy && !$0.phase.isPending && $0.phase != .proposed }  // last pass's leftovers
        let folders = settings.watchedFolders.filter(\.enabled)
        Task {
            var scan = TidyScan(folders: folders.filter { $0.relay == nil }.map(\.name))
            // 1. Relay folders (a scanner's inbox): their files join the folder they feed, as on arrival.
            // Their destination's watcher takes them as arrivals: not proposed here as well (it
            // would then drop them as already queued, and they would only be filed if kept here).
            var relayed = Set<String>()
            for folder in folders {
                if let relay = folder.relay {
                    let moved = pass(await Self.files(in: folder.url), to: relay)
                    scan.relayed += moved.count
                    relayed.formUnion(moved.map { $0.standardizedFileURL.path })
                }
            }
            // 2. Watched folders: the rules.
            for folder in folders where folder.relay == nil {
                for url in await Self.files(in: folder.url) where !relayed.contains(url.standardizedFileURL.path) {
                    scan.scanned += 1
                    if Marker.isMarked(url) { scan.alreadyHandled += 1; continue }
                    if !isQueued(url) { items.append(Item(url: url, source: folder.name, tidy: true)) }
                }
            }
            // 3. Destinations dated by their rules: loose files at the top go to their year (or month)
            //    subfolder, with the date prefix, like the files the rules file there.
            let watched = Set(folders.map { $0.url.standardizedFileURL.path })
            for (folder, rule) in datedFolders() where !watched.contains(folder.path) {
                let files = await Self.files(in: folder)
                guard !files.isEmpty else { continue }
                scan.dated.append(folder.lastPathComponent)
                for url in files where !isQueued(url) {
                    scan.scanned += 1
                    items.append(Item(url: url, source: folder.lastPathComponent, tidy: true, dating: rule))
                }
            }
            tidyScan = scan
            tidyScanning = false
            startWorker()
        }
    }

    var tidyScanning = false

    /// Being read, proposed, or waiting for its disk: not to be queued a second time (a twin would
    /// try to file a file the first one moves, or make the first one look done).
    private func isQueued(_ url: URL) -> Bool {
        items.contains { $0.url == url && ($0.phase.isPending || $0.phase == .proposed) }
            || waitingForVolume.contains { $0.url == url }
    }

    /// The folders listed under "Classement par date", and only those.
    private func datedFolders() -> [(URL, Rule)] {
        settings.datedFolders.filter(\.enabled).map { ($0.url.standardizedFileURL, $0.rule) }
    }

    /// The files directly in a folder (no subfolders, nothing hidden or still downloading).
    /// Off the main actor: a cloud drive can be slow to list.
    @concurrent private static func files(in folder: URL) async -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                options: .skipsHiddenFiles)) ?? []
        return all.filter { Config.isFileForRules($0) && !FileReadiness.isBusy($0) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Files every proposal as previewed (same folder, name and date: nothing is read again).
    func tidyAll() {
        for item in tidyReady { if let name = item.suggestion?.name { apply(item, name: name) } }
    }

    /// Drops the proposals not filed yet; the files stay where they are.
    func tidyDismiss() {
        for item in tidyItems where item.phase.isPending { item.extraction?.cancel() }
        items.removeAll { $0.tidy && ($0.phase.isPending || $0.phase == .proposed) }
        tidyScan = nil
    }

    /// Nothing to do for this file: say so for a drop, stay silent for a watched folder.
    private func leave(_ item: Item, _ why: String) {
        if item.source == nil { item.phase = .skipped(why) } else { items.removeAll { $0 === item } }
    }

    private func drain() async {
        while let item = nextItem() {
            await process(item)
        }
        worker = nil
    }

    /// Start reading a file (render + OCR, off the main actor) if it isn't already.
    private func startExtraction(_ item: Item) -> Task<Extracted, Error> {
        if let task = item.extraction { return task }
        let task = Task { [url = item.url] in try await Extractor.extract(url) }
        item.extraction = task
        return task
    }

    private func process(_ item: Item) async {
        let t0 = Date()
        defer { item.extraction = nil }  // its page image is no longer needed: don't keep it with the card
        do {
            item.phase = .reading
            // 1. Filing rules, before any model call.
            if let m = await Rules.firstMatch(item.dating.map { [$0] } ?? rules, for: item.url, readDate: readDate,
                                              sorted: settings.datedFolders) {
                item.suggestion = Suggestion(m)
                item.took = Date().timeIntervalSince(t0)
                if m.folder.appendingPathComponent(m.name).standardizedFileURL == item.url.standardizedFileURL {
                    // Already where and how the rule wants it: mark it, so it is not read again.
                    Marker.set(item.url, originalName: item.originalName)
                    if item.tidy { items.removeAll { $0 === item }; tidyScan?.alreadyHandled += 1 } else { item.phase = .unchanged }
                    return
                }
                if item.tidy || settings.confirmBeforeRename && item.source == nil {
                    item.phase = .proposed
                } else if let volume = Volumes.missing(for: m.folder) {
                    park(item, on: volume)
                } else {
                    apply(item, name: m.name)
                }
                return
            }
            if item.tidy {  // no rule: left alone, counted, no card
                items.removeAll { $0 === item }
                tidyScan?.noRule += 1
                return
            }
            // 2. The model, for PDFs and images not named "AAAA-MM-JJ - …" yet.
            guard Config.isSupported(item.url), !item.rulesOnly else { leave(item, String(localized: "aucune règle")); return }
            guard !Naming.isNamed(item.url.lastPathComponent) else {
                leave(item, String(localized: "déjà nommé (« AAAA-MM-JJ - … »)")); return
            }
            let extraction = startExtraction(item)
            // Overlap the next file's OCR with this file's model call: one file ahead, never more.
            if let next = items.first(where: { $0.phase == .waiting }) { _ = startExtraction(next) }
            let ex = try await extraction.value
            guard let engine else { throw EngineError.unavailable("non chargé") }
            item.phase = .analyzing
            guard let s = try await Namer.suggest(item.url, ex, engine: engine, myNames: settings.myNames) else {
                item.phase = .skipped(String(localized: "rien de lisible")); return
            }
            item.suggestion = s
            item.took = Date().timeIntervalSince(t0)
            if s.name == item.url.lastPathComponent {
                Marker.set(item.url, originalName: item.originalName)  // don't ask the model again next time
                item.phase = .unchanged
            } else if settings.confirmBeforeRename && item.source == nil {
                item.phase = .proposed
            } else {
                apply(item, name: s.name)
            }
        } catch {
            item.phase = .failed(error.localizedDescription)
        }
    }

    // MARK: Actions

    /// First rename (with backup), or a later edit of the name.
    func apply(_ item: Item, name rawName: String) {
        var name = rawName.trimmingCharacters(in: .whitespaces)
        let ext = "." + item.url.pathExtension.lowercased()
        if !name.lowercased().hasSuffix(ext) { name += ext }
        let firstRename = item.phase != .done
        // Same name is fine when a rule files it elsewhere (a move, no rename).
        let moves = firstRename && item.suggestion?.match.map { $0.folder.standardizedFileURL != item.url.deletingLastPathComponent().standardizedFileURL } == true
        guard name != item.url.lastPathComponent || moves, !name.contains("/") else { return }
        if firstRename, let folder = item.suggestion?.match?.folder, let volume = Volumes.missing(for: folder) {
            item.phase = .failed(String(localized: "Disque « \(volume) » non connecté"))
            return
        }
        let previous = item.url.path  // a later edit replaces the history entry of this path
        do {
            let final = firstRename
                ? try Files.rename(item.url, to: name, in: item.suggestion?.match?.folder, backupDir: backupDir)
                : try Files.move(item.url, to: name)
            ignore(final)
            item.url = final
            item.phase = .done
            if firstRename { item.addedTags = addTags(to: final, for: item) }
            item.identity = FileIdentity(final)
            var history = recent  // one change, so one write to UserDefaults
            // By path, not by original name: other files arrived as « Scan.pdf » keep their entries.
            // A later edit keeps the entry's id: the notification already shown still undoes it.
            let kept = firstRename ? nil : history.first { $0.path == previous }?.id
            history.removeAll { $0.path == final.path || !firstRename && $0.path == previous }
            var entry = RecentEntry(oldName: item.originalName, oldFolder: item.originalFolder.path, path: final.path,
                                    date: Date(), rule: item.suggestion?.match?.rule.label, identity: item.identity,
                                    tags: item.addedTags.isEmpty ? nil : item.addedTags)
            if let kept { entry.id = kept }
            history.insert(entry, at: 0)
            recent = Array(history.prefix(500))
            if firstRename, !item.tidy, let source = item.source {
                notify(entry, source: source, filed: item.suggestion?.match != nil)
            }
        } catch {
            item.phase = .failed(error.localizedDescription)
        }
    }

    /// Put the original name and folder back (the backup copy stays in the backup folder).
    /// When it cannot be done, the card stays as it was (filed, with its buttons, to try again once
    /// the disk is back) and the reason is shown.
    func undo(_ item: Item) {
        if let problem = undoProblem(item.url, identity: item.identity, backTo: item.originalFolder) {
            NSApp.presentError(NSError(domain: "Archiviste", code: 1, userInfo: [NSLocalizedDescriptionKey: problem]))
            return
        }
        let filed = item.url.path
        do {
            item.url = try restore(item.url, to: item.originalName, in: item.originalFolder, tags: item.addedTags)
            item.addedTags = []
            item.phase = .cancelled
            // This file's entry only: others that arrived under the same name keep theirs.
            recent.removeAll { $0.path == filed }
        } catch {
            NSApp.presentError(error)
        }
    }

    /// Undo from the history or a notification: the file may have left its batch long ago.
    func undo(_ entry: RecentEntry) {
        let folder = entry.oldFolder.map { URL(fileURLWithPath: $0) } ?? entry.url.deletingLastPathComponent()
        if let problem = undoProblem(entry.url, identity: entry.identity, backTo: folder) {
            NSApp.presentError(NSError(domain: "Archiviste", code: 1, userInfo: [NSLocalizedDescriptionKey: problem]))
            return
        }
        do {
            let restored = try restore(entry.url, to: entry.oldName, in: folder, tags: entry.tags ?? [])
            if let item = items.first(where: { $0.url == entry.url }) {
                item.url = restored
                item.addedTags = []
                item.phase = .cancelled
            }
            recent.removeAll { $0.id == entry.id }
        } catch {
            NSApp.presentError(error)
        }
    }

    /// Why undoing would touch the wrong file, nil when it is safe: the file Archiviste left there
    /// has gone (moved, deleted), or another one now has its name, or the folder it came from is on
    /// a disk that is not connected (moving it there would fail with an obscure error).
    private func undoProblem(_ url: URL, identity: FileIdentity?, backTo folder: URL) -> String? {
        // Its own disk first: a file on a share not mounted now has not gone, it comes back with it.
        if let volume = Volumes.missing(for: url.deletingLastPathComponent()) {
            return String(localized: "Disque « \(volume) » non connecté")
        }
        guard let now = FileIdentity(url) else {
            return String(localized: "« \(url.lastPathComponent) » n’est plus là : déplacé ou supprimé depuis, rien n’est annulé")
        }
        if let identity, identity != now {
            return String(localized: "« \(url.lastPathComponent) » est maintenant un autre fichier : rien n’est annulé")
        }
        if let volume = Volumes.missing(for: folder) {
            return String(localized: "Disque « \(volume) » non connecté")
        }
        return nil
    }

    private func restore(_ url: URL, to name: String, in folder: URL, tags: [String] = []) throws -> URL {
        let restored = try Files.move(url, to: name, in: folder)
        // Once moved back only: if the move fails, the file stays filed, with its tags.
        if !tags.isEmpty { try? FinderTags.remove(tags, from: restored) }
        // The name actually given (`… - 1` if the original is taken), or a watched folder
        // would take the restored file, now unmarked, for a new arrival. Watcher events run on
        // the main actor after this returns, so ignoring after the move is in time.
        ignore(restored)
        Marker.clear(restored)
        return restored
    }

    func skip(_ item: Item) { item.phase = .skipped(String(localized: "ignoré")) }

    /// The Finder tags a file gets as it is filed: its rule's, or its type when the model named it
    /// and the setting asks. Returns those actually added (the file may already have some).
    private func addTags(to url: URL, for item: Item) -> [String] {
        var tags: [String] = []
        if let match = item.suggestion?.match {
            tags = match.rule.tagsToAdd
        } else if settings.tagDocumentType, let type = item.suggestion?.fields["type"], !type.isEmpty {
            tags = [type]
        }
        guard !tags.isEmpty else { return [] }
        do {
            return try FinderTags.add(tags, to: url)
        } catch {
            log.error("Étiquettes : \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    // MARK: Disks and shares not connected

    /// A rule files this one to a volume that is not there: it waits, with one notification per
    /// volume, and goes as soon as a volume is mounted (the next pass parks it again if it is not that one).
    private func park(_ item: Item, on volume: String) {
        item.phase = .skipped(String(localized: "en attente du disque « \(volume) »"))
        // The same file dropped again while it waits: one wait (and one card) per file, or the
        // second would try to file a file the first one already moved.
        let stale = waitingForVolume.filter { $0 !== item && $0.url == item.url }
        if !stale.isEmpty {
            items.removeAll { card in stale.contains { $0 === card } }
            waitingForVolume.removeAll { card in stale.contains { $0 === card } }
        }
        if !waitingForVolume.contains(where: { $0 === item }) { waitingForVolume.append(item) }
        notifyMissing(volume)
    }

    private func notifyMissing(_ volume: String) {
        if missingVolumes.insert(volume).inserted, hasBundle {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Disque « \(volume) » non connecté")
            content.body = String(localized: "Les fichiers à y ranger attendent : ils partiront dès qu’il sera branché.")
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "volume-" + volume, content: content, trigger: nil))
        }
    }

    private func volumesChanged(mounted volume: URL?) {
        missingVolumes = missingVolumes.filter { Volumes.missing(for: URL(fileURLWithPath: "/Volumes/" + $0)) != nil }
        if !relayWaiting.isEmpty {  // relay folders whose destination was not there: passed on now if it is
            let waiting = relayWaiting
            relayWaiting.removeAll()
            for (folder, urls) in waiting {
                pass(urls.filter { FileManager.default.fileExists(atPath: $0.path) }, to: folder)
            }
        }
        // Watched folders on a disk or share that was not there when they were set up, or on the
        // volume just mounted (a watcher kept from before it was ejected sees nothing any more):
        // watched afresh, catching up on what arrived meanwhile.
        let prefix = volume.map { $0.standardizedFileURL.path + "/" }
        let rewatch = watchers.filter { path, watcher in
            !watcher.isWatching || prefix.map { (path + "/").hasPrefix($0) } == true
        }.map(\.key)
        if !rewatch.isEmpty {
            for path in rewatch { watchers[path] = nil }
            syncWatchers(catchingUp: Set(rewatch))
        }
        guard !waitingForVolume.isEmpty else { return }
        let waiting = waitingForVolume
        waitingForVolume.removeAll()
        for item in waiting {
            if !FileManager.default.fileExists(atPath: item.url.path) {
                // Its own folder on a disk not there right now (a share that dropped): still waiting.
                if Volumes.missing(for: item.url.deletingLastPathComponent()) != nil {
                    waitingForVolume.append(item)
                } else {
                    items.removeAll { $0 === item }  // moved or deleted meanwhile: a card that would never move
                }
                continue
            }
            // Already being read again (dropped once more after this one waited): that one goes.
            if items.contains(where: { $0 !== item && $0.url == item.url && $0.phase.isPending }) {
                items.removeAll { $0 === item }
                continue
            }
            if !items.contains(where: { $0 === item }) { items.append(item) }  // its card may have been trimmed
            item.phase = .waiting
        }
        startWorker()
    }

    /// The card of a file a watched folder left because it stayed marked as being copied.
    static var stuckPhase: Item.Phase { .skipped(String(localized: "copie interrompue ? laissé de côté")) }

    /// A file a watched folder left because it stayed marked as being copied (a copy cut short?).
    /// The watcher takes it again if it changes; its card then goes.
    private func leaveStuck(_ urls: [URL], source: String) {
        for url in urls where !isQueued(url) {
            log.warning("Copie interrompue ? \(url.path, privacy: .private)")
            items.append(Item(url: url, source: source, phase: Self.stuckPhase))
        }
        trimFinished()
    }

    /// Rules that date a file ask the model for the issue date (the file's date without it).
    var readDate: Rules.DateReader? { engine.map(Namer.dateReader) }

    // MARK: Pause

    /// Paused: dropped files and arrivals in watched folders wait, nothing is renamed or moved.
    var paused = UserDefaults.standard.bool(forKey: "paused") {
        didSet {
            UserDefaults.standard.set(paused, forKey: "paused")
            if !paused { startWorker() }
        }
    }

    // MARK: Rules from a file

    /// The main window's page; set from outside (menu bar icon, a card) before opening it.
    var section: AppSection = .activity
    /// The rule the Rules page shows; set from outside to open one.
    var selectedRuleID: Rule.ID?
    /// A file the Rules window tests as soon as it appears.
    var pendingTest: URL?
    /// Fichier › Nouvelle règle from another page: the Rules page adds one as it appears.
    var pendingNewRule = false

    /// Fichier › Tester un fichier sur les règles: the Rules page shows the result.
    func chooseTestFile() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Tester")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        section = .rules
        pendingTest = url
    }

    /// "Ranger maintenant" found files to file: Tout ranger (⌘↩) can run.
    var canTidyAll: Bool { tidyScan != nil && tidyItems.contains { $0.phase == .proposed } && !tidyItems.contains { $0.phase.isPending } }

    /// The Rules window's undo manager, for changes made from elsewhere (a card, the history):
    /// each step puts the whole list back, so every change must be one of them, or undoing an
    /// earlier one would silently drop it.
    @ObservationIgnored var rulesUndo: UndoManager?
    /// The rule whose fields are being edited: its keystrokes make one undo step, not one each.
    @ObservationIgnored private var editingRule: Rule.ID?

    /// The rule the editor shows is left: what is typed when it comes back is a new undo step.
    func endRuleEdit() { editingRule = nil }

    /// Changes the rules as one undoable step (⌘Z puts the whole list back, ⇧⌘Z redoes).
    /// `editing`: a field of this rule, typed in the editor; following edits of it join the step.
    func changeRules(_ action: String, undo: UndoManager?, editing: Rule.ID? = nil, _ change: (inout [Rule]) -> Void) {
        let before = rules
        change(&rules)
        guard before != rules || before.map(\.id) != rules.map(\.id) else { return }
        let undo = undo ?? rulesUndo
        if let editing, editing == editingRule, undo?.canUndo == true { return }  // the same edit going on
        editingRule = editing
        registerRestore(before, action, undo)
    }

    /// Edits the rule with this id where it is now, as one undoable step with the edits that follow.
    func editRule(_ id: Rule.ID, _ rule: Rule, undo: UndoManager?) {
        changeRules(String(localized: "Modifier la règle"), undo: undo, editing: id) { rules in
            if let i = rules.firstIndex(where: { $0.id == id }) { rules[i] = rule }
        }
    }

    private func registerRestore(_ old: [Rule], _ action: String, _ undo: UndoManager?) {
        guard let undo else { return }
        undo.registerUndo(withTarget: self) { model in
            let now = model.rules
            model.editingRule = nil
            model.rules = old
            if let id = model.selectedRuleID, !old.contains(where: { $0.id == id }) { model.selectedRuleID = nil }
            model.registerRestore(now, action, undo)
        }
        undo.setActionName(action)
    }

    /// A new rule drafted from a file ("files named like this go there, named so"), selected in the
    /// Rules window with the file under test, for the user to adjust.
    /// `dated`: the suggestion comes from "Classement par date", not from one of the rules.
    func makeRule(from url: URL, suggestion: Suggestion? = nil, originalName: String? = nil, dated: Bool = false,
                  undo: UndoManager? = nil) {
        var rule = Rule.draft(from: originalName ?? Marker.originalName(url) ?? url.lastPathComponent,
                              suggestedName: suggestion?.match == nil ? suggestion?.name : nil)
        var at = rules.count
        if let match = suggestion?.match, !dated {  // filed by one of the rules: start from it, right after it
            // As it is now, where it is now: the list may have changed since the file was filed or tested.
            let now = rules.firstIndex { $0.id == match.rule.id }
            rule = now.map { rules[$0] } ?? match.rule
            rule.name = String(localized: "\(rule.label) (variante)")
            at = now.map { $0 + 1 } ?? rules.count
        } else if let match = suggestion?.match {
            // Sorted by a classeur, whose inner rule takes any name: keep only where it files and
            // its prefix, with a name pattern drafted from this file. The subfolder stays the folder's.
            rule.folder = match.rule.folder
            rule.datePrefix = match.rule.datePrefix
        }
        rule.id = UUID()
        changeRules(String(localized: "Nouvelle règle"), undo: undo) { $0.insert(rule, at: min(at, $0.count)) }
        selectedRuleID = rule.id
        pendingTest = url
        section = .rules
    }

    /// Stops the batch only: "Ranger maintenant" has its own way out (`tidyDismiss`).
    func stop() {
        for item in items where !item.tidy && item.phase == .waiting {
            item.extraction?.cancel()
            item.phase = .skipped(String(localized: "arrêté"))
        }
    }

    func clear() { items.removeAll { !$0.tidy && !$0.phase.isPending } }

    func chooseFiles() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.pdf, .image]
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func paste() { add(NSPasteboard.general.fileURLs) }

    func showBackups() { openFolder(backupDir) }

    func openConfigFolder() { openFolder(UserConfig.directory) }

    /// Shows a folder in the Finder, creating it if needed.
    private func openFolder(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    // MARK: Watched folders

    /// Until when each watched folder was watched (path → date), kept across launches so that
    /// what arrived while the app was not running is caught up at the next launch. A folder
    /// added or switched back on starts afresh: its files already there stay as they are.
    private static let watchedUntilKey = "watchedUntil"
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    /// The folders of a readable configuration were watched once, catching up on what arrived
    /// while the app was not running.
    @ObservationIgnored private var caughtUp = false
    /// config.json and config.local.json could be read (`configError` also tells a failed write).
    @ObservationIgnored private var configReadable = true

    /// A folder that could not be watched (its disk not mounted) keeps the date it was last
    /// watched, so what arrived there since is caught up once it is.
    private func markWatched() {
        // Folders unknown while the configuration can't be read: their dates are kept, not dropped.
        guard configReadable else { return }
        let now = Date()
        var dates = (UserDefaults.standard.dictionary(forKey: Self.watchedUntilKey) as? [String: Date] ?? [:])
            .filter { watchers[$0.key] != nil }
        // A disk ejected or a share dropped leaves its watcher open but blind: its date stays
        // where it was, so what arrived there meanwhile is caught up when it comes back.
        for (path, watcher) in watchers where watcher.isWatching && Volumes.missing(for: URL(fileURLWithPath: path)) == nil {
            dates[path] = now
        }
        UserDefaults.standard.set(dates, forKey: Self.watchedUntilKey)
    }

    /// What a watched folder does with what arrives at its top.
    private enum Role {
        /// Rules (name, then content), else the model names it in place (unless rules only).
        case inbox(usesModel: Bool)
        /// Moved as is to another folder.
        case relay(URL)
        /// A classeur: to its year or month subfolder.
        case classeur(UserConfig.DatedFolder)
    }

    /// Read at each arrival, so changing a folder's settings needs no new watcher. An inbox wins
    /// over a classeur for the same folder (the Dossiers page doesn't let a folder be both).
    private func role(for path: String) -> Role? {
        if let inbox = settings.watchedFolders.first(where: { $0.enabled && $0.url.path == path }) {
            return inbox.relay.map(Role.relay) ?? .inbox(usesModel: inbox.usesModel)
        }
        return UserConfig.DatedFolder.find(URL(fileURLWithPath: path), in: settings.datedFolders.filter(\.enabled))
            .map(Role.classeur)
    }

    /// `catchingUp`: folders watched again once their disk is mounted, which catch up like at launch.
    private func syncWatchers(catchingUp: Set<String> = []) {
        let inboxes = settings.watchedFolders.filter(\.enabled).map(\.url.path)
        let classeurs = settings.datedFolders.filter(\.enabled).map(\.url.path)
        let wanted = Set(inboxes + classeurs)
        let until = UserDefaults.standard.dictionary(forKey: Self.watchedUntilKey) as? [String: Date] ?? [:]
        // Only at launch: later, a new watcher is a folder just added or switched on. A launch
        // with a configuration that can't be read lasts until it can: its folders then catch up.
        let launching = !caughtUp
        if configReadable { caughtUp = true }
        for path in watchers.keys where !wanted.contains(path) { watchers[path] = nil }
        for path in wanted where watchers[path] == nil {
            let url = URL(fileURLWithPath: path)
            let since = launching || catchingUp.contains(path) ? until[path] : nil
            watchers[path] = FolderWatcher(url, since: since, accepts: { [weak self] file in
                guard let self, Config.isFileForRules(file) else { return false }
                switch self.role(for: path) {
                case .relay, .classeur: return true  // passed on, or sorted, whoever renamed it before
                case .inbox(let usesModel):
                    guard !Marker.isMarked(file) else { return false }
                    return usesModel && Config.isSupported(file) || !self.rules.isEmpty  // any file may match a rule
                case nil: return false
                }
            }, onStuck: { [weak self] urls in
                self?.leaveStuck(urls, source: url.lastPathComponent)
            }) { [weak self] urls in
                guard let self else { return }
                switch self.role(for: path) {
                case .relay(let to): self.pass(urls, to: to)
                case .classeur(let folder): self.sort(urls, into: folder)
                case .inbox(let usesModel): self.add(urls, source: url.lastPathComponent, rulesOnly: !usesModel)
                case nil: break
                }
            }
        }
        markWatched()
        // Every minute, so a crash or a forced quit loses at most a minute of "watched until".
        // Overlap is harmless: what was already handled carries the marker and is skipped.
        if heartbeat == nil {
            heartbeat = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    self?.markWatched()
                }
            }
        }
    }

    /// Relay folder: move as is; the destination's own watcher (if any) takes it from there.
    @discardableResult
    private func pass(_ urls: [URL], to folder: URL) -> [URL] {
        // Its destination on a disk or share not connected: they wait for it, rather than going
        // into a folder made on the Mac under /Volumes, or failing once and never again.
        if let volume = Volumes.missing(for: folder) {
            let waiting = relayWaiting[folder] ?? []
            relayWaiting[folder] = waiting + urls.filter { !waiting.contains($0) }  // once each, however often found
            notifyMissing(volume)
            return []
        }
        var moved: [URL] = []
        for url in urls {
            do {
                moved.append(try Files.move(url, to: url.lastPathComponent, in: folder))
            } catch {
                log.error("Relais \(url.lastPathComponent, privacy: .public) : \(error.localizedDescription, privacy: .public)")
            }
        }
        return moved
    }

    /// A file we just renamed or restored must not look like a new arrival.
    private func ignore(_ url: URL) {
        watchers[url.deletingLastPathComponent().path]?.ignore(url)
    }

    /// Adds inboxes. A folder already listed (as an inbox or a classeur) stays as it is: the
    /// names of those left out come back, for the page to say why.
    @discardableResult
    func addFolder() -> [String] {
        addFolders { settings.watchedFolders.append(UserConfig.Folder(path: $0.path)) }
    }

    /// Adds classeurs, by year by default; same rule as `addFolder` for folders already listed.
    @discardableResult
    func addClasseur() -> [String] {
        addFolders { settings.datedFolders.append(UserConfig.DatedFolder(path: $0.path)) }
    }

    private func addFolders(_ add: (URL) -> Void) -> [String] {
        var already: [String] = []
        for url in chooseFolders(multiple: true) {
            if settings.isListed(url) { already.append(url.lastPathComponent) } else { add(url) }
        }
        return already
    }

    /// A file from a watched folder was renamed: say so, with Annuler and Afficher dans le Finder.
    private func notify(_ entry: RecentEntry, source: String, filed: Bool) {
        guard hasBundle else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Archiviste · dossier \(source)")
        content.body = filed
            ? String(localized: "Rangé dans \(entry.url.deletingLastPathComponent().lastPathComponent) : « \(entry.newName) »")
            : String(localized: "Nouveau fichier renommé : « \(entry.newName) »")
        content.categoryIdentifier = Notifications.renamed
        content.userInfo = [Notifications.entry: entry.id.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: entry.id.uuidString, content: content, trigger: nil))
    }

    // MARK: Housekeeping, login item

    func runHousekeeping() async {
        let r = await Files.housekeeping(backupDir, backupMaxAgeDays: settings.backupMaxAge,
                                         expireMaxAgeDays: settings.expireMaxAge)
        lastHousekeeping = String(localized: "\(r.purged.count) sauvegarde(s) supprimée(s)") + ", "
            + String(localized: "\(r.trashed.count) élément(s) mis à la corbeille")
        log.info("Ménage : \(r.purged.count) sauvegarde(s), \(r.trashed.count) élément(s) à la corbeille")
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log.error("Ouverture au démarrage : \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Persistence

    /// The settings window only ever writes this Mac's overrides (config.local.json).
    private func saveConfig() {
        guard configError == nil else { return }
        do {
            try settings.saveLocal()
            localKeys = UserConfig.localKeys()
        } catch {
            configError = String(localized: "Enregistrement impossible : \(error.localizedDescription)")
        }
    }

    /// Reload both files (at launch, and whenever one changes, e.g. after `chezmoi apply`).
    func reloadConfig() {
        loaded = false
        defer {
            loaded = true
            migrateSubfolders()
        }
        do {
            let fresh = try Rules.load()
            rulesError = nil
            if fresh != rules {  // == ignores ids
                // Rules unchanged by the edit keep their ids: selection, tester and variants find them.
                var unused = rules
                rules = fresh.map { rule in
                    var rule = rule
                    if let i = unused.firstIndex(of: rule) { rule.id = unused.remove(at: i).id }
                    return rule
                }
                // Edited outside (an editor, `chezmoi apply`): undoing would put back a list that no longer is.
                rulesUndo?.removeAllActions(withTarget: self)
                editingRule = nil
            }
        } catch {
            rulesError = String(localized: "rules.json illisible : \(error.localizedDescription)")
        }
        do {
            let fresh = try UserConfig.load()
            configError = nil
            configReadable = true
            localKeys = UserConfig.localKeys()
            if fresh != settings { settings = fresh }  // its didSet follows a change of watched folders
        } catch {
            configError = String(localized: "Configuration illisible : \(error.localizedDescription)")
            configReadable = false
        }
    }

    /// Old rules.json files give rules their own year or month subfolder: it moves to the
    /// destination folders (classeurs), written to rules.json and config.local.json. Once.
    private func migrateSubfolders() {
        guard rulesError == nil, configError == nil else { return }
        var newRules = rules, newSettings = settings
        guard newSettings.migrateSubfolders(&newRules) else { return }
        // The old file, as it was, in case an older Archiviste (or another Mac) still needs it.
        let copy = Rules.fileURL.deletingLastPathComponent().appendingPathComponent("rules.before-classeurs.json")
        if !FileManager.default.fileExists(atPath: copy.path) { try? FileManager.default.copyItem(at: Rules.fileURL, to: copy) }
        log.info("Sous-dossiers des règles déplacés vers les classeurs")
        settings = newSettings  // config.local.json first: no rule loses its subfolder meanwhile
        rules = newRules
    }

    /// Drop this Mac's overrides: back to config.json.
    func resetLocalConfig() {
        try? FileManager.default.removeItem(at: UserConfig.localFileURL)
        reloadConfig()
    }

    private func watchConfig() {
        try? FileManager.default.createDirectory(at: UserConfig.directory, withIntermediateDirectories: true)
        let fd = open(UserConfig.directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reloadConfig() } }
        src.setCancelHandler { close(fd) }
        src.resume()
        configSource = src
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
