import Foundation

/// An e-mail as Mail hands it over (`source of message`: RFC 5322 with MIME), reduced to what
/// Archiviste files: its PDFs, else its text.
public struct MailMessage: Sendable {
    public struct Attachment: Sendable, Equatable {
        public var filename: String
        public var data: Data
    }

    public var subject = ""
    public var from = ""
    public var date = ""
    /// PDF parts, attached or inline, in the order of the message.
    public var pdfs: [Attachment] = []
    /// The message's own text: its HTML part made plain, else its plain text part.
    public var text = ""

    public init(source: String) {
        // Mail gives the source as text: parts that are not base64 or quoted-printable are
        // already characters, the others plain ASCII until decoded.
        let raw = source.replacingOccurrences(of: "\r\n", with: "\n")
        let top = Part(raw)
        subject = Self.decodeWords(top.header("subject") ?? "")
        from = Self.decodeWords(top.header("from") ?? "")
        date = top.header("date") ?? ""
        var html: String?, plain: String?
        walk(top, html: &html, plain: &plain)
        text = html.map(Self.plainText) ?? plain?.pyStrip ?? ""
    }

    private mutating func walk(_ part: Part, html: inout String?, plain: inout String?, depth: Int = 0) {
        guard depth < 20 else { return }
        let (type, params) = Self.parameters(part.header("content-type") ?? "text/plain")
        if type.hasPrefix("multipart/"), let boundary = params["boundary"] {
            for child in part.children(boundary) { walk(child, html: &html, plain: &plain, depth: depth + 1) }
            return
        }
        let (disposition, dparams) = Self.parameters(part.header("content-disposition") ?? "")
        let filename = (dparams["filename"] ?? params["name"]).map(Self.decodeWords) ?? ""
        if type == "application/pdf" || filename.lowercased().hasSuffix(".pdf") {
            let data = part.decoded()
            if data.starts(with: Data("%PDF".utf8)) || type == "application/pdf" {
                pdfs.append(Attachment(filename: Self.pdfName(filename, index: pdfs.count + 1), data: data))
            }
            return
        }
        guard disposition != "attachment" else { return }
        if type == "text/html", html == nil {
            html = part.text(charset: params["charset"])
        } else if type == "text/plain", plain == nil {
            plain = part.text(charset: params["charset"])
        }
    }

    /// A file name for a PDF part: its own, made safe, else "Pièce jointe N.pdf".
    static func pdfName(_ name: String, index: Int) -> String {
        var base = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .components(separatedBy: .controlCharacters).joined().pyStrip
        if base.lowercased().hasSuffix(".pdf") { base = String(base.dropLast(4)).pyStrip }
        while base.hasPrefix(".") { base.removeFirst() }  // no hidden file
        if base.isEmpty { base = "Pièce jointe \(index)" }
        return String(base.prefix(120)) + ".pdf"
    }

    // MARK: MIME

    struct Part {
        var headers: [String: String] = [:]
        var body = ""

        init(_ raw: String) {
            let split = raw.range(of: "\n\n")
            let head = split.map { String(raw[..<$0.lowerBound]) } ?? raw
            body = split.map { String(raw[$0.upperBound...]) } ?? ""
            var fields: [String: String] = [:], key: String?, value = ""
            for line in head.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
                if line.first == " " || line.first == "\t" {  // folded: continues the field above
                    value += " " + line.pyStrip
                } else if let colon = line.firstIndex(of: ":") {
                    if let key, fields[key] == nil { fields[key] = value.pyStrip }
                    key = String(line[..<colon]).lowercased().pyStrip
                    value = String(line[line.index(after: colon)...])
                }
            }
            if let key, fields[key] == nil { fields[key] = value.pyStrip }
            headers = fields
        }

        func header(_ name: String) -> String? { headers[name] }

        func children(_ boundary: String) -> [Part] {
            var parts: [Part] = [], lines: [Substring]? = nil
            for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed == "--" + boundary + "--" {
                    if let l = lines { parts.append(Part(l.joined(separator: "\n"))) }
                    return parts
                } else if trimmed == "--" + boundary {
                    if let l = lines { parts.append(Part(l.joined(separator: "\n"))) }
                    lines = []
                } else {
                    lines?.append(line)
                }
            }
            if let l = lines { parts.append(Part(l.joined(separator: "\n"))) }  // no closing line
            return parts
        }

        /// The body's bytes, transfer encoding undone.
        func decoded() -> Data {
            switch header("content-transfer-encoding")?.lowercased() ?? "" {
            case "base64":
                return Data(base64Encoded: body.filter { !$0.isWhitespace }, options: .ignoreUnknownCharacters) ?? Data()
            case "quoted-printable":
                return MailMessage.quotedPrintable(body)
            default:
                return Data(body.utf8)
            }
        }

        /// A text part: decoded in its charset, or as it is when it was never encoded.
        func text(charset: String?) -> String {
            switch header("content-transfer-encoding")?.lowercased() ?? "" {
            case "base64", "quoted-printable": MailMessage.string(decoded(), charset: charset)
            default: body
            }
        }
    }

    static func bytes(_ s: String) -> Data { s.data(using: .isoLatin1, allowLossyConversion: true) ?? Data(s.utf8) }

    static func quotedPrintable(_ s: String, underscoreIsSpace: Bool = false) -> Data {
        let src = Array(bytes(s))
        var out = Data(), i = 0
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case 48...57: b - 48
            case 65...70: b - 55
            case 97...102: b - 87
            default: nil
            }
        }
        while i < src.count {
            let b = src[i]
            if b == UInt8(ascii: "=") {
                if i + 1 < src.count, src[i + 1] == UInt8(ascii: "\n") { i += 2; continue }  // soft break
                if i + 2 < src.count, let h = hex(src[i + 1]), let l = hex(src[i + 2]) {
                    out.append(h << 4 | l); i += 3; continue
                }
            }
            out.append(underscoreIsSpace && b == UInt8(ascii: "_") ? UInt8(ascii: " ") : b)
            i += 1
        }
        return out
    }

    /// Text in its charset (UTF-8 if none or unknown, Latin-1 if it is not UTF-8 after all).
    static func string(_ data: Data, charset: String?) -> String {
        if let charset {
            let cf = CFStringConvertIANACharSetNameToEncoding(charset.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) as CFString)
            if cf != kCFStringEncodingInvalidId,
               let s = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))) {
                return s
            }
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    /// `text/html; charset="utf-8"` → ("text/html", ["charset": "utf-8"]), with RFC 2231
    /// parameters (`filename*=utf-8''Facture%20n%C2%B01.pdf`, split ones too) put back together.
    static func parameters(_ value: String) -> (String, [String: String]) {
        var fields: [String] = [], current = "", quoted = false
        for c in value {
            if c == "\"" { quoted.toggle() }
            if c == ";" && !quoted { fields.append(current); current = "" } else { current.append(c) }
        }
        fields.append(current)
        let type = fields.removeFirst().pyStrip.lowercased()
        var plain: [String: String] = [:]
        var extended: [String: [(Int, String, Bool)]] = [:]
        for field in fields {
            guard let eq = field.firstIndex(of: "=") else { continue }
            var key = String(field[..<eq]).pyStrip.lowercased()
            var v = String(field[field.index(after: eq)...]).pyStrip
            if v.hasPrefix("\""), v.hasSuffix("\""), v.count >= 2 { v = String(v.dropFirst().dropLast()) }
            guard key.contains("*") else { plain[key] = v; continue }
            let encoded = key.hasSuffix("*")
            if encoded { key.removeLast() }
            let pieces = key.split(separator: "*", maxSplits: 1)
            let name = String(pieces[0]), index = pieces.count > 1 ? Int(pieces[1]) ?? 0 : 0
            extended[name, default: []].append((index, v, encoded))
        }
        for (name, pieces) in extended {
            var charset: String?, data = Data()
            for (i, (_, v, encoded)) in pieces.sorted(by: { $0.0 < $1.0 }).enumerated() {
                var v = v
                if encoded {
                    if i == 0, let first = v.firstIndex(of: "'"), let second = v[v.index(after: first)...].firstIndex(of: "'") {
                        charset = String(v[..<first])
                        v = String(v[v.index(after: second)...])
                    }
                    data += percentDecoded(v)
                } else {
                    data += Data(v.utf8)
                }
            }
            plain[name] = string(data, charset: charset?.isEmpty == false ? charset : "utf-8")
        }
        return (type, plain)
    }

    static func percentDecoded(_ s: String) -> Data {
        let src = Array(s.utf8)
        var out = Data(), i = 0
        while i < src.count {
            if src[i] == UInt8(ascii: "%"), i + 2 < src.count,
               let b = UInt8(String(decoding: src[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                out.append(b); i += 3
            } else {
                out.append(src[i]); i += 1
            }
        }
        return out
    }

    static let encodedWord = Rx(#"=\?([^?\s]+)\?([BbQq])\?([^?\s]*)\?="#)
    static let betweenWords = Rx(#"(\?=)\s+(=\?)"#)

    /// RFC 2047 headers: `=?UTF-8?Q?Votre_re=C3=A7u?=` → "Votre reçu". Words side by side join
    /// without the space between them.
    static func decodeWords(_ s: String) -> String {
        let joined = betweenWords.re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: s.utf16.count),
                                                              withTemplate: "$1$2")
        let ns = joined as NSString
        var out = "", last = 0
        for m in encodedWord.matches(joined) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let charset = ns.substring(with: m.range(at: 1)), mode = ns.substring(with: m.range(at: 2)).uppercased()
            let text = ns.substring(with: m.range(at: 3))
            let data = mode == "B" ? Data(base64Encoded: text, options: .ignoreUnknownCharacters) ?? Data()
                : quotedPrintable(text, underscoreIsSpace: true)
            out += string(data, charset: charset.split(separator: "*").first.map(String.init))
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out.pyStrip
    }

    // MARK: HTML to text

    static let dropBlocks = Rx(#"(?is)<(head|style|script|title)\b.*?</\1\s*>"#)
    static let comments = Rx(#"(?s)<!--.*?-->"#)
    static let lineTags = Rx(#"(?i)<\s*(br|/p|/div|/tr|/h[1-6]|/li|/table|hr)\b[^>]*>"#)
    static let cellTags = Rx(#"(?i)<\s*/t[dh]\s*>"#)
    static let listItem = Rx(#"(?i)<\s*li\b[^>]*>"#)
    static let tags = Rx(#"<[^>]*>"#)
    static let spaces = Rx(#"[ \t\u{00A0}]+"#)
    static let blankLines = Rx(#"\n\s*\n(\s*\n)+"#)
    static let numericEntity = Rx(#"&#(x[0-9a-fA-F]+|[0-9]+);"#)

    static let entities: [String: String] = [
        "nbsp": " ", "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "euro": "€",
        "eacute": "é", "egrave": "è", "ecirc": "ê", "euml": "ë", "agrave": "à", "acirc": "â",
        "ccedil": "ç", "ocirc": "ô", "ucirc": "û", "ugrave": "ù", "icirc": "î", "iuml": "ï",
        "Eacute": "É", "Egrave": "È", "Agrave": "À", "Ccedil": "Ç", "laquo": "«", "raquo": "»",
        "rsquo": "’", "lsquo": "‘", "ldquo": "“", "rdquo": "”", "hellip": "…", "ndash": "–",
        "mdash": "—", "deg": "°", "copy": "©", "reg": "®", "times": "×", "zwnj": "", "shy": "",
    ]

    /// An HTML mail as readable text: blocks on their own lines, cells side by side.
    static func plainText(_ html: String) -> String {
        var s = dropBlocks.sub(html, "")
        s = comments.sub(s, "")
        s = s.replacingOccurrences(of: "\n", with: " ")
        s = lineTags.sub(s, "\n")
        s = listItem.sub(s, "\n• ")
        s = cellTags.sub(s, "  ")
        s = tags.sub(s, "")
        s = decodeEntities(s)
        s = spaces.sub(s, " ")
        s = s.split(separator: "\n", omittingEmptySubsequences: false).map { String($0).pyStrip }.joined(separator: "\n")
        return blankLines.sub(s, "\n\n").pyStrip
    }

    static func decodeEntities(_ s: String) -> String {
        var s = s
        for m in numericEntity.matches(s).reversed() {
            let ns = s as NSString, v = ns.substring(with: m.range(at: 1))
            let code = v.hasPrefix("x") || v.hasPrefix("X") ? UInt32(v.dropFirst(), radix: 16) : UInt32(v)
            let c = code.flatMap { Unicode.Scalar($0) }.map { String(Character($0)) } ?? ""
            s = ns.replacingCharacters(in: m.range, with: c)
        }
        for (name, value) in entities where name != "amp" && s.contains("&\(name);") {
            s = s.replacingOccurrences(of: "&\(name);", with: value)
        }
        return s.replacingOccurrences(of: "&amp;", with: "&")  // last: "&amp;lt;" is "&lt;" as text
    }
}
