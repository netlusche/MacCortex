import AppKit
import PDFKit

// MARK: - Text & Markdown

struct PlainTextExtractor: DocumentExtractor {
    let isMarkdown: Bool

    func extract(from url: URL) throws -> ExtractedDocument {
        let text = try Self.readText(url).normalizedForIndexing
        guard isMarkdown else {
            return ExtractedDocument(sections: [.prose(location: nil, text: text)], method: "Text")
        }
        return ExtractedDocument(sections: Self.markdownSections(text), method: "Markdown")
    }

    static func readText(_ url: URL) throws -> String {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw ExtractionError.unreadable(error.localizedDescription)
        }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: data, encoding: .utf16), data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return utf16
        }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    /// Teilt Markdown an Überschriften (`#` … `######`) in Abschnitte.
    static func markdownSections(_ text: String) -> [DocumentSection] {
        var sections: [DocumentSection] = []
        var heading: String?
        var lines: [Substring] = []
        var inCodeBlock = false

        func flush() {
            let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty { sections.append(.prose(location: heading, text: body)) }
            lines.removeAll()
        }

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("```") { inCodeBlock.toggle() }
            if !inCodeBlock, let title = headingTitle(line) {
                flush()
                heading = title
            }
            lines.append(line)
        }
        flush()
        return sections
    }

    private static func headingTitle(_ line: Substring) -> String? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        let title = line.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }
}

// MARK: - PDF

struct PDFExtractor: DocumentExtractor {
    /// Seiten mit weniger Text gelten als gescannt und laufen durch die Texterkennung.
    static let minimumTextLength = 50
    /// Schutz vor eingescannten Büchern: höchstens so viele OCR-Seiten pro PDF.
    static let maxRecognizedPages = 150

    var recognizeText = true

    func extract(from url: URL) throws -> ExtractedDocument {
        guard let document = PDFDocument(url: url) else { throw ExtractionError.corrupt(String(localized: "PDF could not be opened")) }
        return try Self.extract(document, method: "PDFKit", recognizeText: recognizeText)
    }

    /// Text pro Seite aus der Textebene; Seiten ohne (nennenswerte) Textebene per OCR.
    static func extract(_ document: PDFDocument, method: String, recognizeText: Bool = true) throws -> ExtractedDocument {
        if document.isLocked { throw ExtractionError.passwordProtected }
        var sections: [DocumentSection] = []
        var recognizedPages = 0
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            var text = page.string?.normalizedForIndexing ?? ""

            if recognizeText, text.count < minimumTextLength, recognizedPages < maxRecognizedPages {
                recognizedPages += 1
                let recognized = autoreleasepool {
                    (try? TextRecognizer.recognizeText(in: page))?.normalizedForIndexing ?? ""
                }
                if recognized.count > text.count { text = recognized }
            }

            if !text.isEmpty {
                sections.append(.prose(location: "Seite \(index + 1)", text: text))
            }
        }
        return ExtractedDocument(sections: sections, method: recognizedPages > 0 ? method + " + OCR" : method)
    }
}

// MARK: - Word, RTF, OpenDocument Text

/// Nutzt die Dokument-Importer von AppKit (dieselben wie TextEdit).
struct AttributedStringExtractor: DocumentExtractor {
    let documentType: NSAttributedString.DocumentType

    init?(kind: DocumentKind) {
        switch kind {
        case .docx: documentType = .officeOpenXML
        case .doc: documentType = .docFormat
        case .rtf: documentType = .rtf
        case .odt: documentType = .openDocument
        default: return nil
        }
    }

    func extract(from url: URL) throws -> ExtractedDocument {
        let text: String
        do {
            let attributed = try NSAttributedString(
                url: url,
                options: [.documentType: Self.sniffedType(at: url) ?? documentType],
                documentAttributes: nil
            )
            text = attributed.string.normalizedForIndexing
        } catch {
            throw ExtractionError.corrupt(error.localizedDescription)
        }
        return ExtractedDocument(sections: [.prose(location: nil, text: text)], method: "TextKit")
    }

    /// Erkennt den tatsächlichen Typ am Dateianfang – z. B. RTF-Dateien mit der Endung `.doc`,
    /// die als Word gelesen nur rohen RTF-Quelltext liefern würden.
    static func sniffedType(at url: URL) -> NSAttributedString.DocumentType? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 5), header == Data("{\\rtf".utf8) else { return nil }
        return .rtf
    }
}
