import Foundation
import ImageIO
import PDFKit
import Synchronization

/// A filing rule, tried before the model: when a file's name and/or text match, it is renamed
/// and moved as the rule says, with no model call. Rules on the name alone are tried first, then
/// those that read the text, each group in its order; the first match wins.
///
///     {
///       "name": "OVH",
///       "filename": "",                           // ICU regex on the file name, "" = any name
///       "contains": ["OVH", "Roubaix"],           // all of them in the text (case and accents ignored)
///       "folder": "~/Documents/Factures",         // "" = stays where it is
///       "rename": "Facture OVH cloud",            // "" = keeps its name
///       "datePrefix": true,                       // "2026-11-05 - …"
///       "from": "ovh.com",                        // downloaded from a page with this in its address
///       "tags": ["Factures"]                      // Finder tags added to the file
///     }
///
/// The year or month subfolder is not the rule's: it belongs to the destination folder, when it
/// is listed under `datedFolders` (a "classeur"), and applies to whatever lands there. Older files
/// may still carry a `subfolder` key: it is read, used only for a folder that is not a classeur,
/// and moved to `datedFolders` by the app (`UserConfig.migrateSubfolders`).
public struct Rule: Codable, Equatable, Sendable, Identifiable {
    /// `quarter`: "2026-T4", for a VAT paid every three months.
    public enum Subfolder: String, Codable, CaseIterable, Sendable { case none, year, yearMonth, quarter }

    /// For lists and editing only; not stored.
    public var id = UUID()
    public var name = ""
    public var enabled = true
    public var filename = ""
    public var contains: [String] = []
    public var folder = ""
    public var subfolder = Subfolder.none
    public var rename = ""
    public var datePrefix = true
    /// Downloaded from a web page whose address has this in it ("impots.gouv.fr"): the Finder's
    /// "Provenance". "" = wherever the file comes from.
    public var from = ""
    /// Finder tags given to the file it files (those it already has stay).
    public var tags: [String] = []
    /// A name already dated ("2025-03-14 - …") keeps its date, the document's is not read: for
    /// files sorted live, with no preview, in a folder others may fill too. Session only, not stored.
    public var keepsNameDate = false

    public init(name: String = "", filename: String = "", contains: [String] = [], folder: String = "",
                subfolder: Subfolder = .none, rename: String = "", datePrefix: Bool = true, enabled: Bool = true,
                from: String = "", tags: [String] = []) {
        self.name = name
        self.filename = filename
        self.contains = contains
        self.folder = folder
        self.subfolder = subfolder
        self.rename = rename
        self.datePrefix = datePrefix
        self.enabled = enabled
        self.from = from
        self.tags = tags
    }

    /// Same rule whatever its (session-only) id.
    public static func == (a: Rule, b: Rule) -> Bool {
        a.name == b.name && a.enabled == b.enabled && a.filename == b.filename && a.contains == b.contains
            && a.folder == b.folder && a.subfolder == b.subfolder && a.rename == b.rename && a.datePrefix == b.datePrefix
            && a.from == b.from && a.tags == b.tags
    }

    enum CodingKeys: String, CodingKey { case name, enabled, filename, contains, folder, subfolder, rename, datePrefix, from, tags }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        filename = try c.decodeIfPresent(String.self, forKey: .filename) ?? ""
        contains = try c.decodeIfPresent([String].self, forKey: .contains) ?? []
        folder = try c.decodeIfPresent(String.self, forKey: .folder) ?? ""
        subfolder = try c.decodeIfPresent(Subfolder.self, forKey: .subfolder) ?? .none
        rename = try c.decodeIfPresent(String.self, forKey: .rename) ?? ""
        datePrefix = try c.decodeIfPresent(Bool.self, forKey: .datePrefix) ?? true
        from = try c.decodeIfPresent(String.self, forKey: .from) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    }

    /// `subfolder` is written only while a rule still has one (the old format); `from` and `tags`
    /// only when set, so that rules without them read the same as before.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(filename, forKey: .filename)
        try c.encode(contains, forKey: .contains)
        try c.encode(folder, forKey: .folder)
        if subfolder != .none { try c.encode(subfolder, forKey: .subfolder) }
        try c.encode(rename, forKey: .rename)
        try c.encode(datePrefix, forKey: .datePrefix)
        if !site.isEmpty { try c.encode(from, forKey: .from) }
        if !tags.isEmpty { try c.encode(tags, forKey: .tags) }
    }

    // MARK: Conditions

    var phrases: [String] { contains.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }
    var namePattern: String { filename.trimmingCharacters(in: .whitespaces).precomposedStringWithCanonicalMapping }
    /// The site condition, trimmed ("" = none).
    public var site: String { from.trimmingCharacters(in: .whitespaces) }
    /// The Finder tags to add, without the empty ones.
    public var tagsToAdd: [String] { tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    /// A rule with no condition would take every file: it never matches.
    public var hasCondition: Bool { !namePattern.isEmpty || !phrases.isEmpty || !site.isEmpty }
    public var hasNameCondition: Bool { !namePattern.isEmpty }
    /// Content conditions need the file's text.
    public var needsText: Bool { !phrases.isEmpty }
    /// The new name or the subfolder depends on the document's date.
    public func usesDate(for url: URL, sorted: [UserConfig.DatedFolder] = []) -> Bool {
        datePrefix || subfolder(for: url, sorted: sorted) != .none
    }

    /// Where a matching file goes, before any year or month subfolder.
    public func targetFolder(for url: URL) -> URL {
        folder.isEmpty ? url.deletingLastPathComponent() : UserConfig.expand(folder)
    }

    /// The subfolder of the destination: the classeur's setting when the destination is one
    /// (enabled), else what an old rule still says.
    public func subfolder(for url: URL, sorted: [UserConfig.DatedFolder] = []) -> Subfolder {
        UserConfig.DatedFolder.find(targetFolder(for: url), in: sorted)?.subfolder ?? subfolder
    }

    /// Compiled filename patterns (nil: invalid), shared: every file is tried against every rule,
    /// and the rule list checks them at each redraw.
    private static let compiled = Mutex<[String: NSRegularExpression?]>([:])

    /// The compiled filename pattern; nil when it is invalid (or empty).
    private func nameRegex(_ pattern: String) -> NSRegularExpression? {
        Self.compiled.withLock { cache in
            if let re = cache[pattern] { return re }
            let re = try? NSRegularExpression(pattern: pattern)
            cache[pattern] = re
            return re
        }
    }

    /// Why the filename pattern can't be used, nil when it is fine (or empty).
    public var patternError: String? {
        let pattern = namePattern
        return pattern.isEmpty || nameRegex(pattern) != nil ? nil : "Invalid expression"
    }

    /// It has a condition, and a valid one: it can take files.
    public var isUsable: Bool { hasCondition && patternError == nil }

    public func matchesName(_ filename: String) -> Bool {
        let pattern = namePattern
        guard !pattern.isEmpty else { return true }
        guard let re = nameRegex(pattern) else { return false }
        let s = filename.precomposedStringWithCanonicalMapping
        return re.firstMatch(in: s, range: NSRange(location: 0, length: s.utf16.count)) != nil
    }

    /// The phrases missing from `text` (all present → matches).
    public func missingPhrases(in text: String?) -> [String] {
        phrases.filter { text?.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) == nil }
    }

    public func matches(filename: String, text: String?) -> Bool {
        enabled && isUsable && site.isEmpty && matchesName(filename) && missingPhrases(in: text).isEmpty
    }

    /// Downloaded from the rule's site, or no site asked (read from the file's extended attributes: cheap).
    public func matchesOrigin(_ url: URL) -> Bool {
        site.isEmpty || DownloadOrigin.matches(url, site: site)
    }

    /// Short label for lists: its name, else what it looks for.
    public var label: String {
        if !name.isEmpty { return name }
        if !rename.isEmpty { return rename }
        return ([namePattern] + phrases + [site]).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: Drafting

    static let copySuffix = Rx(#"(?: \(\d+\)| - \d+)$"#)

    /// A rule for "files named like this one": the words of its name in order, numbers left out
    /// (dates, invoice numbers change from one file to the next), the same kind of file, and as
    /// new name the type and issuer the model gave ("2026-09-16 - Facture EDF - Électricité -
    /// 81.20 EUR.pdf" → "Facture EDF"). To be adjusted in the editor, word by word.
    public static func draft(from filename: String, suggestedName: String? = nil) -> Rule {
        let (base, dotExt) = filename.precomposedStringWithCanonicalMapping.pySplitExt
        let stem = copySuffix.sub(base, "")
        // Tokens joined by spaces, underscores or dashes stay one word ("Facture_EDF" → "Facture
        // EDF", which the pattern finds again); a number or any other character ends it.
        var words: [String] = [], run: [String] = [], token = ""
        func endToken() {
            if token.allSatisfy(\.isNumber) { endRun() } else { run.append(token) }
            token = ""
        }
        func endRun() {
            if !run.isEmpty { words.append(run.joined(separator: " ")) }
            run = []
        }
        for c in stem {
            if c.isLetter || c.isNumber { token.append(c); continue }
            if !token.isEmpty { endToken() }
            if !" _-".contains(c) { endRun() }
        }
        if !token.isEmpty { endToken() }
        endRun()
        // Only a plain extension ("pdf", "m4a") becomes a kind of file; anything odd, none.
        let ext = String(dotExt.dropFirst()).lowercased()
        let plain = !ext.isEmpty && ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let kind = NameMatch.Kind.allCases.first { $0.extensions.contains(ext) }
        // Anchored only if the name starts with that word: not "2026-09-16 - Facture", "(1) Facture".
        let first = words.first.flatMap { NameMatch.parts($0).first }
        let match = NameMatch(words: words, atStart: first.map { stem.hasPrefix($0) } ?? false,
                              extensions: plain ? kind?.extensions ?? [ext] : [])
        let pattern = match.pattern
        var rename = ""
        if let suggestedName {
            let s = Naming.datePrefix.sub(suggestedName.pySplitExt.0, "")
            rename = s.components(separatedBy: " - ").first ?? s
        }
        return Rule(name: rename.isEmpty ? stem : rename, filename: pattern, rename: rename)
    }

    // MARK: Action

    /// "2026-11-05" → "2026-T4": the year, then its quarter (T for trimestre).
    public static func quarter(_ date: String) -> String {
        let month = Int(date.dropFirst(5).prefix(2)) ?? 1
        return "\(date.prefix(4))-T\((min(max(month, 1), 12) - 1) / 3 + 1)"
    }

    /// Where and under which name a matching file goes. `date` is the document's (AAAA-MM-JJ);
    /// `sorted`, the classeurs, which give the destination its year or month subfolder.
    public func destination(for url: URL, date: String, sorted: [UserConfig.DatedFolder] = []) -> (folder: URL, name: String) {
        var dir = targetFolder(for: url)
        switch subfolder(for: url, sorted: sorted) {
        case .none: break
        case .year: dir.appendPathComponent(String(date.prefix(4)))
        case .yearMonth: dir.appendPathComponent(String(date.prefix(7)))
        case .quarter: dir.appendPathComponent(Self.quarter(date))
        }
        let original = url.lastPathComponent.precomposedStringWithCanonicalMapping
        let ext = original.pySplitExt.1.lowercased()
        let newStem = rename.trimmingCharacters(in: .whitespaces)
        var stem = newStem.isEmpty ? original.pySplitExt.0 : newStem.replacingOccurrences(of: "/", with: "-")
        if datePrefix {
            // A name already dated gets the date chosen here: the document's when the model read
            // one (an old prefix may be wrong, 10/01 read as January 10), else the same one.
            stem = Naming.isNamed(stem + ext) ? date + String(stem.dropFirst(10)) : "\(date) - \(stem)"
        }
        return (dir, stem + ext)
    }
}

/// rules.json in the configuration folder: written by the app's Rules tab, readable by hand.
public enum Rules {
    public static var fileURL: URL { UserConfig.directory.appendingPathComponent("rules.json") }

    struct File: Codable { var rules: [Rule] }

    /// [] when the file is missing; a malformed or unreadable file, or a link to nothing,
    /// throws (and is never overwritten).
    public static func load(from url: URL = fileURL) throws -> [Rule] {
        guard let data = try UserConfig.contents(of: url) else { return [] }
        return try JSONDecoder().decode(File.self, from: data).rules
    }

    /// With `backups` (`UserConfig.backupsKept`), the previous version is kept in `backups/` first.
    public static func save(_ rules: [Rule], to url: URL = fileURL, backups: Int? = nil, now: Date = Date()) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try UserConfig.writeJSON(enc.encode(File(rules: rules)), to: url, backups: backups, now: now)
    }

    /// The outcome of trying the rules on one file.
    public struct Match: Sendable {
        public let rule: Rule
        public let index: Int
        public let folder: URL
        public let name: String
        public let date: String
        /// Where `date` comes from: the document (read by the model), the file, or unused by the rule.
        public let dateSource: DateSource
        /// The year or month subfolder `folder` ends with (the classeur's), `.none` if none.
        public let subfolder: Rule.Subfolder
    }

    /// The order rules are tried in: those on the name alone first (no text to read), then those
    /// that look into the text, each group in the list's order. With their index in the list.
    public static func tryOrder(_ rules: [Rule]) -> [(index: Int, rule: Rule)] {
        let all = rules.enumerated().map { (index: $0.offset, rule: $0.element) }
        return all.filter { !$0.rule.needsText } + all.filter { $0.rule.needsText }
    }

    public enum DateSource: Sendable { case document, name, file, unused }

    /// The date a name starts with ("2025-03-14 - …"), if it is a real one.
    static func nameDate(_ filename: String) -> String? {
        guard Naming.isNamed(filename) else { return nil }
        let iso = String(filename.prefix(10))
        return Day(iso: iso) == nil ? nil : iso
    }

    /// Its name now, or the one it had before Archiviste renamed it.
    static func matchesName(_ rule: Rule, _ url: URL) -> Bool {
        rule.matchesName(url.lastPathComponent) || Marker.originalName(url).map(rule.matchesName) == true
    }

    /// Reads a document's issue date (AAAA-MM-JJ), nil if it can't tell: see `Namer.issueDate`.
    public typealias DateReader = @Sendable (URL) async -> String?

    /// The first enabled rule matching `url`, reading its text only if a content rule needs it.
    /// When the rule dates the file (prefix or dated subfolder), `readDate` picks the issue date
    /// (the model, choosing among the dates written in the document); the file's creation date otherwise.
    /// `sorted`: the classeurs (`UserConfig.datedFolders`); a rule filing into one gets its subfolder.
    /// A file Archiviste renamed before, then took out of its folder, also matches by its name of
    /// before (the mark keeps it): put back in an inbox, it is filed as it was the first time.
    public static func firstMatch(_ rules: [Rule], for url: URL, readDate: DateReader? = nil,
                                  sorted: [UserConfig.DatedFolder] = []) async -> Match? {
        let filename = url.lastPathComponent
        var text: String?? = .none  // read once, lazily
        for (i, rule) in tryOrder(rules) where rule.enabled && rule.hasCondition && matchesName(rule, url)
            && rule.matchesOrigin(url) {
            if rule.needsText && text == nil { text = .some(await RuleText.read(url)) }
            // Enabled, with a condition and a matching name (so a valid pattern): only the phrases are left.
            guard rule.missingPhrases(in: text ?? nil).isEmpty else { continue }
            var date = fileDate(url), source = DateSource.file
            if !rule.usesDate(for: url, sorted: sorted) {
                source = .unused
            } else if rule.keepsNameDate, let named = nameDate(filename) {  // trusted as is: no model, no new name
                date = named
                source = .name
            } else if let read = await readDate?(url) {  // the document first: a name's date may be wrong
                date = read
                source = .document
            } else if let named = nameDate(filename) {  // "2025-03-14 - …": unreadable, keep its date
                date = named
                source = .name
            }
            let (folder, name) = rule.destination(for: url, date: date, sorted: sorted)
            return Match(rule: rule, index: i, folder: folder, name: name, date: date, dateSource: source,
                         subfolder: rule.subfolder(for: url, sorted: sorted))
        }
        return nil
    }

    /// Rules tried before the match (or all, if none) that almost took the file: name fits and
    /// some of their phrases are in the text, but not all. The tester's "why not" list.
    public static func nearMisses(_ rules: [Rule], for url: URL) async -> [(index: Int, rule: Rule, missing: [String])] {
        var out: [(Int, Rule, [String])] = []
        var text: String??
        for (i, rule) in tryOrder(rules) where rule.enabled && rule.hasCondition && matchesName(rule, url)
            && rule.matchesOrigin(url) {
            if rule.needsText && text == nil { text = .some(await RuleText.read(url)) }
            let missing = rule.missingPhrases(in: text ?? nil)
            if missing.isEmpty { break }
            if missing.count < rule.phrases.count { out.append((i, rule, missing)) }
        }
        return out
    }

    /// The file's creation date (what the Ruby script used), today if unknown.
    static func fileDate(_ url: URL) -> String {
        Day((try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()).iso
    }
}

/// The text the content conditions look into: a PDF's whole text (OCR for scans), an image's OCR,
/// office documents, spreadsheets and presentations, iWork documents (through the preview they
/// keep), plain text. nil for other files.
public enum RuleText {
    /// How a file's text was read, or why there is none: the tester says it.
    public enum Source: Sendable, Equatable {
        case pdfText, pdfOCR, imageOCR, document, spreadsheet, presentation, iWork, plainText
        /// A format with no text Archiviste can read (audio, video, archive…).
        case unsupported
        /// A readable format, but nothing came out (an empty page, an iWork file saved without preview).
        case empty
    }

    public struct Reading: Sendable {
        public let text: String?
        public let source: Source
    }

    @concurrent
    public static func read(_ url: URL) async -> String? { await reading(url).text }

    /// The text, and how it was read.
    @concurrent
    public static func reading(_ url: URL) async -> Reading {
        let ext = url.pathExtension.lowercased()
        func found(_ text: String?, _ source: Source) -> Reading {
            let text = text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            return Reading(text: text, source: text == nil ? .empty : source)
        }
        if ext == "pdf" {
            if let text = pdfText(url) { return Reading(text: text, source: .pdfText) }
            return found(try? await Extractor.extract(url).text, .pdfOCR)  // a scan: OCR
        }
        if Config.isImage(url) { return found(try? await Extractor.extract(url).text, .imageOCR) }
        if let source = formats[ext] {
            switch source {
            case .document: return found(textutil(url), .document)
            case .spreadsheet:
                let member = ext == "ods" ? "content.xml" : "xl/sharedStrings.xml"
                return found(unzip(url, member).map { xmlText($0) }, .spreadsheet)
            case .presentation:
                let member = ext == "odp" ? "content.xml" : "ppt/slides/slide*.xml"
                return found(unzip(url, member).map { xmlText($0) }, .presentation)
            case .iWork: return found(await iWorkText(url), .iWork)
            case .plainText: return found(plainText(url), .plainText)
            default: break
            }
        }
        return Reading(text: nil, source: .unsupported)
    }

    /// The formats read besides PDFs and images, by extension.
    static let formats: [String: Source] = {
        var map: [String: Source] = [:]
        for ext in ["doc", "docx", "dotx", "rtf", "odt", "html", "htm", "webarchive"] { map[ext] = .document }
        for ext in ["xlsx", "xltx", "ods"] { map[ext] = .spreadsheet }
        for ext in ["pptx", "potx", "odp"] { map[ext] = .presentation }
        for ext in ["pages", "numbers", "key"] { map[ext] = .iWork }
        for ext in ["txt", "text", "md", "markdown", "csv", "tsv", "json", "xml", "yaml", "yml", "log", "eml", "ics", "vcf"] {
            map[ext] = .plainText
        }
        return map
    }()

    /// A PDF's own text layer, nil for a scan (no OCR: fast enough to sweep whole folders).
    public static func pdfText(_ url: URL) -> String? {
        guard let doc = PDFDocument(url: url) else { return nil }
        return pdfText(doc)
    }

    static func pdfText(_ doc: PDFDocument) -> String? {
        let text = (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }

    /// Enough for any real document; a crafted zip (a watched Downloads folder takes anything)
    /// must not make us inflate gigabytes.
    static let maxText = 10 << 20

    /// An .xlsx is a zip; its text lives in xl/sharedStrings.xml.
    static func xlsxStrings(_ url: URL) -> String? {
        unzip(url, "xl/sharedStrings.xml").map { xmlText($0) }
    }

    /// One member of a zip (or several, with a `*` pattern), as text.
    static func unzip(_ url: URL, _ member: String) -> String? {
        zipMember(url, member).map { String(decoding: $0, as: UTF8.self) }
    }

    /// One member of a zip (or several, with a `*` pattern), as bytes. bsdtar, not unzip: unzip
    /// reads the archive's own name as a pattern, so « Facture [2026].pages » gave the members of
    /// « Facture 2.pages » next to it. bsdtar opens the path it is given.
    static func zipMember(_ url: URL, _ member: String) -> Data? {
        run("/usr/bin/bsdtar", ["-xOf", url.path, member])
    }

    /// Word (.doc too), RTF, OpenDocument text, web pages: macOS's own converter, as plain text.
    /// `-noload`: a web page (a watched Downloads folder takes anything) must not make us fetch its
    /// images or styles from the network.
    static func textutil(_ url: URL) -> String? {
        run("/usr/bin/textutil", ["-noload", "-convert", "txt", "-stdout", url.path]).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Pages, Numbers and Keynote keep a preview of the document inside (unless saved without):
    /// a PDF up to iWork '09 (`QuickLook/Preview.pdf`, every page, real text), an image of the
    /// first page since (`preview.jpg`, read by OCR). Their text itself is in a private format.
    static func iWorkText(_ url: URL) async -> String? {
        if let data = zipMember(url, "QuickLook/Preview.pdf"),
           let doc = PDFDocument(data: data), let text = pdfText(doc) {
            return text
        }
        // Decoded at a capped size, like any image: a crafted file must not make us allocate gigabytes.
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: Config.imageMaxPx]
        guard let data = zipMember(url, "preview.jpg"),
              let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceAllowableTypes: ["public.jpeg"]] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return await Extractor.ocr(image)
    }

    /// A text file in UTF-8, else Latin-1 (older Windows exports), up to `maxText`.
    static func plainText(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxText), !data.isEmpty else { return nil }
        if data.prefix(4096).contains(0) { return nil }  // binary after all
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    /// The words of an Office or OpenDocument XML part: tags out, one line per paragraph or cell,
    /// entities decoded. Runs of one word ("Fac" "ture") are joined back, as the document shows them.
    static func xmlText(_ xml: String) -> String {
        var out = ""
        out.reserveCapacity(xml.utf8.count / 2)
        var i = xml.startIndex
        while i < xml.endIndex {
            guard xml[i] == "<" else {
                let next = xml[i...].firstIndex(of: "<") ?? xml.endIndex
                out += xml[i..<next]
                i = next
                continue
            }
            let end = xml[i...].firstIndex(of: ">") ?? xml.endIndex
            let tag = xml[i..<end]
            // End of a paragraph, a cell, a shared string, a line break: a new line.
            if tag.hasPrefix("</w:p") || tag.hasPrefix("</a:p") || tag.hasPrefix("</text:p") || tag.hasPrefix("</text:h")
                || tag.hasPrefix("</si") || tag.hasPrefix("</table:table-cell") || tag.hasPrefix("<w:br")
                || tag.hasPrefix("<a:br") || tag.hasPrefix("<text:line-break") || tag.hasPrefix("<w:tab") {
                out += "\n"
            }
            i = end < xml.endIndex ? xml.index(after: end) : end
        }
        return decodeEntities(out)
    }

    static let numericEntity = Rx("&#(x[0-9A-Fa-f]+|[0-9]+);")

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
        // Numeric ones (&#233; &#xE9;), then &amp; last: "&amp;lt;" stays "&lt;".
        var result = ""
        var last = out.startIndex
        for m in numericEntity.matches(out) {
            guard let range = Range(m.range, in: out), let code = m.group(1, in: out) else { continue }
            let value = code.hasPrefix("x") ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
            guard let value, let scalar = Unicode.Scalar(value) else { continue }
            result += out[last..<range.lowerBound]
            result.unicodeScalars.append(scalar)
            last = range.upperBound
        }
        result += out[last...]
        out = result
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }

    /// Runs a tool of macOS and returns what it prints, cut at `maxText`; nil when it fails or
    /// prints nothing. The path is absolute: never read as an option.
    static func run(_ tool: String, _ arguments: [String]) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        var data = Data()
        while let chunk = try? out.fileHandleForReading.read(upToCount: 1 << 16), !chunk.isEmpty {
            data.append(chunk)
            if data.count > maxText { p.terminate(); break }
        }
        p.waitUntilExit()
        return data.isEmpty ? nil : data.prefix(maxText)
    }
}

extension [Rule] {
    /// These rules (read again from rules.json, which keeps no ids) with the ids of `old`: a rule
    /// unchanged keeps its own, wherever it moved; the edited ones take those left, in order (one
    /// rule edited by hand keeps its id).
    public func carryingIDs(from old: [Rule]) -> [Rule] {
        var result = self, unused = old, edited: [Int] = []
        for (i, rule) in enumerated() {
            if let j = unused.firstIndex(of: rule) { result[i].id = unused.remove(at: j).id } else { edited.append(i) }
        }
        for (i, rule) in zip(edited, unused) { result[i].id = rule.id }
        return result
    }
}
