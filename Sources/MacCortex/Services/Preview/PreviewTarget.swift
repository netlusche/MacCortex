import Foundation

/// Was die Vorschau zeigen soll: ein Dokument und die Fundstelle darin.
struct PreviewTarget: Equatable, Sendable {
    let path: String
    /// Fundstelle wie im Index gespeichert, z. B. „Seite 3–4“.
    let location: String?
    /// Text der Fundstelle aus dem Index.
    let passageText: String
    /// Suchbegriffe zum Markieren.
    let terms: [String]

    var url: URL { URL(fileURLWithPath: path) }
    var fileName: String { url.lastPathComponent }
    var folderPath: String { (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
    var kind: DocumentKind? { DocumentKind(url: url) }

    /// Seiten der Fundstelle (1-basiert), falls die Fundstelle Seiten nennt.
    var pages: ClosedRange<Int>? { PassageLocation.pages(in: location) }
}

/// Liest die im Index gespeicherten Fundstellen aus.
///
/// Die Bezeichnungen („Seite“, „Folie“ …) sind Daten aus der Indexierung, keine UI-Texte –
/// sie bleiben auch bei einer übersetzten Oberfläche deutsch.
enum PassageLocation {
    /// „Seite 3“ → 3…3, „Seite 3–4“ → 3…4; alles andere → nil.
    static func pages(in location: String?) -> ClosedRange<Int>? {
        numberedRange(in: location, label: "Seite")
    }

    static func numberedRange(in location: String?, label: String) -> ClosedRange<Int>? {
        guard let location else { return nil }
        let parts = location.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[0] == label else { return nil }
        let numbers = parts[1].split(whereSeparator: { $0 == "–" || $0 == "-" }).map { Int($0) }
        guard (1...2).contains(numbers.count), let start = numbers.first ?? nil, let end = numbers.last ?? nil,
              start >= 1, end >= start
        else { return nil }
        return start...end
    }
}

/// Findet Suchbegriffe in einem Text (ohne Rücksicht auf Groß-/Kleinschreibung und Akzente).
enum TermMatcher {
    static func ranges(of terms: [String], in text: String, limit: Int = 200) -> [NSRange] {
        let string = text as NSString
        let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var result: [NSRange] = []
        for term in terms where !term.isEmpty {
            var searchRange = NSRange(location: 0, length: string.length)
            while result.count < limit {
                let found = string.range(of: term, options: options, range: searchRange)
                guard found.location != NSNotFound else { break }
                result.append(found)
                let next = found.location + max(found.length, 1)
                guard next < string.length else { break }
                searchRange = NSRange(location: next, length: string.length - next)
            }
        }
        return result.sorted { $0.location < $1.location }
    }
}

/// Findet eine Passage aus dem Index im Originaltext des Dokuments.
///
/// Der Indextext ist bereinigt (Leerraum, Zeilenumbrüche, eingebettete Daten) und kann mit einem
/// überlappenden Satzrest beginnen. Deshalb wird über kurze Wortfolgen am Anfang und Ende gesucht –
/// unabhängig von Leerraum und Groß-/Kleinschreibung. Klappt eine Wortfolge nicht, die nächste.
enum PassageFinder {
    static let anchorLength = 8
    static let maxAttempts = 6

    static func range(of passage: String, in text: String) -> NSRange? {
        let words = passage.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty, !text.isEmpty else { return nil }
        let length = min(anchorLength, words.count)
        let starts = Array(stride(from: 0, through: words.count - length, by: length).prefix(maxAttempts))

        let string = text as NSString
        let everything = NSRange(location: 0, length: string.length)
        var startMatch: NSRange?
        for offset in starts {
            if let found = find(words[offset..<(offset + length)], in: text, range: everything) {
                startMatch = found
                break
            }
        }
        guard let startMatch else { return nil }

        // Ende: letzte Wortfolge hinter dem Anfang suchen, notfalls weiter vorn.
        let afterStart = NSRange(location: startMatch.location, length: string.length - startMatch.location)
        for end in starts.map({ words.count - $0 }) where end - length >= 0 {
            if let found = find(words[(end - length)..<end], in: text, range: afterStart), found.upperBound >= startMatch.upperBound {
                return NSRange(location: startMatch.location, length: found.upperBound - startMatch.location)
            }
        }
        return startMatch
    }

    private static func find(_ words: ArraySlice<String>, in text: String, range: NSRange) -> NSRange? {
        let pattern = words.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "\\s+")
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        return regex.firstMatch(in: text, options: [], range: range)?.range
    }
}
