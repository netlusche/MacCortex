import AppKit
import ImageIO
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

    /// Bilder, deren längere Kante kleiner ist, enthalten keinen lesbaren Text (Symbole, Platzhalter).
    static let minimumPixelDimension = 120

    /// Erkennt den Text einer Bilddatei (JPEG, PNG, HEIC …). Leer, wenn das Bild zu klein ist.
    static func recognizeText(inImageAt url: URL) throws -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ExtractionError.corrupt(String(localized: "Image could not be opened"))
        }
        return try recognizeText(in: source)
    }

    /// Wie `recognizeText(inImageAt:)`, für ein Bild in einer Datei (z. B. auf einer PowerPoint-Folie).
    static func recognizeText(inImageData data: Data) throws -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw ExtractionError.corrupt(String(localized: "Image could not be opened"))
        }
        return try recognizeText(in: source)
    }

    private static func recognizeText(in source: CGImageSource) throws -> String {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard max(width, height) >= minimumPixelDimension else { return "" }
        // Verkleinert auf höchstens `maxPixelDimension`, in der Ausrichtung aus den Bilddaten (EXIF).
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelDimension),
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ExtractionError.corrupt(String(localized: "Image could not be opened"))
        }
        return try recognizeText(in: image)
    }

    /// Lohnt sich der erkannte Text? Fotos liefern oft nur Schnipsel („IMG“, ein Schild) – die zählen nicht.
    static func isMeaningful(_ text: String) -> Bool {
        let words = text.split { !$0.isLetter }.filter { $0.count >= 3 }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 30 && words.count >= 4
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
