import Foundation
import PDFKit
import Testing
@testable import ArchivisteCore

private func mail(_ pdf: Data, crlf: Bool = false) -> String {
    let b64 = pdf.base64EncodedString(options: .lineLength76Characters).replacingOccurrences(of: "\r\n", with: "\n")
    let s = """
        From: =?UTF-8?Q?Soci=C3=A9t=C3=A9_X?= <billing@x.example>
        Subject: =?UTF-8?B?Vm90cmUgZmFjdHVyZQ==?=
         =?UTF-8?Q?_n=C2=B01?=
        Date: Mon, 30 Nov 2026 10:00:00 +0100
        MIME-Version: 1.0
        Content-Type: multipart/mixed; boundary="outer"

        --outer
        Content-Type: multipart/alternative; boundary=inner

        --inner
        Content-Type: text/plain; charset=utf-8
        Content-Transfer-Encoding: quoted-printable

        Bonjour, voici votre re=C3=A7u.
        --inner
        Content-Type: text/html; charset="utf-8"
        Content-Transfer-Encoding: quoted-printable

        <html><head><style>p { color: red }</style></head><body><p>Montant&nbsp;: 12,00&nbsp;&euro;</p>=
        <table><tr><td>Total</td><td>12,00</td></tr></table><p>&amp;lt;fin&amp;gt;</p></body></html>
        --inner--
        --outer
        Content-Type: application/octet-stream
        Content-Disposition: attachment;
         filename*=utf-8''Facture%20n%C2%B01.pdf
        Content-Transfer-Encoding: base64

        \(b64)
        --outer--

        """
    return crlf ? s.replacingOccurrences(of: "\n", with: "\r\n") : s
}

@Test(arguments: [false, true])
func `un mail MIME : en-têtes, PDF joint et texte du HTML`(crlf: Bool) throws {
    let pdf = MailImport.textPDF("Facture")
    let m = MailMessage(source: mail(pdf, crlf: crlf))
    #expect(m.subject == "Votre facture n°1")
    #expect(m.from == "Société X <billing@x.example>")
    #expect(m.date == "Mon, 30 Nov 2026 10:00:00 +0100")
    #expect(m.pdfs == [MailMessage.Attachment(filename: "Facture n°1.pdf", data: pdf)])
    #expect(m.text.contains("Montant : 12,00 €"))
    #expect(m.text.contains("Total 12,00"))
    #expect(m.text.contains("&lt;fin&gt;"))  // "&amp;lt;" is text, not a tag
    #expect(!m.text.contains("color"))
    #expect(MailImport.outcome(m, bodyAsPDF: true) == .files(m.pdfs))  // its PDFs, never the body as well
}

@Test func `un mail sans PDF : à récupérer, ou son texte en PDF`() throws {
    let source = """
        From: Boutique <shop@example.com>
        Subject: =?ISO-8859-1?Q?Votre_re=E7u?=
        Content-Type: text/plain; charset=ISO-8859-1
        Content-Transfer-Encoding: quoted-printable

        Merci pour votre achat, d=E9j=E0 pay=E9.
        """
    let m = MailMessage(source: source)
    #expect(m.subject == "Votre reçu")
    #expect(m.pdfs.isEmpty)
    #expect(m.text == "Merci pour votre achat, déjà payé.")
    #expect(MailImport.outcome(m, bodyAsPDF: false) == .toFetch)
    guard case .files(let files) = MailImport.outcome(m, bodyAsPDF: true) else { Issue.record("pas de PDF"); return }
    #expect(files.map(\.filename) == ["Votre reçu.pdf"])
    let text = try #require(PDFDocument(data: files[0].data)?.string)
    #expect(text.contains("Objet : Votre reçu"))
    #expect(text.contains("Merci pour votre achat"))
}

@Test func `un long mail en PDF tient sur plusieurs pages`() throws {
    let long = (1...400).map { "Ligne \($0)" }.joined(separator: "\n")
    let doc = try #require(PDFDocument(data: MailImport.textPDF(long)))
    #expect(doc.pageCount > 1)
    #expect(doc.string?.contains("Ligne 400") == true)
}

@Test func `nom de fichier d’une pièce jointe`() {
    #expect(MailMessage.pdfName("a/b:c.PDF", index: 1) == "a-b-c.pdf")
    #expect(MailMessage.pdfName("", index: 2) == "Pièce jointe 2.pdf")
    #expect(MailMessage.pdfName(".pdf", index: 1) == "Pièce jointe 1.pdf")
    #expect(MailMessage.pdfName("..secret", index: 1) == "secret.pdf")
}

@Test func `paramètres MIME : guillemets et RFC 2231 en morceaux`() {
    let (type, p) = MailMessage.parameters(#"Application/PDF; name="a; b.pdf"; filename*0*=utf-8''Re%C3%A7u; filename*1=" final.pdf""#)
    #expect(type == "application/pdf")
    #expect(p["name"] == "a; b.pdf")
    #expect(p["filename"] == "Reçu final.pdf")
}

@Test func `config : libellés Gmail`() throws {
    let json = #"{"mailLabels": [{"label": "Achats", "folder": "~/Achats", "since": "2026-12-01"}], "mailBodyAsPDF": true}"#
    let c = try JSONDecoder().decode(UserConfig.self, from: Data(json.utf8))
    #expect(c.mailLabels == [UserConfig.MailLabel(label: "Achats", folder: "~/Achats", since: "2026-12-01")])
    #expect(c.mailLabels[0].enabled)
    #expect(c.mailLabels[0].sinceDate == Day(2026, 12, 1)?.date())
    #expect(c.mailBodyAsPDF)
    #expect(UserConfig().mailLabels.isEmpty && !UserConfig().mailBodyAsPDF)
}
