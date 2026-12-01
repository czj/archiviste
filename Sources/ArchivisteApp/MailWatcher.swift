import AppKit
import ArchivisteCore
import OSLog

/// Reads the mails under the Gmail labels of the settings, in Apple Mail (where each label is a
/// folder of the account), every few minutes while Mail is open: their PDFs go to the label's
/// folder, then the mail gets the "Archiviste/Traité" label (or "Archiviste/À récupérer" when
/// there is no PDF), which Gmail shows everywhere and which keeps it from being read again.
///
/// Mail is driven with AppleScript, through `osascript` (off the main thread; macOS asks once to
/// let Archiviste control Mail). Mail is never opened by Archiviste.
@Observable
final class MailWatcher {
    /// The last check, as said in the settings.
    var status: String?
    var error: String?
    var checking = false

    @ObservationIgnored weak var model: AppModel?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "com.github.czj.archiviste", category: "mail")
    /// Message-IDs handled on this Mac, newest last (the labels also say it, for other Macs).
    private static let doneKey = "mailDone"
    private static let keptDone = 5000
    static let interval: Duration = .seconds(300)

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.check()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    static var mailIsOpen: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.mail").isEmpty }

    struct Found: Sendable {
        var id: String, messageID: String, account: String
    }

    func check() async {
        guard let model, !checking else { return }
        let config = model.settings
        let labels = config.mailLabels.filter { $0.enabled && !$0.label.isEmpty && !$0.folder.isEmpty }
        guard !labels.isEmpty else { status = nil; error = nil; return }
        guard Self.mailIsOpen else { status = String(localized: "En attente : Mail n’est pas ouvert."); return }
        checking = true
        defer { checking = false }
        var doneList = UserDefaults.standard.stringArray(forKey: Self.doneKey) ?? []
        var done = Set(doneList)
        func remember(_ id: String) {
            done.insert(id)
            doneList.append(id)
            if doneList.count > Self.keptDone { doneList.removeFirst(doneList.count - Self.keptDone) }
            UserDefaults.standard.set(doneList, forKey: Self.doneKey)
        }
        let today = Day.today().date()
        let ago = { (label: UserConfig.MailLabel) in max(0, Int(Date().timeIntervalSince(label.sinceDate ?? today))) }
        let oldest = labels.map(ago).max() ?? 0
        var labelled: [String: Set<String>] = [:]  // per account: already labelled by Archiviste, here or elsewhere
        var saved = 0, toFetch = 0
        var labelError: String?
        do {
            for label in labels {
                for found in try await Self.list(label.label, secondsAgo: ago(label)) where !done.contains(found.messageID) {
                    if labelled[found.account] == nil {
                        labelled[found.account] = try await Self.labelledIDs(found.account, secondsAgo: oldest)
                    }
                    if labelled[found.account]?.contains(found.messageID) == true { remember(found.messageID); continue }
                    let source = try await Self.source(found, label.label)
                    let mail = await Self.read(source)
                    let outcome = MailImport.outcome(mail, bodyAsPDF: config.mailBodyAsPDF)
                    var mark = MailImport.toFetchLabel
                    if case .files(let files) = outcome {
                        let urls = try write(files, to: label.url)
                        model.mailArrived(urls, label: label)
                        saved += files.count
                        mark = MailImport.doneLabel
                    } else {
                        toFetch += 1
                    }
                    do {
                        try await Self.addLabel(mark, to: found, in: label.label)
                    } catch {
                        labelError = error.localizedDescription
                        log.error("Libellé \(mark, privacy: .public) : \(error.localizedDescription, privacy: .public)")
                    }
                    remember(found.messageID)  // written: not again, labelled or not
                }
            }
            error = labelError.map { String(localized: "Libellé non ajouté dans Mail : \($0)") }
        } catch {
            self.error = Self.explain(error)
            log.error("Mail : \(error.localizedDescription, privacy: .public)")
        }
        let time = Date().formatted(date: .omitted, time: .shortened)
        status = String(localized: "Relevé à \(time) : \(saved) PDF enregistré(s), \(toFetch) mail(s) à récupérer.")
    }

    private func write(_ files: [MailMessage.Attachment], to folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try files.map { file in
            let url = Files.uniqueURL(folder.appendingPathComponent(file.filename))
            try file.data.write(to: url, options: .atomic)
            return url
        }
    }

    @concurrent private static func read(_ source: String) async -> MailMessage { MailMessage(source: source) }

    // MARK: AppleScript

    nonisolated struct ScriptError: LocalizedError {
        var message: String, code: Int?
        var errorDescription: String? { message }
    }

    private static func explain(_ error: Error) -> String {
        if let e = error as? ScriptError, e.code == -1743 {
            return String(localized: "Archiviste n’a pas le droit de piloter Mail : autorisez-le dans Réglages Système › Confidentialité et sécurité › Automatisation.")
        }
        return error.localizedDescription
    }

    /// "… (-1743)" → -1743.
    nonisolated private static func errorCode(_ s: String) -> Int? {
        s.range(of: #"-?[0-9]+(?=\)\s*$)"#, options: .regularExpression).flatMap { Int(s[$0]) }
    }

    /// Runs `script` (read from stdin) with `args` as `argv`; its result as text.
    @concurrent private static func osascript(_ script: String, _ args: [String]) async throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-"] + args
        let input = Pipe(), output = Pipe(), errors = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = errors
        try p.run()
        input.fileHandleForWriting.write(Data(script.utf8))
        try input.fileHandleForWriting.close()
        let out = output.fileHandleForReading.readDataToEndOfFile()  // before waiting: a mail can be big
        let err = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            // "execution error: Not authorized to send Apple events to Mail. (-1743)"
            throw ScriptError(message: err.trimmingCharacters(in: .whitespacesAndNewlines), code: errorCode(err))
        }
        var text = String(decoding: out, as: UTF8.self)
        if text.hasSuffix("\n") { text.removeLast() }  // osascript's own
        return text
    }

    /// Mails of the label (a folder in each account that has it) received in the last seconds.
    private static func list(_ label: String, secondsAgo: Int) async throws -> [Found] {
        let text = try await osascript("""
            on run argv
                set labelName to item 1 of argv
                set since to (current date) - ((item 2 of argv) as integer)
                set out to ""
                tell application "Mail"
                    repeat with acc in accounts
                        set accName to name of acc
                        set box to missing value
                        try
                            set box to mailbox labelName of acc
                        end try
                        if box is not missing value then
                            repeat with m in (messages of box whose date received is greater than or equal to since)
                                set out to out & (id of m) & tab & (message id of m) & tab & accName & linefeed
                            end repeat
                        end if
                    end repeat
                end tell
                return out
            end run
            """, [label, String(secondsAgo)])
        return text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 3 else { return nil }
            let account = f[2...].joined(separator: "\t")
            return Found(id: f[0], messageID: f[1].isEmpty ? "\(account)/\(f[0])" : f[1], account: account)
        }
    }

    /// Message-IDs already labelled by Archiviste in the account (from any Mac).
    private static func labelledIDs(_ account: String, secondsAgo: Int) async throws -> Set<String> {
        let text = try await osascript("""
            on run argv
                set since to (current date) - ((item 2 of argv) as integer)
                set out to ""
                tell application "Mail"
                    set acc to account (item 1 of argv)
                    repeat with i from 3 to count of argv
                        try
                            set box to mailbox (item i of argv) of acc
                            repeat with m in (messages of box whose date received is greater than or equal to since)
                                set out to out & (message id of m) & linefeed
                            end repeat
                        end try
                    end repeat
                end tell
                return out
            end run
            """, [account, String(secondsAgo), MailImport.doneLabel, MailImport.toFetchLabel])
        return Set(text.split(separator: "\n").map(String.init))
    }

    private static func source(_ found: Found, _ label: String) async throws -> String {
        try await osascript("""
            on run argv
                tell application "Mail"
                    set box to mailbox (item 2 of argv) of account (item 1 of argv)
                    return source of (first message of box whose id is ((item 3 of argv) as integer))
                end tell
            end run
            """, [found.account, label, found.id])
    }

    /// Gmail: a copy into the label's folder is the label (the mail stays where it is).
    private static func addLabel(_ name: String, to found: Found, in label: String) async throws {
        _ = try await osascript("""
            on run argv
                tell application "Mail"
                    set acc to account (item 1 of argv)
                    set m to first message of mailbox (item 2 of argv) of acc whose id is ((item 3 of argv) as integer)
                    set targetName to item 4 of argv
                    try
                        set target to mailbox targetName of acc
                    on error
                        tell acc to make new mailbox with properties {name:targetName}
                        set target to mailbox targetName of acc
                    end try
                    duplicate m to target
                end tell
            end run
            """, [found.account, label, found.id, name])
    }
}
