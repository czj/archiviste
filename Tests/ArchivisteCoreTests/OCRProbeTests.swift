import Foundation
import Testing
import Vision
import PDFKit
@testable import ArchivisteCore

@Test func `sonde OCR (temporaire)`() async throws {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: 600, height: 200)
    let consumer = try #require(CGDataConsumer(data: data))
    let ctx = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
    ctx.beginPDFPage(nil)
    ctx.textPosition = CGPoint(x: 20, y: 90)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Avis d'imposition 2026",
        attributes: [.font: CTFontCreateWithName("Helvetica" as CFString, 28, nil)])), ctx)
    ctx.endPDFPage(); ctx.closePDF()
    let page = try #require(PDFDocument(data: data as Data)?.page(at: 0))
    let image = try #require(Extractor.render(page, dpi: 150))
    for (level, langs) in [(RecognizeTextRequest.RecognitionLevel.accurate, ["fr-FR", "en-US", "de-DE", "es-ES", "it-IT"]),
                           (.accurate, ["fr-FR"]), (.fast, ["en-US"])] {
        var r = RecognizeTextRequest()
        r.recognitionLevel = level
        r.recognitionLanguages = langs.map { Locale.Language(identifier: $0) }
        do {
            let obs = try await r.perform(on: image)
            print("OCR-PROBE \(level) \(langs): \(obs.count) obs: \(obs.compactMap { $0.topCandidates(1).first?.string })")
        } catch {
            print("OCR-PROBE \(level) \(langs) ERROR: \(error)")
        }
    }
}
