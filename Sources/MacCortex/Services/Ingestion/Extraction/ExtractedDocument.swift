import Foundation

/// Strukturierter Text eines Dokuments – Grundlage für das Chunking.
struct ExtractedDocument: Sendable, Equatable {
    var sections: [DocumentSection]
    /// Welcher Weg den Text geliefert hat (für Diagnose/Report).
    var method: String

    var isEmpty: Bool { sections.allSatisfy(\.isEmpty) }
    var characterCount: Int { sections.reduce(0) { $0 + $1.characterCount } }
}

enum DocumentSection: Sendable, Equatable {
    /// Fließtext, optional mit Fundstelle („Seite 3“, Überschrift).
    case prose(location: String?, text: String)
    /// Eine Folie mit Titel, Inhalt und Sprechernotizen.
    case slide(number: Int, title: String?, body: String, notes: String?)
    /// Ein Tabellenblatt; erste Zeile = Kopfzeile.
    case table(sheet: String, rows: [[String]])

    var isEmpty: Bool { characterCount == 0 }

    var characterCount: Int {
        switch self {
        case .prose(_, let text):
            text.trimmingCharacters(in: .whitespacesAndNewlines).count
        case .slide(_, let title, let body, let notes):
            [title, body, notes].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.reduce(0) { $0 + $1.count }
        case .table(_, let rows):
            rows.joined().reduce(0) { $0 + $1.count }
        }
    }
}

enum ExtractionError: LocalizedError, Equatable {
    case unreadable(String)
    case corrupt(String)
    case passwordProtected
    case timeout
    case unsupported

    var errorDescription: String? {
        switch self {
        case .unreadable(let detail): "Datei nicht lesbar: \(detail)"
        case .corrupt(let detail): "Datei beschädigt oder unbekanntes Format: \(detail)"
        case .passwordProtected: "Dokument ist passwortgeschützt."
        case .timeout: "Zeitüberschreitung beim Auslesen."
        case .unsupported: "Dateiformat wird nicht unterstützt."
        }
    }
}

protocol DocumentExtractor: Sendable {
    func extract(from url: URL) throws -> ExtractedDocument
}

extension String {
    /// Vereinheitlicht Zeilenumbrüche und entfernt Steuer-/Platzhalterzeichen.
    var normalizedForIndexing: String {
        var text = replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
            .replacingOccurrences(of: "\u{FFFC}", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{000C}", with: "\n")
        text = text.replacingOccurrences(of: "[ \\t]+\\n", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
