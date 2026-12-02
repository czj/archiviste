import Foundation

/// Personal settings, shared by the app and the CLI, in one file:
/// `~/.config/archiviste/config.json` (or `$XDG_CONFIG_HOME/archiviste/config.json`).
/// The settings window writes it, and it can also be edited by hand or kept in a dotfiles
/// repo: the app changes only the keys whose value changed, and keeps the others (unknown
/// ones too) as written. Before each change, the previous version can go to `backups/`
/// (see `Backups`). Up to 1.6, a `config.local.json` layer overrode it: merged in once.
///
/// Every key is optional; paths may start with `~`.
///
///     {
///       "backupDir": "~/Documents/Archives",
///       "backupMaxAgeDays": 180,
///       "expireMaxAgeDays": 548,
///       "watchedFolders": [{ "path": "~/Downloads", "enabled": true },
///                          { "path": "~/Scans inbox", "moveTo": "~/Desktop" },
///                          { "path": "~/Desktop", "rulesOnly": true }],
///       "confirmBeforeRename": false,
///       "myNames": ["Camille Martin", "Martin Conseil"],
///       "tagDocumentType": true,
///       "mailLabels": [{ "label": "Achats", "folder": "~/Documents/Achats", "since": "2026-12-01" }],
///       "mailBodyAsPDF": false
///     }
public struct UserConfig: Codable, Equatable, Sendable {
    public struct Folder: Codable, Equatable, Hashable, Sendable, Identifiable {
        public var path: String
        public var enabled = true
        /// A relay folder (a scanner app's inbox, say): what lands here is only moved there,
        /// where the rules and the model take it if that folder is watched too.
        public var moveTo: String?
        /// Rules only: what no rule takes stays as it is, the model names nothing here (Downloads,
        /// the Desktop: full of files to keep under their name). Written only when set.
        public var rulesOnly: Bool?
        public var id: String { path }
        public var url: URL { UserConfig.expand(path) }
        public var name: String { url.lastPathComponent }
        public var relay: URL? { moveTo.flatMap { $0.isEmpty ? nil : UserConfig.expand($0) } }
        /// Files no rule takes are named by the model (PDFs and images), unless rules only.
        public var usesModel: Bool { rulesOnly != true }

        public init(path: String, enabled: Bool = true, moveTo: String? = nil) {
            self.path = UserConfig.abbreviate(path)
            self.enabled = enabled
            self.moveTo = moveTo.map(UserConfig.abbreviate)
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            path = try c.decode(String.self, forKey: .path)
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
            moveTo = try c.decodeIfPresent(String.self, forKey: .moveTo)
            rulesOnly = try c.decodeIfPresent(Bool.self, forKey: .rulesOnly)
        }
    }

    /// Where originals are copied ("RENAME BACKUP <date> - …") before a rename.
    /// Archiviste Dev's own by default: its housekeeping never deletes the real app's backups.
    public var backupDir = Release.isDevBuild ? "~/Documents/Archiviste Dev/Originaux" : "~/Documents/Archiviste/Originaux"
    /// Backups older than this are deleted (0 = never).
    public var backupMaxAgeDays = 180
    /// Other files in backupDir added longer ago go to the Trash (0 = never).
    public var expireMaxAgeDays = 0
    /// Inboxes (Downloads, Desktop, a scanner's folder): each file arriving here goes through the
    /// rules (name, then content), else the model names it in place. Or a relay (`moveTo`).
    public var watchedFolders: [Folder] = []
    /// Dropped files: show the name and wait for "Renommer".
    public var confirmBeforeRename = false
    /// The user's own names (person, companies): on their documents they are the recipient, never
    /// the issuer. Told to the model, and taken out of the issuer if it gives one anyway.
    public var myNames: [String] = []
    /// Files the model names get a Finder tag of their type ("Facture", "Relevé de compte"), to find
    /// them again in the Finder or Spotlight. Rules give their own tags.
    public var tagDocumentType = false
    /// Classeurs, sorted by date: a file landing at the top, put there by hand or by a rule, goes
    /// to its year (or month) subfolder, dated. Watched like the inboxes; "Ranger maintenant" sorts
    /// the files already there. Only these: never a folder that is not listed.
    public var datedFolders: [DatedFolder] = []

    /// Gmail labels (folders of the account in Apple Mail): the PDFs of their mails go to
    /// `folder`, which Archiviste watches like an inbox. Read while Mail is open.
    public var mailLabels: [MailLabel] = []
    /// A labelled mail without a PDF: saved as a PDF of its text (true), or given the
    /// "Archiviste/À récupérer" label, as the invoice is on the sender's site (false).
    public var mailBodyAsPDF = false
    /// Before the app changes config.json or rules.json, the previous version is copied to
    /// `backups/`, at most once a day per file; the `configBackupsKept` newest stay.
    public var configBackups = true
    public var configBackupsKept = 30
    /// How many daily backups to keep; nil when they are off.
    public var backupsKept: Int? { configBackups ? max(1, configBackupsKept) : nil }

    public struct MailLabel: Codable, Equatable, Hashable, Sendable, Identifiable {
        public var label: String
        public var folder: String
        public var enabled = true
        /// "AAAA-MM-JJ": mails received earlier are left alone (those filed before Archiviste).
        public var since: String?
        public var id: String { label }
        public var url: URL { UserConfig.expand(folder) }

        public init(label: String, folder: String, enabled: Bool = true, since: String? = nil) {
            self.label = label
            self.folder = UserConfig.abbreviate(folder)
            self.enabled = enabled
            self.since = since
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            label = try c.decode(String.self, forKey: .label)
            folder = try c.decode(String.self, forKey: .folder)
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
            since = try c.decodeIfPresent(String.self, forKey: .since)
        }

        /// Midnight, local time, of `since`; nil if not set or not a date.
        public var sinceDate: Date? { since.flatMap { Day(iso: $0) }?.date() }
    }

    public struct DatedFolder: Codable, Equatable, Hashable, Sendable, Identifiable {
        public var path: String
        public var subfolder: Rule.Subfolder = .year
        public var datePrefix = true
        public var enabled = true
        public var id: String { path }
        public var url: URL { UserConfig.expand(path) }
        public var name: String { url.lastPathComponent }

        public init(path: String, subfolder: Rule.Subfolder = .year, datePrefix: Bool = true, enabled: Bool = true) {
            self.path = UserConfig.abbreviate(path)
            self.subfolder = subfolder
            self.datePrefix = datePrefix
            self.enabled = enabled
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            path = try c.decode(String.self, forKey: .path)
            subfolder = try c.decodeIfPresent(Rule.Subfolder.self, forKey: .subfolder) ?? .year
            datePrefix = try c.decodeIfPresent(Bool.self, forKey: .datePrefix) ?? true
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        }

        /// The rule that dates a loose file of this folder (matches any name).
        public var rule: Rule {
            Rule(name: String(localized: "Sort by date"), filename: ".", folder: path, subfolder: subfolder, datePrefix: datePrefix)
        }

        /// The classeur for `folder`, if it is one. Switched off or not: `enabled` only stops
        /// watching it, the rules filing there still use its subfolder.
        public static func find(_ folder: URL, in list: [DatedFolder]) -> DatedFolder? {
            let path = folder.standardizedFileURL.path
            return list.first { $0.url.standardizedFileURL.path == path }
        }
    }

    /// Rules used to carry the year or month subfolder themselves; it now belongs to the
    /// destination folder. Each rule's subfolder moves to a classeur for its folder (added with the
    /// rule's settings when there is none; an existing one keeps its own), then leaves the rule.
    /// A rule whose folder ends up with no enabled classeur keeps it, still honored. Lossless:
    /// every file goes where it went before. Returns whether anything changed.
    @discardableResult
    public mutating func migrateSubfolders(_ rules: inout [Rule]) -> Bool {
        var changed = false
        for i in rules.indices where rules[i].subfolder != .none && !rules[i].folder.isEmpty {
            let url = UserConfig.expand(rules[i].folder)
            if !datedFolders.contains(where: { UserConfig.same($0.url, url) }) {
                datedFolders.append(DatedFolder(path: rules[i].folder, subfolder: rules[i].subfolder,
                                                datePrefix: rules[i].datePrefix))
                changed = true
            }
            if DatedFolder.find(url, in: datedFolders) != nil {
                rules[i].subfolder = .none
                changed = true
            }
        }
        return changed
    }

    /// The folder's role, for the UI and the watchers: an inbox (or relay) wins over a classeur,
    /// as a folder can't be both. Disabled entries count: they still say what the folder is.
    public func isInbox(_ url: URL) -> Bool {
        watchedFolders.contains { UserConfig.same($0.url, url) }
    }

    /// Listed already, as an inbox or as a classeur (enabled or not).
    public func isListed(_ url: URL) -> Bool {
        isInbox(url) || datedFolders.contains { UserConfig.same($0.url, url) }
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = UserConfig()
        backupDir = try c.decodeIfPresent(String.self, forKey: .backupDir) ?? d.backupDir
        backupMaxAgeDays = try c.decodeIfPresent(Int.self, forKey: .backupMaxAgeDays) ?? d.backupMaxAgeDays
        expireMaxAgeDays = try c.decodeIfPresent(Int.self, forKey: .expireMaxAgeDays) ?? d.expireMaxAgeDays
        watchedFolders = try c.decodeIfPresent([Folder].self, forKey: .watchedFolders) ?? d.watchedFolders
        confirmBeforeRename = try c.decodeIfPresent(Bool.self, forKey: .confirmBeforeRename) ?? d.confirmBeforeRename
        datedFolders = try c.decodeIfPresent([DatedFolder].self, forKey: .datedFolders) ?? d.datedFolders
        myNames = try c.decodeIfPresent([String].self, forKey: .myNames) ?? d.myNames
        tagDocumentType = try c.decodeIfPresent(Bool.self, forKey: .tagDocumentType) ?? d.tagDocumentType
        mailLabels = try c.decodeIfPresent([MailLabel].self, forKey: .mailLabels) ?? d.mailLabels
        mailBodyAsPDF = try c.decodeIfPresent(Bool.self, forKey: .mailBodyAsPDF) ?? d.mailBodyAsPDF
        configBackups = try c.decodeIfPresent(Bool.self, forKey: .configBackups) ?? d.configBackups
        configBackupsKept = try c.decodeIfPresent(Int.self, forKey: .configBackupsKept) ?? d.configBackupsKept
    }

    public var backupURL: URL { Self.expand(backupDir) }
    public var backupMaxAge: Int? { backupMaxAgeDays > 0 ? backupMaxAgeDays : nil }
    public var expireMaxAge: Int? { expireMaxAgeDays > 0 ? expireMaxAgeDays : nil }

    /// `archiviste-dev` for Archiviste Dev, so a test build never touches the real settings and rules.
    public static var directory: URL {
        if Release.isDevBuild { return configBase.appendingPathComponent("archiviste-dev") }
        _ = migrated
        return configBase.appendingPathComponent("archiviste")
    }

    private static var configBase: URL {
        let env = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 }
        return env.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
    }

    /// Up to 1.0 the app was called PDF Namer: its folders move once, on first use by the app or the command.
    private static let migrated: Void = migrateLegacyFolders(
        configBase: configBase, documents: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents"))

    /// `<configBase>/pdf-namer` becomes `<configBase>/archiviste`, a link staying at the old place
    /// (for dotfiles or another Mac still on PDF Namer). The default backup folder,
    /// `~/Documents/PDF Namer`, follows when no config file names another one.
    /// Nothing moves when the new folder already exists.
    static func migrateLegacyFolders(configBase: URL, documents: URL) {
        let fm = FileManager.default
        let old = configBase.appendingPathComponent("pdf-namer"), new = configBase.appendingPathComponent("archiviste")
        let oldIsFolder = (try? old.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
        if oldIsFolder, !fm.fileExists(atPath: new.path) {
            if (try? fm.moveItem(at: old, to: new)) != nil {
                try? fm.createSymbolicLink(at: old, withDestinationURL: new)
            }
        }
        let names = [new.appendingPathComponent("config.json"), new.appendingPathComponent("config.local.json")]
        let customBackup = names.contains { url in
            (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["backupDir"] != nil
        }
        let oldBackups = documents.appendingPathComponent("PDF Namer"), newBackups = documents.appendingPathComponent("Archiviste")
        if !customBackup, fm.fileExists(atPath: oldBackups.path), !fm.fileExists(atPath: newBackups.path) {
            try? fm.moveItem(at: oldBackups, to: newBackups)
        }
    }

    /// The settings, read by the command and read and written by the app.
    public static var fileURL: URL { directory.appendingPathComponent("config.json") }

    /// A JSON object file as a dictionary; [:] when missing. A file that exists but can't be
    /// read, or isn't a JSON object, throws (naming it), and is never overwritten.
    static func object(at url: URL) throws -> [String: Any] {
        guard let data = try contents(of: url) else { return [:] }
        let obj: Any
        do { obj = try JSONSerialization.jsonObject(with: data) } catch {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path, NSUnderlyingErrorKey: error])
        }
        guard let dict = obj as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        return dict
    }

    static func decode(_ obj: [String: Any]) throws -> UserConfig {
        try JSONDecoder().decode(UserConfig.self, from: JSONSerialization.data(withJSONObject: obj))
    }

    /// config.json (defaults for the keys it lacks), after merging in a config.local.json
    /// left by an older version.
    public static func load(from url: URL = fileURL, now: Date = Date()) throws -> UserConfig {
        try migrateLocalFile(into: url, now: now)
        return try decode(object(at: url))
    }

    /// Up to 1.6 the settings window wrote this Mac's overrides to config.local.json, whose
    /// keys won one by one over config.json. Once: they are merged into config.json, then the
    /// file goes to `backups/` (with config.json as it was, when it changes), whatever the
    /// backup setting. Nothing changes if either file can't be read or the result can't be
    /// decoded. Run again after a crash halfway, it gives the same result.
    @discardableResult
    static func migrateLocalFile(into url: URL, now: Date = Date()) throws -> Bool {
        let fm = FileManager.default
        let local = url.deletingLastPathComponent().appendingPathComponent("config.local.json")
        guard fm.fileExists(atPath: local.path) else { return false }
        let base = try object(at: url), overrides = try object(at: local)
        let merged = base.merging(overrides) { $1 }
        _ = try decode(merged)
        let backups = Backups.folder(for: url)
        try fm.createDirectory(at: backups, withIntermediateDirectories: true)
        let stamp = Backups.stamp(now, time: true)
        if !NSDictionary(dictionary: merged).isEqual(to: base) {
            // Never over a copy made the same second by another process (the app and the
            // command migrating at once): that one holds config.json from before the merge.
            let copy = backups.appendingPathComponent("config-\(stamp).json")
            if fm.fileExists(atPath: url.path), !fm.fileExists(atPath: copy.path) {
                try Data(contentsOf: url).write(to: copy, options: .atomic)
            }
            try write(merged, to: url, backups: nil)
        }
        try moveIfPresent(local, to: backups.appendingPathComponent("config.local-\(stamp).json"))
        return true
    }

    /// Moves `from` to `to`; done already when `from` is gone (the app and the command
    /// migrating at the same time: the other one moved it).
    static func moveIfPresent(_ from: URL, to: URL) throws {
        do { try FileManager.default.moveItem(at: from, to: to) } catch {
            if !FileManager.default.fileExists(atPath: from.path), !isLink(from) { return }
            throw error
        }
    }

    /// Writes the keys whose value differs both from `base` (the settings as last loaded) and
    /// from what the file holds now: a key changed in the file since `base` was read (by hand,
    /// by a dotfiles manager) keeps the file's value. Without `base`, the file as it is now.
    /// So defaults never written stay out, a hand-written file keeps its unknown keys, and
    /// nothing at all is written when no key changed. The previous version goes to
    /// `backups/` first, if they are on. Returns the settings the file now holds.
    @discardableResult
    public func save(to url: URL = fileURL, since base: UserConfig? = nil, now: Date = Date()) throws -> UserConfig {
        var file = try Self.object(at: url)
        let onDisk = try Self.decode(file)
        let current = try Self.dictionary(onDisk), before = try base.map(Self.dictionary) ?? current
        func same(_ a: Any?, _ b: Any) -> Bool { a.map { ($0 as AnyObject).isEqual(b) } ?? false }
        var changed = false
        for (key, value) in try Self.dictionary(self) where !same(before[key], value) && !same(current[key], value) {
            file[key] = value
            changed = true
        }
        guard changed else { return onDisk }
        try Self.write(file, to: url, backups: backupsKept, now: now)
        return try Self.decode(file)
    }

    static func dictionary(_ c: UserConfig) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(c)) as? [String: Any] ?? [:]
    }

    static func write(_ obj: [String: Any], to url: URL, backups: Int?, now: Date = Date()) throws {
        try writeJSON(JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
                      to: url, backups: backups, now: now)
    }

    /// A JSON file as people read and version it: one atomic write, ending with a newline;
    /// none when the content is the same. A link (a dotfiles manager's) stays a link: its target
    /// is written. With `backups`, the previous content is kept first (`Backups.keep`).
    static func writeJSON(_ data: Data, to url: URL, backups: Int? = nil, now: Date = Date()) throws {
        let fm = FileManager.default
        let new = data + Data("\n".utf8)
        let old = try contents(of: url)  // throws for a link to nothing: never replaced by a file
        let target = url.resolvingSymlinksInPath()
        guard old != new else { return }
        if let old, let backups { try Backups.keep(old, of: url, count: backups, now: now) }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try new.write(to: target, options: .atomic)
    }

    /// A file's content; nil when there is none. A link whose target is missing (a dotfiles
    /// folder moved or not checked out yet) throws: reading it as missing would load the
    /// defaults, and the next write would replace the link with a file.
    static func contents(of url: URL) throws -> Data? {
        if FileManager.default.fileExists(atPath: url.path) { return try Data(contentsOf: url) }
        guard isLink(url) else { return nil }
        throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
    }

    static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    public static func expand(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    /// Same folder, however written ("/F/A/" and "/F/A": URLs differ, paths don't).
    public static func same(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.path == b.standardizedFileURL.path
    }

    public static func abbreviate(_ path: String) -> String {
        ((path as NSString).expandingTildeInPath as NSString).abbreviatingWithTildeInPath
    }
}

/// Earlier versions of config.json and rules.json, in `backups/` next to them:
/// `config-2026-12-02.json`, at most one a day per file (the content before the day's first
/// change). The copies made when config.local.json is merged in (`config.local-2026-12-02-153000.json`,
/// `config-2026-12-02-153000.json`) are never pruned.
public enum Backups {
    public static var directory: URL { folder(for: UserConfig.fileURL) }

    static func folder(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent("backups")
    }

    /// Gregorian, local time, whatever calendar the Mac uses: names sort by date.
    static func stamp(_ date: Date, time: Bool = false) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Day.calendar
        f.timeZone = .current
        f.dateFormat = time ? "yyyy-MM-dd-HHmmss" : "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// `old` (the content of `url` before a write) as today's backup, unless today has one;
    /// then only the `count` newest backups of that file stay.
    static func keep(_ old: Data, of url: URL, count: Int, now: Date) throws {
        let fm = FileManager.default
        let dir = folder(for: url), name = url.deletingPathExtension().lastPathComponent
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let today = dir.appendingPathComponent("\(name)-\(stamp(now)).json")
        if !fm.fileExists(atPath: today.path) { try old.write(to: today, options: .atomic) }
        let daily = try fm.contentsOfDirectory(atPath: dir.path).filter { isDaily($0, of: name) }.sorted()
        for file in daily.dropLast(max(1, count)) { try? fm.removeItem(at: dir.appendingPathComponent(file)) }
    }

    /// `<name>-YYYY-MM-DD.json`, nothing else.
    static func isDaily(_ file: String, of name: String) -> Bool {
        guard file.hasPrefix(name + "-"), file.hasSuffix(".json") else { return false }
        let date = file.dropFirst(name.count + 1).dropLast(5)
        return date.count == 10 && Day(iso: String(date)) != nil
    }
}
