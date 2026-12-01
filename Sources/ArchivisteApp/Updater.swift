import AppKit
import ArchivisteCore
import CryptoKit
import OSLog
import Security
import UserNotifications

/// Looks for a newer release on GitHub: one anonymous request, at launch and every 12 hours,
/// unless turned off (Réglages › Général). Nothing about the user or their files is sent.
/// Installing downloads the release, checks its SHA-256 and that the app is signed with the
/// Archiviste Release key, swaps it in and reopens it. Nothing downloaded runs before that check.
@Observable
final class Updater {
    enum State: Equatable {
        case idle, checking, upToDate, failed, installing
        case available(String)
    }

    var state = State.idle

    private static let automaticKey = "checkForUpdates"
    var automatic = UserDefaults.standard.object(forKey: Updater.automaticKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(automatic, forKey: Self.automaticKey)
            if automatic { Task { await check() } }
        }
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var available: String? {
        if case .available(let version) = state { version } else { nil }
    }

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "com.github.czj.archiviste", category: "update")

    func start() {
        guard loop == nil, Bundle.main.bundleIdentifier != nil else { return }  // not from `swift run`
        loop = Task { [weak self] in
            while !Task.isCancelled {
                if self?.automatic == true { await self?.check() }
                try? await Task.sleep(for: .seconds(12 * 3600))
            }
        }
    }

    private struct Latest: Decodable {
        let tagName: String
        let draft: Bool
        let prerelease: Bool
    }

    /// `notify`: a notification the first time a version is found, for the automatic checks; a
    /// check asked for (menus, Réglages) answers on screen instead.
    func check(notify: Bool = true) async {
        guard state != .checking, state != .installing else { return }
        state = .checking
        do {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Release.repository)/releases/latest")!)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Archiviste/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            if status == 404 { state = .upToDate; return }  // nothing published yet
            guard status == 200 else { throw URLError(.badServerResponse) }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let latest = try decoder.decode(Latest.self, from: data)
            let version = String(latest.tagName.drop { $0 == "v" })
            if !latest.draft, !latest.prerelease, Release.isVersion(version),
               Release.isNewer(version, than: Self.currentVersion) {
                if state != .available(version) { log.info("Version \(version, privacy: .public) disponible") }
                state = .available(version)
                announce(version, notify: notify)
            } else {
                state = .upToDate
            }
        } catch {
            state = .failed
            log.error("Recherche de mise à jour : \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The last version announced, so each one is announced once (UserDefaults, per Mac).
    private static let announcedKey = "announcedUpdate"

    /// The checks are otherwise silent: a notification says a version is out, once per version,
    /// with Installer. A version seen on screen (a check asked for) counts as announced.
    private func announce(_ version: String, notify: Bool) {
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: Self.announcedKey) != version else { return }
        defaults.set(version, forKey: Self.announcedKey)
        guard notify, Bundle.main.bundleIdentifier != nil else { return }  // not from `swift run`
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Archiviste \(version) est disponible")
        content.body = String(localized: "Installez-la maintenant, ou plus tard depuis le menu Archiviste.")
        content.categoryIdentifier = Notifications.update
        content.userInfo = [Notifications.version: version]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "update-" + version, content: content, trigger: nil))
    }

    /// Installer in the notification: the click is the confirmation. A version no newer than
    /// this one (an old notification) is ignored.
    func installNow(_ version: String) {
        guard Release.isVersion(version), Release.isNewer(version, than: Self.currentVersion),
              state != .installing else { return }
        Task { await install(version) }
    }

    /// What the menus' update item says: the version found, or a check to run.
    var menuTitle: String {
        if let available { String(localized: "Installer Archiviste \(available)…") }
        else { String(localized: "Rechercher les mises à jour…") }
    }

    /// Whether the menus' update item can be used (not while a check or an install runs).
    var menuEnabled: Bool { state != .checking && state != .installing }

    /// The menus' update item: checks now and always answers, with the install dialog, "up to
    /// date" or "check failed". A check already running (the automatic one) is waited for.
    func checkFromMenu() {
        Task {
            while state == .checking { try? await Task.sleep(for: .milliseconds(200)) }
            await check(notify: false)
            switch state {
            case .available(let version):
                offerInstall(version)
            case .upToDate:
                inform(String(localized: "Archiviste est à jour"),
                       String(localized: "La version \(Self.currentVersion) est la plus récente."))
            case .failed:
                inform(String(localized: "Recherche impossible"),
                       String(localized: "Vérifiez la connexion à Internet, puis réessayez."))
            default:
                break
            }
        }
    }

    private func inform(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }

    /// Asks, then installs `version` and reopens Archiviste.
    func offerInstall(_ version: String) {
        guard Release.isVersion(version) else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Installer Archiviste \(version) ?")
        alert.informativeText = String(localized: "Archiviste télécharge la nouvelle version, vérifie qu’elle est bien signée avec sa clé de publication, la met à la place de celle-ci, puis se rouvre.")
        alert.addButton(withTitle: String(localized: "Installer"))
        alert.addButton(withTitle: String(localized: "Plus tard"))
        alert.addButton(withTitle: String(localized: "Voir les nouveautés"))
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            Task { await install(version) }
        case .alertThirdButtonReturn:
            NSWorkspace.shared.open(URL(string: "https://github.com/\(Release.repository)/releases/tag/v\(version)")!)
        default:
            break
        }
    }

    enum InstallError: LocalizedError {
        case download, checksum, archive, signature, version, destination

        var errorDescription: String? {
            switch self {
            case .download: String(localized: "Le téléchargement a échoué.")
            case .checksum: String(localized: "L’archive téléchargée est abîmée.")
            case .archive: String(localized: "L’archive ne contient pas l’app attendue.")
            case .signature: String(localized: "L’app téléchargée n’est pas signée avec la clé de publication d’Archiviste.")
            case .version: String(localized: "L’app téléchargée n’est pas la version attendue.")
            case .destination: String(localized: "Impossible d’écrire dans le dossier Applications.")
            }
        }
    }

    private func install(_ version: String) async {
        log.info("Installation de \(version, privacy: .public)")
        let before = state
        state = .installing
        do {
            let base = "https://github.com/\(Release.repository)/releases/download/v\(version)"
            let (archive, archiveResponse) = try await URLSession.shared.data(from: URL(string: "\(base)/Archiviste.zip")!)
            let (sums, sumsResponse) = try await URLSession.shared.data(from: URL(string: "\(base)/SHA256SUMS")!)
            guard (archiveResponse as? HTTPURLResponse)?.statusCode == 200,
                  (sumsResponse as? HTTPURLResponse)?.statusCode == 200 else { throw InstallError.download }
            guard let expected = Release.checksum(of: "Archiviste.zip", in: String(decoding: sums, as: UTF8.self)),
                  Self.sha256(archive) == expected else { throw InstallError.checksum }

            let destination = Self.installURL
            let fm = FileManager.default
            // A staging folder on the destination's volume, so the swap is a rename.
            guard let staging = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                            appropriateFor: destination.deletingLastPathComponent(), create: true)
            else { throw InstallError.destination }
            defer { try? fm.removeItem(at: staging) }
            let zip = staging.appendingPathComponent("Archiviste.zip")
            try archive.write(to: zip)
            try await Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, staging.path])
            let app = staging.appendingPathComponent("Archiviste.app")
            guard fm.fileExists(atPath: app.path) else { throw InstallError.archive }
            guard Self.isSignedForRelease(app) else { throw InstallError.signature }
            guard Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version
            else { throw InstallError.version }

            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: app)
            } else {
                try fm.moveItem(at: app, to: destination)
            }
            log.info("\(version, privacy: .public) installée dans \(destination.path, privacy: .public), réouverture")
            relaunch(destination)
        } catch {
            state = before
            log.error("\(version, privacy: .public) non installée : \(error.localizedDescription, privacy: .public)")
            let alert = NSAlert()
            alert.messageText = String(localized: "La mise à jour n’a pas pu s’installer")
            alert.informativeText = error.localizedDescription + " " + String(localized: "Rien n’a été modifié.")
            NSApp.activate()
            alert.runModal()
        }
    }

    /// This copy if it lives in an Applications folder, else /Applications (a build run from
    /// elsewhere stays where it is).
    private static var installURL: URL {
        let current = Bundle.main.bundleURL
        return current.deletingLastPathComponent().lastPathComponent == "Applications"
            ? current : URL(fileURLWithPath: "/Applications/Archiviste.app")
    }

    nonisolated static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func isSignedForRelease(_ app: URL) -> Bool {
        var code: SecStaticCode?, requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(Release.requirement as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    private static func run(_ tool: String, _ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { process in
                if process.terminationStatus == 0 { continuation.resume() } else { continuation.resume(throwing: InstallError.archive) }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }

    /// Opens the new copy once this one has quit.
    private func relaunch(_ app: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"",
                             "sh", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try? process.run()
        AppDelegate.quitting = true  // no "keep running in the background?" question
        NSApp.terminate(nil)
    }
}
