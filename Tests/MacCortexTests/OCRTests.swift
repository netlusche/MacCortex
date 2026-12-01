import Foundation
import PDFKit
import Testing
@testable import MacCortex

@Suite("Texterkennung (OCR)", .serialized)
struct OCRTests {
    private let scanText = "Mietvertrag für die Wohnung in Bielefeld. Die Kaution beträgt drei Monatsmieten."

    @Test func recognizesTextOnScannedPages() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = try dir.makePDF(contents: [.scan(scanText)], named: "scan.pdf")
        // Ohne Texterkennung: kein Text (wie bisher „Kein Text“).
        #expect(try PDFExtractor(recognizeText: false).extract(from: url).isEmpty)

        let document = try PDFExtractor().extract(from: url)
        #expect(document.method == "PDFKit + OCR")
        let text = document.allText
        #expect(text.localizedCaseInsensitiveContains("Mietvertrag"))
        #expect(text.localizedCaseInsensitiveContains("Bielefeld"))
        #expect(text.localizedCaseInsensitiveContains("Kaution"))
    }

    @Test func handlesMixedDocumentsPagePerPage() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let digital = "Diese Seite hat eine echte Textebene mit ausreichend Inhalt für die Erkennung als Text."
        let url = try dir.makePDF(contents: [.text(digital), .scan(scanText)], named: "gemischt.pdf")

        let document = try PDFExtractor().extract(from: url)
        #expect(document.sections.count == 2)
        guard case .prose(let first, let firstText) = document.sections[0],
              case .prose(let second, let secondText) = document.sections[1] else {
            Issue.record("Unerwartete Abschnitte")
            return
        }
        #expect(first == "Seite 1")
        #expect(collapsed(firstText) == digital)
        #expect(second == "Seite 2")
        #expect(secondText.localizedCaseInsensitiveContains("Kaution"))
    }

    @Test func leavesTextPDFsUntouched() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let digital = "Ein ganz normales digitales PDF mit genügend Text, damit keine Texterkennung nötig ist."
        let url = try dir.makePDF(contents: [.text(digital)], named: "text.pdf")
        let document = try PDFExtractor().extract(from: url)
        #expect(document.method == "PDFKit")
        #expect(collapsed(document.allText) == digital)
    }

    /// PDFKit liefert Zeilenumbrüche an den Zeilenenden – für den Vergleich Leerraum vereinheitlichen.
    private func collapsed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    @Test func pdfVersionWasRaisedForOCR() {
        #expect(ProcessingVersion.current(for: .pdf) > ProcessingVersion.initial)
        #expect(ProcessingVersion.current(for: .docx) == ProcessingVersion.initial)
    }
}
