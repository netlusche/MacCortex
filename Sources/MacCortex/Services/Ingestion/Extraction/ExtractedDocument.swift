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
        case .unreadable(let detail): String(localized: "File not readable: \(detail)")
        case .corrupt(let detail): String(localized: "File damaged or unknown format: \(detail)")
        case .passwordProtected: String(localized: "Document is password-protected.")
        case .timeout: String(localized: "Timed out while reading.")
        case .unsupported: String(localized: "File format is not supported.")
        }
    }
}

protocol DocumentExtractor: Sendable {
    func extract(from url: URL) throws -> ExtractedDocument
}

extension String {
    /// Ab dieser Länge gilt eine Zeichenkette ohne Leerraum als Datenmüll (Base64, minifizierter Code, Hashes).
    static let maxUnbrokenTokenLength = 200

    /// Vereinheitlicht Zeilenumbrüche, entfernt Steuer-/Platzhalterzeichen sowie eingebettete Binärdaten.
    var normalizedForIndexing: String {
        var text = removingEmbeddedData
            .replacingOccurrences(of: "\r\n", with: "\n")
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

    /// Ersetzt eingebettete Daten-URLs (z. B. Bilder in Markdown) durch einen Platzhalter
    /// und entfernt sehr lange Zeichenketten ohne Leerraum – beides ist für die Suche wertlos
    /// und würde sonst Tausende sinnlose Chunks erzeugen.
    var removingEmbeddedData: String {
        guard count > Self.maxUnbrokenTokenLength else { return self }
        var text = replacingOccurrences(
            of: #"data:image/[\w.+-]+;base64,[A-Za-z0-9+/=]+"#, with: "[Bild]", options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: #"data:[\w.+-]+/[\w.+-]+;base64,[A-Za-z0-9+/=]+"#, with: "[Daten]", options: .regularExpression
        )
        return text.replacingOccurrences(
            of: "\\S{\(Self.maxUnbrokenTokenLength),}", with: "", options: .regularExpression
        )
    }
}
