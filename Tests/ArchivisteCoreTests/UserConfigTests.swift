import Foundation
import Testing
@testable import ArchivisteCore

private func write(_ json: String, _ url: URL) throws { try Data(json.utf8).write(to: url) }

@Test func `partial config: defaults for the rest`() throws {
    let json = #"{"backupDir": "~/Archives", "watchedFolders": [{"path": "~/Downloads"}]}"#
    let c = try JSONDecoder().decode(UserConfig.self, from: Data(json.utf8))
    #expect(c.backupDir == "~/Archives")
    #expect(c.backupURL.path == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Archives").path)
    #expect(c.watchedFolders == [UserConfig.Folder(path: "~/Downloads", enabled: true)])
    #expect(c.backupMaxAgeDays == 180)
    #expect(c.expireMaxAge == nil)  // trashing is opt-in
    #expect(!c.confirmBeforeRename)
}

private func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

/// Noon, local time, on that day.
private func noon(_ iso: String) -> Date { Day(iso: iso)!.date().addingTimeInterval(12 * 3600) }

private func backups(_ dir: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("backups").path)) ?? []).sorted()
}

@Test func `config.local.json is merged into config.json once, then kept in backups`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let shared = dir.appendingPathComponent("config.json"), local = dir.appendingPathComponent("config.local.json")
    let sharedText = #"{"backupDir": "~/Archives", "expireMaxAgeDays": 548, "myOwnNote": "kept"}"#
    let localText = #"{"expireMaxAgeDays": 0, "watchedFolders": [{"path": "~/Scans"}]}"#
    try write(sharedText, shared)
    try write(localText, local)

    let c = try UserConfig.load(from: shared, now: noon("2026-12-02"))
    #expect(c.backupDir == "~/Archives")
    #expect(c.expireMaxAgeDays == 0)
    #expect(c.watchedFolders.map(\.path) == ["~/Scans"])
    #expect(!FileManager.default.fileExists(atPath: local.path))
    let merged = try read(shared)
    #expect(merged.contains(#""expireMaxAgeDays" : 0"#) && merged.contains(#""myOwnNote" : "kept""#))
    #expect(backups(dir) == ["config-2026-12-02-120000.json", "config.local-2026-12-02-120000.json"])
    #expect(try read(dir.appendingPathComponent("backups/config.local-2026-12-02-120000.json")) == localText)
    #expect(try read(dir.appendingPathComponent("backups/config-2026-12-02-120000.json")) == sharedText)

    #expect(try UserConfig.load(from: shared, now: noon("2026-12-03")) == c)  // again: nothing more happens
    #expect(try read(shared) == merged)
    #expect(backups(dir).count == 2)
}

@Test func `config.local.json alone becomes config.json`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let shared = dir.appendingPathComponent("config.json"), local = dir.appendingPathComponent("config.local.json")
    try write(#"{"myNames": ["Alice"]}"#, local)
    #expect(try UserConfig.load(from: shared, now: noon("2026-12-02")).myNames == ["Alice"])
    #expect(try read(shared) == "{\n  \"myNames\" : [\n    \"Alice\"\n  ]\n}\n")
    #expect(backups(dir) == ["config.local-2026-12-02-120000.json"])
}

@Test func `migration: an unreadable file changes nothing`() throws {
    for (sharedText, localText) in [(#"{"backupDir": "~/A"}"#, "{ oops"), ("{ oops", #"{"backupDir": "~/A"}"#),
                                    (#"{"backupDir": "~/A"}"#, #"{"backupMaxAgeDays": "soon"}"#)] {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let shared = dir.appendingPathComponent("config.json"), local = dir.appendingPathComponent("config.local.json")
        try write(sharedText, shared)
        try write(localText, local)
        #expect(throws: (any Error).self) { try UserConfig.load(from: shared) }
        #expect(try read(shared) == sharedText)
        #expect(try read(local) == localText)
        #expect(backups(dir).isEmpty)
    }
}

@Test func `saving writes changed keys only, keeps the rest as written`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("config.json")
    let text = #"{"backupDir": "~/Archives", "expireMaxAgeDays": 548, "myOwnNote": "kept"}"#
    try write(text, url)

    var c = try UserConfig.load(from: url)
    try c.save(to: url)  // nothing changed: the hand-written file stays as it is
    #expect(try read(url) == text)
    #expect(backups(dir).isEmpty)

    c.watchedFolders = [UserConfig.Folder(path: FileManager.default.homeDirectoryForCurrentUser.path + "/Scans")]
    try c.save(to: url, now: noon("2026-12-02"))
    let saved = try read(url)
    #expect(saved.contains(#""path" : "~/Scans""#))
    #expect(saved.contains(#""myOwnNote" : "kept""#))
    #expect(!saved.contains("mailLabels"))  // defaults never written stay out
    #expect(saved.hasSuffix("}\n"))
    #expect(try UserConfig.load(from: url) == c)
    #expect(backups(dir) == ["config-2026-12-02.json"])
    #expect(try read(dir.appendingPathComponent("backups/config-2026-12-02.json")) == text)
}

@Test func `backups: one a day, the first version of the day`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("config.json")
    try write(#"{"backupMaxAgeDays": 1}"#, url)
    var c = try UserConfig.load(from: url)
    for days in 2...4 {
        c.backupMaxAgeDays = days
        try c.save(to: url, now: noon("2026-12-02").addingTimeInterval(Double(days) * 60))
    }
    #expect(backups(dir) == ["config-2026-12-02.json"])
    #expect(try read(dir.appendingPathComponent("backups/config-2026-12-02.json")) == #"{"backupMaxAgeDays": 1}"#)
    c.backupMaxAgeDays = 5
    try c.save(to: url, now: noon("2026-12-03"))
    #expect(backups(dir) == ["config-2026-12-02.json", "config-2026-12-03.json"])
    #expect(try UserConfig.load(from: dir.appendingPathComponent("backups/config-2026-12-03.json")).backupMaxAgeDays == 4)
}

@Test func `backups: none when turned off`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("config.json")
    try write(#"{"configBackups": false}"#, url)
    var c = try UserConfig.load(from: url)
    #expect(c.backupsKept == nil)
    c.myNames = ["Alice"]
    try c.save(to: url)
    try Rules.save([Rule(filename: "x")], to: dir.appendingPathComponent("rules.json"), backups: c.backupsKept)
    try Rules.save([Rule(filename: "y")], to: dir.appendingPathComponent("rules.json"), backups: c.backupsKept)
    #expect(backups(dir).isEmpty)
}

@Test func `backups: only the newest kept, per file`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let rules = dir.appendingPathComponent("rules.json"), folder = dir.appendingPathComponent("backups")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for name in ["config-2026-11-01.json", "config.local-2026-11-01-120000.json", "rules-notes.json"] {
        try write("{}", folder.appendingPathComponent(name))
    }
    for (i, day) in ["2026-11-28", "2026-11-29", "2026-11-30", "2026-12-01", "2026-12-02"].enumerated() {
        try Rules.save([Rule(filename: "r\(i)")], to: rules, backups: 3, now: noon(day))
    }
    #expect(backups(dir) == ["config-2026-11-01.json", "config.local-2026-11-01-120000.json", "rules-2026-11-30.json",
                             "rules-2026-12-01.json", "rules-2026-12-02.json", "rules-notes.json"])
    #expect(try Rules.load(from: folder.appendingPathComponent("rules-2026-12-02.json")) == [Rule(filename: "r3")])
}

@Test func `a linked config.json stays a link`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let real = dir.appendingPathComponent("dotfiles.json"), url = dir.appendingPathComponent("config.json")
    try write(#"{"myNames": ["Alice"]}"#, real)
    try FileManager.default.createSymbolicLink(at: url, withDestinationURL: real)
    var c = try UserConfig.load(from: url)
    c.myNames = ["Bob"]
    try c.save(to: url, now: noon("2026-12-02"))
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: url.path) == real.path)
    #expect(try UserConfig.load(from: real).myNames == ["Bob"])
    #expect(try read(dir.appendingPathComponent("backups/config-2026-12-02.json")) == #"{"myNames": ["Alice"]}"#)
}

@Test func `saving keeps a key changed in the file since it was loaded`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("config.json")
    try write(#"{"myNames": ["Alice"], "backupMaxAgeDays": 90}"#, url)
    let loaded = try UserConfig.load(from: url)
    try write(#"{"myNames": ["Alice", "Bob"], "backupMaxAgeDays": 90}"#, url)  // a git pull at the link's target, unseen

    var c = loaded
    c.backupMaxAgeDays = 30
    let saved = try c.save(to: url, since: loaded)
    #expect(saved.myNames == ["Alice", "Bob"])  // not put back to ["Alice"]
    #expect(saved.backupMaxAgeDays == 30)
    #expect(try UserConfig.load(from: url) == saved)

    // Set here to what the file already holds: nothing to write.
    var d = saved
    d.myNames = ["Alice", "Bob"]
    #expect(try d.save(to: url, since: loaded) == saved)
}

/// The app saves again before reloading (several folders added at once): its base is then the
/// settings it saved, still without the file's newer keys, which must survive the second save.
@Test func `two saves before a reload keep a key changed in the file`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("config.json")
    try write(#"{"myNames": ["Alice"], "backupMaxAgeDays": 90}"#, url)
    let loaded = try UserConfig.load(from: url)
    try write(#"{"myNames": ["Alice", "Bob"], "backupMaxAgeDays": 90}"#, url)

    var c = loaded
    c.backupMaxAgeDays = 30
    _ = try c.save(to: url, since: loaded)
    let base = c  // what AppModel keeps as savedSettings
    c.expireMaxAgeDays = 7
    let saved = try c.save(to: url, since: base)
    #expect(saved.myNames == ["Alice", "Bob"])
    #expect(saved.backupMaxAgeDays == 30)
    #expect(saved.expireMaxAgeDays == 7)
}

@Test func `a link to nothing: error, the link stays`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let missing = dir.appendingPathComponent("dotfiles/missing.json")
    for name in ["config.json", "rules.json"] {
        let url = dir.appendingPathComponent(name)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: missing)
        if name == "config.json" {
            #expect(throws: (any Error).self) { try UserConfig.load(from: url) }
            var c = UserConfig()
            c.myNames = ["Alice"]
            #expect(throws: (any Error).self) { try c.save(to: url) }
        } else {
            #expect(throws: (any Error).self) { try Rules.load(from: url) }
            #expect(throws: (any Error).self) { try Rules.save([Rule(filename: "x")], to: url, backups: 30) }
        }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: url.path) == missing.path)
    }
    #expect(!FileManager.default.fileExists(atPath: missing.path))
    #expect(backups(dir).isEmpty)
}

@Test func `migration: config.local.json moved away meanwhile counts as done`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let gone = dir.appendingPathComponent("config.local.json"), to = dir.appendingPathComponent("moved.json")
    try UserConfig.moveIfPresent(gone, to: to)  // the other process moved it first
    try write("{}", gone)
    try write("{}", to)
    #expect(throws: (any Error).self) { try UserConfig.moveIfPresent(gone, to: to) }  // still there: a real error
}

@Test func `no file: defaults`() throws {
    let none = URL(fileURLWithPath: "/nonexistent/config.json")
    #expect(try UserConfig.load(from: none) == UserConfig())
}

@Test func `invalid file: error, never overwritten`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let bad = dir.appendingPathComponent("config.json")
    try write("{ oops", bad)
    #expect(throws: (any Error).self) { try UserConfig.load(from: bad) }
    #expect(throws: (any Error).self) { try UserConfig().save(to: bad) }
    #expect(try read(bad) == "{ oops")
}

@Test func `PDF Namer migration: config moved, link left, backups follow`() throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let fm = FileManager.default
    let config = root.appendingPathComponent("config"), docs = root.appendingPathComponent("Documents")
    let old = config.appendingPathComponent("pdf-namer")
    try fm.createDirectory(at: old, withIntermediateDirectories: true)
    try write(#"{"rules": []}"#, old.appendingPathComponent("rules.json"))
    try fm.createDirectory(at: docs.appendingPathComponent("PDF Namer/Originaux"), withIntermediateDirectories: true)

    UserConfig.migrateLegacyFolders(configBase: config, documents: docs)
    let new = config.appendingPathComponent("archiviste")
    #expect(fm.fileExists(atPath: new.appendingPathComponent("rules.json").path))
    #expect(try fm.destinationOfSymbolicLink(atPath: old.path) == new.path)
    #expect(fm.fileExists(atPath: old.appendingPathComponent("rules.json").path))  // through the link
    #expect(fm.fileExists(atPath: docs.appendingPathComponent("Archiviste/Originaux").path))

    UserConfig.migrateLegacyFolders(configBase: config, documents: docs)  // twice: nothing more happens
    #expect(fm.fileExists(atPath: new.appendingPathComponent("rules.json").path))
}

@Test func `PDF Namer migration: a chosen backup folder stays put`() throws {
    let root = try tempDir()
    defer { try? FileManager.default.removeItem(at: root) }
    let fm = FileManager.default
    let config = root.appendingPathComponent("config"), docs = root.appendingPathComponent("Documents")
    let old = config.appendingPathComponent("pdf-namer")
    try fm.createDirectory(at: old, withIntermediateDirectories: true)
    try write(#"{"backupDir": "~/Documents/PDF Namer/Mes originaux"}"#, old.appendingPathComponent("config.local.json"))
    try fm.createDirectory(at: docs.appendingPathComponent("PDF Namer"), withIntermediateDirectories: true)

    UserConfig.migrateLegacyFolders(configBase: config, documents: docs)
    #expect(fm.fileExists(atPath: docs.appendingPathComponent("PDF Namer").path))
    #expect(!fm.fileExists(atPath: docs.appendingPathComponent("Archiviste").path))
}
