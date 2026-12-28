import Foundation

/// Bilddateien: der erkannte Text als ein Abschnitt – oder nichts, wenn das Bild keinen brauchbaren Text
/// enthält (die meisten Fotos). Dann bleibt die Datei über ihren Namen auffindbar.
struct ImageExtractor: DocumentExtractor {
    func extract(from url: URL) throws -> ExtractedDocument {
        let text = try autoreleasepool { try TextRecognizer.recognizeText(inImageAt: url) }.normalizedForIndexing
        guard TextRecognizer.isMeaningful(text) else { return ExtractedDocument(sections: [], method: "Vision-OCR") }
        return ExtractedDocument(sections: [.prose(location: nil, text: text)], method: "Vision-OCR")
    }
}
