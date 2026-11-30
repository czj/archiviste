import CoreText
import Darwin
import ImageIO
import PDFKit
import Foundation
import Testing
@testable import ArchivisteCore

/// Zips `members` (paths relative to `dir`) into `archive`, as Office and iWork files are.
private func zip(_ archive: URL, _ members: [String], in dir: URL) throws {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    p.currentDirectoryURL = dir
    p.arguments = ["-q", "-r", archive.path] + members
    try p.run()
    p.waitUntilExit()
    try #require(p.terminationStatus == 0)
}

private func write(_ text: String, _ url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

/// A JPEG of one line of text, like the first-page preview an iWork document keeps.
private func jpegOfText(_ text: String, to url: URL) throws {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 600, height: 200)
    let consumer = try #require(CGDataConsumer(data: data))
    let ctx = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
    ctx.beginPDFPage(nil)
    let font = CTFontCreateWithName("Helvetica" as CFString, 28, nil)
    ctx.textPosition = CGPoint(x: 20, y: 90)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font])), ctx)
    ctx.endPDFPage()
    ctx.closePDF()
    let page = try #require(PDFDocument(data: data as Data)?.page(at: 0))
    let image = try #require(Extractor.render(page, dpi: 150))
    let out = NSMutableData()
    let dest = try #require(CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    try #require(CGImageDestinationFinalize(dest))
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (out as Data).write(to: url)
}

/// The Finder's "Provenance", as a browser writes it.
private func setWhereFroms(_ addresses: [String], on url: URL) throws {
    let data = try PropertyListSerialization.data(fromPropertyList: addresses, format: .binary, options: 0)
    let rc = data.withUnsafeBytes { bytes in
        setxattr(url.path, DownloadOrigin.attribute, bytes.baseAddress, data.count, 0, 0)
    }
    try #require(rc == 0)
}

// MARK: Files that are not documents

@Test func `fichiers système et verrous Office laissés aux règles`() throws {
    for name in [".DS_Store", "Icon\r", "Thumbs.db", "desktop.ini", "._Facture.pdf", "~$Budget.xlsx", ".Facture.pdf.icloud"] {
        #expect(Config.isSystemFile(name), "\(name)")
    }
    for name in ["Facture.pdf", "Budget.xlsx", "Icon.png", "notes.icloud"] {
        #expect(!Config.isSystemFile(name), "\(name)")
    }
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let lock = dir.appendingPathComponent("~$Budget.xlsx"), aria = dir.appendingPathComponent("film.mkv.aria2")
    try write("x", lock)
    try write("x", aria)
    #expect(!Config.isFileForRules(lock))
    #expect(!Config.isFileForRules(aria))
}

// MARK: Files still being written

@Test func `copie du Finder en cours et téléchargement Firefox : pas encore prêts`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let copying = dir.appendingPathComponent("Scan.pdf")
    try write("%PDF", copying)
    #expect(!FileReadiness.isBusy(copying))
    // The date seen on a file the Finder was copying (stat -f %SB mid-copy), written out here
    // rather than read from the code: 1984-01-24 08:00 UTC; and the older Finders' 1946 one.
    for busy in ["1984-01-24T08:00:00Z", "1946-02-14T08:34:56Z"] {
        let date = try #require(ISO8601DateFormatter().date(from: busy))
        try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: copying.path)
        #expect(FileReadiness.isBusy(copying), "\(busy)")
    }
    try FileManager.default.setAttributes([.creationDate: Date()], ofItemAtPath: copying.path)  // the copy ended
    #expect(!FileReadiness.isBusy(copying))

    // Firefox: the final name, empty, while the download goes into "<name>.part".
    let placeholder = dir.appendingPathComponent("Relevé.pdf")
    try Data().write(to: placeholder)
    try write("début", dir.appendingPathComponent("Relevé.pdf.part"))
    #expect(FileReadiness.isBusy(placeholder))
}

@Test func `empreinte : la taille seule ne suffit pas`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("a.pdf")
    try write("1234", file)
    let first = try #require(FileReadiness.fingerprint(file))
    #expect(FileReadiness.fingerprint(file) == first)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: file.path)
    let later = try #require(FileReadiness.fingerprint(file))
    #expect(later.size == first.size && later != first)  // rewritten in place, same size
    #expect(FileReadiness.fingerprint(dir.appendingPathComponent("absent.pdf")) == nil)
}

// MARK: Undo

@Test func `identité : suit le fichier renommé, pas le nom`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("Scan.pdf")
    try write("x", file)
    let renamed = try Files.rename(file, to: "2026-11-05 - Facture.pdf", backupDir: dir.appendingPathComponent("backup"))
    let kept = try #require(FileIdentity(renamed))
    // The volume's UUID, not its device number, which changes when a disk is mounted again.
    #expect(kept.volume != nil)
    // Moved away, then another file put under the same name: not the one Archiviste left.
    let elsewhere = dir.appendingPathComponent("ailleurs.pdf")
    try FileManager.default.moveItem(at: renamed, to: elsewhere)
    #expect(FileIdentity(elsewhere) == kept)
    try write("y", renamed)
    #expect(FileIdentity(renamed) != kept)
    #expect(FileIdentity(dir.appendingPathComponent("absent.pdf")) == nil)

    // A FAT disk gives a deleted file's inode to the next one: the creation date tells them apart,
    // and an identity kept without it (older entry) still compares by volume and inode.
    let same = FileIdentity(volume: kept.volume, inode: kept.inode, created: kept.created)
    #expect(same == kept)
    #expect(FileIdentity(volume: kept.volume, inode: kept.inode, created: (kept.created ?? 0) + 3600) != kept)
    #expect(FileIdentity(volume: kept.volume, inode: kept.inode, created: nil) == kept)
    #expect(FileIdentity(volume: "autre", inode: kept.inode, created: kept.created) != kept)
}

// MARK: Disks and shares

@Test func `volume absent : seulement sous /Volumes, et pas monté`() {
    #expect(Volumes.missing(for: URL(fileURLWithPath: "/Volumes/Disque-\(UUID())/Factures/2026")) != nil)
    #expect(Volumes.missing(for: URL(fileURLWithPath: NSHomeDirectory() + "/Documents/Factures")) == nil)
    #expect(Volumes.missing(for: URL(fileURLWithPath: "/Volumes")) == nil)
}

// MARK: Finder tags

@Test func `étiquettes : ajoutées une fois, retirées seules`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("Facture.pdf")
    try write("x", file)
    try FinderTags.add(["Perso"], to: file)
    #expect(try FinderTags.add(["Factures", "perso", " "], to: file) == ["Factures"])  // case ignored, like the Finder
    #expect(Set(FinderTags.tags(file)) == ["Perso", "Factures"])
    try FinderTags.remove(["Factures"], from: file)
    #expect(FinderTags.tags(file) == ["Perso"])  // the user's own stays
}

// MARK: Download origin

@Test func `provenance : condition sur le site de téléchargement`() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let avis = dir.appendingPathComponent("avis.pdf"), other = dir.appendingPathComponent("autre.pdf")
    try write("x", avis)
    try write("x", other)
    try setWhereFroms(["https://cfspart.impots.gouv.fr/x/avis.pdf", "https://www.impots.gouv.fr/"], on: avis)
    try setWhereFroms(["message:%3C1234@impots.gouv.fr%3E"], on: other)  // a mail's id, not a web page
    #expect(DownloadOrigin.addresses(avis).count == 2)

    let rule = Rule(name: "Impôts", from: "IMPOTS.gouv.fr")
    #expect(rule.hasCondition && rule.isUsable)
    #expect(await Rules.firstMatch([rule], for: avis)?.rule.name == "Impôts")
    #expect(await Rules.firstMatch([rule], for: other) == nil)
    // With a name too: both must hold.
    let both = Rule(filename: "^avis", from: "impots.gouv.fr")
    #expect(await Rules.firstMatch([both], for: avis) != nil)
    #expect(await Rules.firstMatch([Rule(filename: "^autre", from: "impots.gouv.fr")], for: other) == nil)

    // A PDF a client area builds itself: Safari keeps only the blob: link, which names the site.
    let echeancier = dir.appendingPathComponent("echeancier.pdf")
    try write("x", echeancier)
    try setWhereFroms(["blob:https://espaceclient.axa.fr/61c41bb9-32ca-43af-a817-87625f257590"], on: echeancier)
    #expect(DownloadOrigin.matches(echeancier, site: "axa.fr"))
    #expect(!DownloadOrigin.matches(echeancier, site: "impots.gouv.fr"))
    // Only the blob's origin: its random UUID holds "a817", "bb", "ca"… which are no site.
    for hex in ["a817", "61c41bb9", "ca"] { #expect(!DownloadOrigin.matches(echeancier, site: hex), "\(hex)") }
    // A site copied with its blob: prefix, as the tester prints the address.
    #expect(DownloadOrigin.matches(echeancier, site: "blob:https://espaceclient.axa.fr"))
}

@Test func `rules.json : provenance et étiquettes écrites seulement si présentes`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("rules.json")
    try Rules.save([Rule(filename: "x")], to: url)
    let plain = try String(contentsOf: url, encoding: .utf8)
    #expect(!plain.contains("\"from\"") && !plain.contains("\"tags\""))

    let rules = [Rule(name: "Impôts", folder: "~/Impôts", from: "impots.gouv.fr", tags: ["Impôts", "À payer"])]
    try Rules.save(rules, to: url)
    #expect(try Rules.load(from: url) == rules)
    #expect(try Rules.load(from: url).first?.tagsToAdd == ["Impôts", "À payer"])
}

// MARK: Quarters

@Test func `classeur par trimestre`() {
    #expect(Rule.quarter("2026-01-31") == "2026-T1")
    #expect(Rule.quarter("2026-03-31") == "2026-T1")
    #expect(Rule.quarter("2026-04-01") == "2026-T2")
    #expect(Rule.quarter("2026-09-30") == "2026-T3")
    #expect(Rule.quarter("2026-11-05") == "2026-T4")
    let sorted = [UserConfig.DatedFolder(path: "/F/Ventes", subfolder: .quarter)]
    let rule = Rule(filename: "^Facture", folder: "/F/Ventes", rename: "Facture client")
    let d = rule.destination(for: URL(fileURLWithPath: "/In/Facture 12.pdf"), date: "2026-05-14", sorted: sorted)
    #expect(d.folder.path == "/F/Ventes/2026-T2")
    #expect(d.name == "2026-05-14 - Facture client.pdf")
}

// MARK: Reading more formats

@Test func `texte XML Office : balises ôtées, mots recollés, entités décodées`() {
    let docx = #"<w:p><w:r><w:t>Fac</w:t></w:r><w:r><w:t>ture n&#176;12</w:t></w:r></w:p><w:p><w:r><w:t>AT&amp;T &lt;Pro&gt; &#xE9;t&#233;</w:t></w:r></w:p>"#
    let text = RuleText.xmlText(docx)
    #expect(text.contains("Facture n°12"))
    #expect(text.contains("AT&T <Pro> été"))
    #expect(text.contains("12\nAT&T"))  // one line per paragraph
    #expect(RuleText.decodeEntities("&amp;lt;") == "&lt;")
}

@Test func `formats lus : texte, RTF, pptx, OpenDocument, iWork`() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }

    let csv = dir.appendingPathComponent("relevé.csv")
    try Data("Libellé;Montant\nCafé Électricité;12,50\n".data(using: .isoLatin1)!).write(to: csv)  // an old Windows export
    let fromCSV = await RuleText.reading(csv)
    #expect(fromCSV.source == .plainText && fromCSV.text?.contains("Électricité") == true)

    let rtf = dir.appendingPathComponent("lettre.rtf")
    try write(#"{\rtf1\ansi Contrat de bail \u233?t\u233? 2026}"#, rtf)
    let fromRTF = await RuleText.reading(rtf)
    #expect(fromRTF.source == .document && fromRTF.text?.contains("Contrat de bail") == true)

    let src = dir.appendingPathComponent("src")
    try write("<p:sld><a:p><a:r><a:t>Bilan annuel</a:t></a:r></a:p></p:sld>", src.appendingPathComponent("ppt/slides/slide1.xml"))
    try write("<p:sld><a:p><a:r><a:t>Association Example</a:t></a:r></a:p></p:sld>", src.appendingPathComponent("ppt/slides/slide2.xml"))
    let deck = dir.appendingPathComponent("AG.pptx")
    try zip(deck, ["ppt"], in: src)
    let fromDeck = await RuleText.reading(deck)
    #expect(fromDeck.source == .presentation)
    #expect(fromDeck.text?.contains("Bilan annuel") == true && fromDeck.text?.contains("Association Example") == true)

    let ods = dir.appendingPathComponent("budget.ods")
    try write("<office:document-content><table:table-cell><text:p>Loyer</text:p></table:table-cell></office:document-content>",
              src.appendingPathComponent("content.xml"))
    try zip(ods, ["content.xml"], in: src)
    #expect(await RuleText.reading(ods).text?.contains("Loyer") == true)

    // Pages: the text comes from the preview it keeps; saved without one, nothing (and said so).
    // Since iWork 2013 that preview is preview.jpg, an image of the first page: read by OCR.
    let iwork = dir.appendingPathComponent("iwork")
    try write("x", iwork.appendingPathComponent("Index/Document.iwa"))
    try jpegOfText("Avis d'imposition 2026", to: iwork.appendingPathComponent("preview.jpg"))
    let modern = dir.appendingPathComponent("avis.pages")
    try zip(modern, ["Index", "preview.jpg"], in: iwork)
    let fromPages = await RuleText.reading(modern)
    #expect(fromPages.source == .iWork)
    #expect(fromPages.text?.contains("imposition") == true)

    try write("x", src.appendingPathComponent("Index/Document.iwa"))
    let pages = dir.appendingPathComponent("sans aperçu.pages")
    try zip(pages, ["Index"], in: src)
    #expect(await RuleText.reading(pages).source == .empty)

    let movie = dir.appendingPathComponent("film.mov")
    try write("x", movie)
    #expect(await RuleText.reading(movie).source == .unsupported)
}

// MARK: Fixes after 1.2.0

@Test func `renommer seulement la casse : pas de « - 1 »`() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent("facture edf.PDF")
    try write("x", file)
    let moved = try Files.move(file, to: "Facture EDF.pdf")
    #expect(moved.lastPathComponent == "Facture EDF.pdf")
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["Facture EDF.pdf"])
    // Another hard link to the same file, under another name: a name taken, not the file renamed.
    try FileManager.default.linkItem(at: moved, to: dir.appendingPathComponent("Autre.pdf"))
    #expect(try Files.move(moved, to: "Autre.pdf").lastPathComponent == "Autre - 1.pdf")
}

@Test func `règle tirée d’un fichier daté : elle le reprend`() {
    for name in ["2026-09-16 - Facture EDF.pdf", "(1) Facture.pdf", "_Facture.pdf"] {
        let d = Rule.draft(from: name)
        #expect(d.nameMatch?.atStart == false, "\(name)")
        #expect(d.matches(filename: name, text: nil), "\(name) → \(d.filename)")
    }
    #expect(Rule.draft(from: "Facture_EDF_10260541684.pdf").nameMatch?.atStart == true)
}

@Test func `mots : le point sépare aussi les morceaux d’un mot`() {
    let r = Rule(filename: NameMatch(words: ["Facture EDF"]).pattern)
    #expect(r.matches(filename: "Facture.EDF.pdf", text: nil))
    #expect(NameMatch(pattern: #"Facture[ _.-]+EDF"#)?.pattern == #"(?i)Facture[ _.-]*EDF"#)
}

@Test func `mois abrégés en français : avr., fév., aoû.`() {
    #expect(Candidates.month("avr") == 4)
    #expect(Candidates.month("fév") == 2)
    #expect(Candidates.month("aoû") == 8)
}

@Test func `jour : grégorien quel que soit le calendrier du Mac`() {
    let noon = Date(timeIntervalSince1970: 1_795_000_000)  // 2026-11-18
    #expect(Day.calendar.identifier == .gregorian)
    #expect(Day(noon).y == 2026)
    #expect(Day(noon, Calendar(identifier: .buddhist)).y == 2569)  // what `.current` would give there
}

@Test func `rules.json relu : chaque règle garde son id`() {
    let old = [Rule(name: "A", filename: "a"), Rule(name: "B", filename: "b"), Rule(name: "C", filename: "c")]
    var fresh = [old[2], old[0], old[1]].map { var r = $0; r.id = UUID(); return r }  // moved, as read from disk
    fresh[2].folder = "~/B"  // B edited
    let kept = fresh.carryingIDs(from: old)
    #expect(kept.map(\.id) == [old[2].id, old[0].id, old[1].id])
    #expect([Rule(name: "D", filename: "d")].carryingIDs(from: []).count == 1)  // a new rule: a new id
}
