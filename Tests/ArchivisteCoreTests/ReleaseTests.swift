import Foundation
import Testing
@testable import ArchivisteCore

@Test func `versions: format and order`() {
    #expect(Release.isVersion("1.3.0") && Release.isVersion("2.0"))
    #expect(!Release.isVersion("1.3.0-beta") && !Release.isVersion("1") && !Release.isVersion("1.3; rm -rf"))
    #expect(Release.isNewer("1.10.0", than: "1.9.2"))
    #expect(Release.isNewer("1.3.1", than: "1.3"))
    #expect(!Release.isNewer("1.3", than: "1.3.0"))
    #expect(!Release.isNewer("1.2.9", than: "1.3.0"))
}

@Test func `checksum in SHA256SUMS`() {
    let sums = """
        ABCDEF0123  Archiviste.zip
        9876543210 *archiviste-cli.tar.gz
        """
    #expect(Release.checksum(of: "Archiviste.zip", in: sums) == "abcdef0123")
    #expect(Release.checksum(of: "archiviste-cli.tar.gz", in: sums) == "9876543210")
    #expect(Release.checksum(of: "Autre.zip", in: sums) == nil)
}

@Test func `signature requirement: the app and the release key`() {
    #expect(Release.certificateSHA1.wholeMatch(of: #/[0-9a-f]{40}/#) != nil)
    #expect(Release.requirement == #"identifier "com.github.czj.archiviste" and certificate root = H"\#(Release.certificateSHA1)""#)
}

@Test func `install.sh requires the same signature as the app`() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let script = try String(contentsOf: root.appendingPathComponent("scripts/install.sh"), encoding: .utf8)
    #expect(script.contains("REQUIREMENT='\(Release.requirement)'"))
}
