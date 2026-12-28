import Foundation

/// Wählt pro Dokumenttyp den Extraktionsweg und fällt bei Problemen auf Spotlight zurück.
struct DocumentExtraction: Sendable {
    var spotlightTimeout: TimeInterval = 60

    func extract(_ file: ScannedFile) throws -> ExtractedDocument {
        try extract(url: file.url, kind: file.kind, isPackage: file.isPackage)
    }

    func extract(url: URL, kind: DocumentKind, isPackage: Bool = false) throws -> ExtractedDocument {
        switch kind {
        case .plainText:
            return try PlainTextExtractor(isMarkdown: false).extract(from: url)
        case .markdown:
            return try PlainTextExtractor(isMarkdown: true).extract(from: url)
        case .pdf:
            return try PDFExtractor().extract(from: url)
        case .docx, .doc, .rtf, .odt:
            return try withSpotlightFallback(url) {
                try AttributedStringExtractor(kind: kind)!.extract(from: url)
            }
        case .pptx:
            return try withSpotlightFallback(url) { try PowerPointExtractor().extract(from: url) }
        case .xlsx:
            return try withSpotlightFallback(url) { try ExcelExtractor().extract(from: url) }
        case .ods:
            return try withSpotlightFallback(url) { try OpenDocumentSpreadsheetExtractor().extract(from: url) }
        case .pages, .keynote, .numbers:
            return try IWorkExtractor(isPackage: isPackage).extract(from: url)
        case .image:
            return try ImageExtractor().extract(from: url)
        }
    }

    /// Primärer Weg; bei Fehler oder leerem Ergebnis Spotlight. Der ursprüngliche Fehler gewinnt,
    /// wenn auch Spotlight nichts liefert.
    private func withSpotlightFallback(_ url: URL, primary: () throws -> ExtractedDocument) throws -> ExtractedDocument {
        let primaryResult: ExtractedDocument?
        let primaryError: Error?
        do {
            let result = try primary()
            if !result.isEmpty { return result }
            primaryResult = result
            primaryError = nil
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            primaryResult = nil
            primaryError = error
        }

        if let fallback = try? SpotlightExtractor(timeout: spotlightTimeout).extract(from: url), !fallback.isEmpty {
            return fallback
        }
        if let primaryResult { return primaryResult }
        throw primaryError ?? ExtractionError.unsupported
    }
}
