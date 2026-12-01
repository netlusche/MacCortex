import AppKit
import PDFKit
import Vision

/// Texterkennung (OCR) mit Apples Vision-Framework – vollständig auf dem Gerät.
enum TextRecognizer {
    /// Bevorzugte Sprachen; Vision erkennt Mischtexte trotzdem.
    static let languages = ["de-DE", "en-US"]
    /// Auflösung beim Rendern einer PDF-Seite.
    static let renderDPI: CGFloat = 200
    /// Obergrenze für die längere Bildkante (Speicher/Tempo bei Großformaten).
    static let maxPixelDimension: CGFloat = 3_000

    /// Rendert eine PDF-Seite und erkennt ihren Text. Zeilen in Lesereihenfolge, getrennt durch Zeilenumbrüche.
    static func recognizeText(in page: PDFPage) throws -> String {
        guard let image = render(page) else { return "" }
        return try recognizeText(in: image)
    }

    static func recognizeText(in image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    /// Seite als Bild – inkl. Seitendrehung, weißer Hintergrund.
    static func render(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        var scale = renderDPI / 72
        let longest = max(bounds.width, bounds.height) * scale
        if longest > maxPixelDimension { scale *= maxPixelDimension / longest }
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        return page.thumbnail(of: size, for: .mediaBox).cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
