import Darwin
import Foundation

/// Which file this is on disk (volume and inode), whatever its name now. Kept when Archiviste
/// renames or files a file, so that undoing it later moves that file back and never another one
/// put at the same path since.
///
/// The volume is its UUID, not the device number (`st_dev`): that one is handed out at mount, so
/// it changes when a disk or a share is plugged in again, or after a restart, and the history
/// keeps entries for weeks. Some network shares have no UUID: then the inode alone, at the same
/// path, says it.
///
/// FAT disks (USB sticks) give a deleted file's inode to the next file written: the creation
/// date (whole seconds) tells them apart. Compared only when both sides have it.
public struct FileIdentity: Codable, Hashable, Sendable {
    public let volume: String?
    public let inode: UInt64
    /// Seconds since 1970 of the file's creation; nil in identities kept before it was.
    public let created: Int64?

    public init(volume: String?, inode: UInt64, created: Int64? = nil) {
        self.volume = volume
        self.inode = inode
        self.created = created
    }

    /// The identity of what is at `url` now (a link itself, not what it points to); nil if nothing is.
    public init?(_ url: URL) {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        let uuid = (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
        self.init(volume: uuid, inode: UInt64(st.st_ino), created: Int64(st.st_birthtimespec.tv_sec))
    }

    public static func == (a: FileIdentity, b: FileIdentity) -> Bool {
        guard a.inode == b.inode, a.volume == b.volume else { return false }
        if let x = a.created, let y = b.created { return x == y }
        return true
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(inode)
        hasher.combine(volume)
    }
}

/// Whether a file is still being written by someone else. A size that stops changing is not
/// always enough: some writers pause, others reserve the final name first.
public enum FileReadiness {
    /// The creation date the Finder (and AirDrop) gives a file it is still copying, greyed out in
    /// its windows; the real date comes back when the copy ends. Today's Finder writes 24 January
    /// 1984 08:00 UTC (seen copying onto a disk on macOS 27); older ones wrote 14 February 1946
    /// 08:34:56 UTC, kept in case a copy comes from one of them.
    static let busyCreationDates = [Date(timeIntervalSince1970: 443_779_200), Date(timeIntervalSince1970: -753_549_904)]

    /// Once written in local time: allow a day either way. No real document was created on either day.
    static let busyTolerance: TimeInterval = 86400

    /// Being copied by the Finder, or Firefox's empty placeholder for a download still running
    /// next to it as `<name>.part`.
    public static func isBusy(_ url: URL) -> Bool {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return false }
        let created = TimeInterval(st.st_birthtimespec.tv_sec)
        if busyCreationDates.contains(where: { abs(created - $0.timeIntervalSince1970) <= busyTolerance }) { return true }
        return st.st_size == 0 && FileManager.default.fileExists(atPath: url.path + ".part")
    }

    /// What two looks compare to tell a file stopped changing: its size and its modification time.
    public struct Fingerprint: Equatable, Sendable {
        public let size: Int64
        let seconds: Int
        let nanoseconds: Int
    }

    public static func fingerprint(_ url: URL) -> Fingerprint? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        return Fingerprint(size: Int64(st.st_size), seconds: Int(st.st_mtimespec.tv_sec),
                           nanoseconds: Int(st.st_mtimespec.tv_nsec))
    }
}

/// Disks and network shares a folder may live on.
public enum Volumes {
    /// The name of the volume `folder` is on, when that volume is not connected now: a folder
    /// under `/Volumes/<name>` with nothing mounted there. nil for a folder on the Mac's own disk,
    /// or on a volume that is there.
    public static func missing(for folder: URL) -> String? {
        let parts = folder.standardizedFileURL.pathComponents
        guard parts.count >= 3, parts[0] == "/", parts[1] == "Volumes" else { return nil }
        let mount = "/Volumes/" + parts[2]
        var point = stat(), volumes = stat()
        guard lstat(mount, &point) == 0 else { return parts[2] }  // nothing there at all
        if point.st_mode & S_IFMT == S_IFLNK { return nil }  // the startup disk's own link to "/"
        guard stat("/Volumes", &volumes) == 0 else { return nil }
        // A mount point lives on another device than /Volumes; an empty folder left behind does not.
        return point.st_dev == volumes.st_dev ? parts[2] : nil
    }
}

/// Finder tags, as the Finder shows them (with a color when the tag is one of its own).
public enum FinderTags {
    public static func tags(_ url: URL) -> [String] {
        var url = url
        url.removeAllCachedResourceValues()
        return (try? url.resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? []
    }

    /// Adds the tags the file does not have yet (case ignored, like the Finder); returns those added.
    @discardableResult
    public static func add(_ wanted: [String], to url: URL) throws -> [String] {
        let have = tags(url)
        var added: [String] = []
        for tag in wanted.map({ $0.trimmingCharacters(in: .whitespaces) }) where !tag.isEmpty {
            let all = have + added
            if !all.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { added.append(tag) }
        }
        guard !added.isEmpty else { return [] }
        try (url as NSURL).setResourceValue(have + added, forKey: .tagNamesKey)
        return added
    }

    /// Takes these tags off (an undo); the others stay.
    public static func remove(_ unwanted: [String], from url: URL) throws {
        let have = tags(url)
        let kept = have.filter { tag in !unwanted.contains { $0.caseInsensitiveCompare(tag) == .orderedSame } }
        guard kept.count != have.count else { return }
        try (url as NSURL).setResourceValue(kept, forKey: .tagNamesKey)
    }
}

/// Where a download came from, as the Finder's Get Info shows it ("Provenance").
public enum DownloadOrigin {
    static let attribute = "com.apple.metadata:kMDItemWhereFroms"

    /// Every address macOS kept for the file (the file's, then the page it was on), in order.
    public static func addresses(_ url: URL) -> [String] {
        let data: Data? = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return nil }
            let size = getxattr(path, attribute, nil, 0, 0, 0)
            guard size > 0 else { return nil }
            var buffer = [UInt8](repeating: 0, count: size)
            guard getxattr(path, attribute, &buffer, size, 0, 0) == size else { return nil }
            return Data(buffer)
        }
        guard let data, let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any] else {
            return []
        }
        return list.compactMap { $0 as? String }.filter { !$0.isEmpty }
    }

    /// Whether one of those addresses has `site` in it ("impots.gouv.fr", "urssaf.fr/espace"),
    /// case ignored. Only web addresses: a mail's message id says nothing. A `blob:` link does:
    /// a page that builds its PDF itself (a bank's or an insurer's client area) gives Safari
    /// only that, `blob:https://espaceclient.axa.fr/<uuid>`, and it starts with the page's site.
    /// Only the blob's origin is looked into: the rest is a random UUID, whose hex digits would
    /// hold a short site ("EDF", "caf") about once in 200 downloads. A site copied with its
    /// `blob:` (as the tester prints the address) is taken without it.
    public static func matches(_ url: URL, site: String) -> Bool {
        var site = Substring(site.trimmingCharacters(in: .whitespaces))
        if site.lowercased().hasPrefix("blob:") { site = site.dropFirst(5) }
        guard !site.isEmpty else { return true }
        return addresses(url).contains { address in
            var web = Substring(address)
            if web.lowercased().hasPrefix("blob:") {
                web = web.dropFirst(5)
                if let scheme = web.range(of: "://"), let slash = web[scheme.upperBound...].firstIndex(of: "/") {
                    web = web[..<slash]  // https://espaceclient.axa.fr
                }
            }
            let lower = web.lowercased()
            return (lower.hasPrefix("http://") || lower.hasPrefix("https://"))
                && web.range(of: site, options: .caseInsensitive) != nil
        }
    }
}
