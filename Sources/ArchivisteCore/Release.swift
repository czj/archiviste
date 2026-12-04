import Foundation

/// Published versions: how the app tells a newer one, and which download it trusts.
public enum Release {
    public static let repository = "levups/archiviste"
    public static let bundleID = "com.github.czj.archiviste"
    /// A build signed "Archiviste Dev" (scripts/build-app.sh) is "Archiviste Dev",
    /// `com.github.czj.archiviste.dev`: it lives beside the installed app, with its own
    /// permissions, preferences and config folder, and never updates itself.
    public static let devBundleID = bundleID + ".dev"
    public static var isDevBuild: Bool { Bundle.main.bundleIdentifier == devBundleID }
    /// SHA-1 of the "Archiviste Release" certificate (self-signed), which signs every published app:
    /// macOS keeps its permissions (Automation of Mail…) from one version to the next.
    public static let certificateSHA1 = "dab2a6c1e10ea4f7b169bb54c60595183e37c439"
    /// Only an app meeting it is ever installed (same check as scripts/release.sh and install.sh).
    public static var requirement: String {
        #"identifier "\#(bundleID)" and certificate root = H"\#(certificateSHA1)""#
    }

    /// Digits and dots only ("1.3.0"): it goes into a URL.
    public static func isVersion(_ s: String) -> Bool {
        s.wholeMatch(of: #/[0-9]{1,4}(\.[0-9]{1,4}){1,3}/#) != nil
    }

    /// "1.10.0" is newer than "1.9.2"; "1.3" and "1.3.0" are the same.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// The SHA-256 of `name` in a `shasum -a 256` listing, lowercased.
    public static func checksum(of name: String, in sums: String) -> String? {
        for line in sums.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            if parts.count == 2, parts[1] == name || parts[1] == "*\(name)" { return parts[0].lowercased() }
        }
        return nil
    }
}
