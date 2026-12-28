import CryptoKit
import Foundation

/// Versionsstand der Verarbeitung (Extraktion + Chunking) je Dateiformat.
///
/// Wird eine Version erhöht, verarbeitet der nächste Sync alle Dateien dieses Formats neu –
/// neu eingebettet wird aber nur, wenn sich der extrahierte Inhalt tatsächlich ändert.
///
/// Änderungsprotokoll
/// - Chunking 1 / Extraktion 1: Ausgangsstand (inkl. Entfernen eingebetteter Daten und RTF-Erkennung).
/// - PDF 2: Texterkennung (OCR, Vision) für Seiten ohne Textebene.
/// - PowerPoint 2: Texterkennung für Bilder auf Folien ohne nennenswerten eigenen Text.
/// - Bild 2: Bilddateien werden per Texterkennung gelesen (vorher nur über den Dateinamen auffindbar).
enum ProcessingVersion {
    /// Gilt für alle Formate. Eine Änderung erzwingt praktisch eine vollständige Neueinbettung –
    /// nur nach Absprache erhöhen.
    static let chunking = 1

    /// Extraktion je Format; nicht aufgeführte Formate haben Version 1.
    static let extraction: [DocumentKind: Int] = [
        .pdf: 2,
        .pptx: 2,
        .image: 2
    ]

    /// Stand, mit dem bestehende Einträge vor Einführung der Versionierung verarbeitet wurden.
    static let initial = 101

    static func current(for kind: DocumentKind) -> Int {
        chunking * 100 + (extraction[kind] ?? 1)
    }

    /// Prüfwert des extrahierten Inhalts (Fundstellen + Texte in Reihenfolge).
    static func contentHash<S: Sequence>(of chunks: S) -> String where S.Element == (location: String?, text: String) {
        var hasher = SHA256()
        for chunk in chunks {
            hasher.update(data: Data((chunk.location ?? "").utf8))
            hasher.update(data: Data([0x1F]))
            hasher.update(data: Data(chunk.text.utf8))
            hasher.update(data: Data([0x1E]))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func contentHash(of chunks: [TextChunk]) -> String {
        contentHash(of: chunks.map { (location: $0.location, text: $0.text) })
    }
}
