import CoreText
import Foundation

/// What a mail under a watched Gmail label becomes: its PDFs, else a PDF of the mail itself or
/// a "to fetch" label (the invoice is on the sender's site).
public enum MailImport {
    /// Gmail labels Archiviste puts on the mails it handled (folders of the account in Mail).
    public static let doneLabel = "Archiviste/Traité"
    public static let toFetchLabel = "Archiviste/À récupérer"

    public enum Outcome: Equatable {
        /// Files to write in the label's folder, then the mail gets `doneLabel`.
        case files([MailMessage.Attachment])
        /// No PDF: the mail gets `toFetchLabel`, nothing is written.
        case toFetch
    }

    public static func outcome(_ mail: MailMessage, bodyAsPDF: Bool) -> Outcome {
        if !mail.pdfs.isEmpty { return .files(mail.pdfs) }
        guard bodyAsPDF else { return .toFetch }
        return .files([MailMessage.Attachment(filename: MailMessage.pdfName(mail.subject, index: 1), data: pdf(of: mail))])
    }

    /// The mail as an A4 PDF of text (sender, date, subject, then the body): what the model reads
    /// to name it, and a receipt to keep.
    public static func pdf(of mail: MailMessage) -> Data {
        let head = [("De", mail.from), ("Date", mail.date), ("Objet", mail.subject)]
            .filter { !$0.1.isEmpty }.map { "\($0.0) : \($0.1)" }.joined(separator: "\n")
        return textPDF(head + "\n\n" + mail.text)
    }

    static func textPDF(_ text: String) -> Data {
        let font = CTFontCreateWithName("Helvetica" as CFString, 11, nil)
        let attributed = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: data), let ctx = CGContext(consumer: consumer, mediaBox: &page, nil) else {
            return Data()
        }
        let path = CGPath(rect: page.insetBy(dx: 56, dy: 56), transform: nil)
        var start = 0
        repeat {
            ctx.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0), path, nil)
            CTFrameDraw(frame, ctx)
            ctx.endPDFPage()
            let shown = CTFrameGetVisibleStringRange(frame).length
            if shown == 0 { break }
            start += shown
        } while start < attributed.length
        ctx.closePDF()
        return data as Data
    }
}
