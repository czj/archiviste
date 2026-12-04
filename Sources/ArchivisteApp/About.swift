import AppKit

/// The standard About panel (name, icon, version, copyright from Info.plist), plus what it
/// does, the source code and the licence.
enum About {
    static let repository = URL(string: "https://github.com/levups/archiviste")!
    static let readme = URL(string: "https://github.com/levups/archiviste#readme")!
    static let issues = URL(string: "https://github.com/levups/archiviste/issues")!

    static func show() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let small: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: style,
        ]
        let credits = NSMutableAttributedString(
            string: String(localized: "Renames your PDFs, scans and images from their content, entirely on your Mac.") + "\n\n",
            attributes: small)
        var link = small
        link[.link] = repository
        credits.append(NSAttributedString(string: String(localized: "Source code on GitHub"), attributes: link))
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}
