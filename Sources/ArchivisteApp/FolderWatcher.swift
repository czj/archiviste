import Foundation
import OSLog
import ArchivisteCore

/// Reports files that newly arrive in a folder, once they have settled: same size and same
/// modification time two looks in a row, and not marked busy by the Finder or a browser (a
/// scanner, a download, a copy from a NAS or AirDrop may still be writing). Files present at
/// start are left alone, and so are those `accepts` turns down (wrong type, already handled).
final class FolderWatcher {
    private let url: URL
    private let accepts: (URL) -> Bool
    private let onNew: ([URL]) -> Void
    private let onStuck: ([URL]) -> Void
    private var source: DispatchSourceFileSystemObject?
    private var known: Set<String>
    /// path → what the last look saw (nil: not looked at yet).
    private var pending: [String: FileReadiness.Fingerprint?] = [:]
    /// path → since when it has stayed the same without being ready (empty, or a Finder copy).
    private var unchangedSince: [String: Date] = [:]
    /// Files left as stalled copies (path → how they were then): taken again if they change.
    private var left: [String: FileReadiness.Fingerprint] = [:]
    private var settling: Task<Void, Never>?

    /// A file that stays the same this long while still marked as being copied is left.
    static let giveUpAfter: TimeInterval = 600

    /// Whether the folder is watched: false when it could not be opened (on a disk or a share
    /// not mounted yet) or is gone (its disk ejected, the folder deleted), and the owner makes a
    /// new watcher once it is back.
    var isWatching: Bool { source != nil }

    /// `since`: when this folder was last watched. Files added after it (while the app was not
    /// running) are taken like new arrivals; without it, everything already there is left alone.
    /// `onStuck`: files left because they stayed marked as being copied (see `giveUpAfter`).
    init(_ url: URL, since: Date? = nil, accepts: @escaping (URL) -> Bool,
         onStuck: @escaping ([URL]) -> Void = { _ in }, onNew: @escaping ([URL]) -> Void) {
        self.url = url
        self.accepts = accepts
        self.onStuck = onStuck
        self.onNew = onNew
        let present = Self.files(in: url)
        let missed = since.map { since in present.filter { (Self.added($0) ?? .distantPast) > since } } ?? []
        known = Set(present.map(\.path)).subtracting(missed.map(\.path))
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else {
            Logger(subsystem: "com.github.czj.archiviste", category: "watch")
                .error("Impossible de surveiller \(url.path, privacy: .private)")
            return
        }
        // Dispatch sources predate Swift concurrency; the handler runs on the main queue.
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .revoke],
                                                            queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let source = self.source else { return }
                if source.data.isDisjoint(with: [.delete, .revoke]) {
                    self.scan()
                } else {  // blind from now on: say so, rather than look watched
                    source.cancel()
                    self.source = nil
                }
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
        if !missed.isEmpty { scan() }  // catch up: they settle and go out like arrivals
    }

    isolated deinit {
        source?.cancel()
        settling?.cancel()
    }

    func ignore(_ file: URL) { known.insert(file.path) }

    /// When the file entered this folder (Finder's "Date Added"), else its creation.
    private static func added(_ file: URL) -> Date? {
        let values = try? file.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
        return values?.addedToDirectoryDate ?? values?.creationDate
    }

    private static func files(in dir: URL) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey],
                                                                options: .skipsHiddenFiles)) ?? []
        return all.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
    }

    private func scan() {
        let present = Self.files(in: url)
        known.formIntersection(present.map(\.path))  // forget files that left (one listing, no stat per file)
        // A file left as a stalled copy that has changed since (the copy resumed, or the download
        // renamed over it): looked at again like a new arrival.
        left = left.filter { known.contains($0.key) }
        for (path, then) in left where FileReadiness.fingerprint(URL(fileURLWithPath: path)) != then {
            left[path] = nil
            known.remove(path)
        }
        for file in present where !known.contains(file.path) && pending[file.path] == nil && accepts(file) {
            pending[file.path] = .some(nil)
        }
        guard !pending.isEmpty, settling == nil else { return }
        settling = Task { [weak self] in
            while let self, !self.pending.isEmpty {
                try? await Task.sleep(for: .seconds(1.5))
                self.check()
            }
            self?.settling = nil
        }
    }

    /// Emit files that did not change since the last look, and that nobody marks as still being written.
    private func check() {
        var ready: [URL] = [], stuck: [URL] = []
        for (path, last) in pending {
            let url = URL(fileURLWithPath: path)
            guard let now = FileReadiness.fingerprint(url) else {
                pending[path] = nil  // gone (moved, deleted, renamed by the download)
                unchangedSince[path] = nil
                continue
            }
            guard now == last else {  // still changing
                pending[path] = .some(now)
                unchangedSince[path] = nil
                continue
            }
            let busy = FileReadiness.isBusy(url)
            if now.size > 0 && !busy {
                pending[path] = nil
                unchangedSince[path] = nil
                known.insert(path)
                ready.append(url)
                continue
            }
            // Unchanged but empty, or still dated as a Finder copy: a copy cut short (source disk
            // pulled, Finder quit) stays so for good. Not looked at every 1.5 s for ever: after a
            // while it is left, and a busy one said, since it may be a broken half of a file.
            // Never while Firefox's `.part` is there: a long download keeps its placeholder empty.
            let since = unchangedSince[path] ?? Date()
            unchangedSince[path] = since
            let downloading = FileManager.default.fileExists(atPath: path + ".part")
            if !downloading, Date().timeIntervalSince(since) > Self.giveUpAfter {
                pending[path] = nil
                unchangedSince[path] = nil
                known.insert(path)
                left[path] = now
                if busy { stuck.append(url) }
            }
        }
        if !ready.isEmpty { onNew(ready.sorted { $0.path < $1.path }) }
        if !stuck.isEmpty { onStuck(stuck.sorted { $0.path < $1.path }) }
    }
}
