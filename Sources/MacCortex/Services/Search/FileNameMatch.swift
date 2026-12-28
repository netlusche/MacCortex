import Foundation

/// Suche über Dateinamen: Wie gut trifft eine Anfrage den Namen einer Datei?
///
/// Der Dateiname zählt in der Suche als eigene Rangliste neben Bedeutung und Stichwörtern (siehe `SearchService`).
/// Ganz nach oben rückt eine Datei nur bei einer klaren Namenssuche: mindestens zwei Wörter, alle im Namen,
/// und sie decken einen großen Teil des Namens ab („PSM II Cheat Sheet“ → „PSM II Cheat Sheet - 2017er Guide.png“).
/// Bei „Rechnung“ entscheidet dagegen der Inhalt; passende Namen bekommen nur Pluspunkte.
enum FileNameMatch {
    /// Ganz oben höchstens so viele Dateien.
    static let maxPinned = 2
    /// … und nur bei Anfragen mit mindestens so vielen Wörtern …
    static let minimumWordsToPin = 2
    /// … die mindestens diesen Anteil der Wörter im Namen abdecken.
    static let pinCoverage = 0.6
    /// Länge der Rangliste nach Dateinamen.
    static let candidateLimit = 60

    struct Score: Sendable, Equatable {
        /// Suchwörter, die im Namen vorkommen.
        let matchedQueryWords: Int
        let queryWords: Int
        /// Anteil der Wörter im Namen, die ein Suchwort trifft.
        let coverage: Double

        var matchesAll: Bool { matchedQueryWords == queryWords }

        /// Klare Namenssuche: rückt ganz nach oben.
        var isPinned: Bool {
            queryWords >= FileNameMatch.minimumWordsToPin && matchesAll && coverage >= FileNameMatch.pinCoverage - 1e-9
        }
    }

    /// Eine Datei, deren Name zur Anfrage passt.
    struct Hit: Sendable, Equatable {
        let path: String
        let size: Int64
        let mtime: Double
        let status: FileStatus
        let hasChunks: Bool
        let score: Score
    }

    /// Wörter der Anfrage: Groß-/Kleinschreibung und Umlaute egal, ohne Füllwörter, auch kurze wie „II“.
    static func queryWords(_ query: String) -> [String] {
        let words = Self.words(in: query)
        let meaningful = words.filter { !KeywordQuery.stopwords.contains($0) }
        var unique: [String] = []
        for word in (meaningful.isEmpty ? words : meaningful) where !unique.contains(word) { unique.append(word) }
        return unique
    }

    /// Wörter des Dateinamens ohne Endung.
    static func nameWords(_ fileName: String) -> [String] {
        words(in: (fileName as NSString).deletingPathExtension)
    }

    /// Bewertung eines Dateinamens; nil, wenn weniger als die Hälfte der Suchwörter vorkommt.
    static func score(query: [String], fileName: String) -> Score? {
        guard !query.isEmpty else { return nil }
        let name = nameWords(fileName)
        guard !name.isEmpty else { return nil }
        let matchedQuery = query.filter { word in name.contains { matches(word, $0) } }.count
        guard matchedQuery * 2 >= query.count, matchedQuery > 0 else { return nil }
        let coveredName = name.filter { nameWord in query.contains { matches($0, nameWord) } }.count
        return Score(
            matchedQueryWords: matchedQuery, queryWords: query.count,
            coverage: Double(coveredName) / Double(name.count)
        )
    }

    /// Kurze Wörter („II“, „QS“) nur exakt, längere auch als Wortanfang („Sheet“ → „Sheets“).
    static func matches(_ queryWord: String, _ nameWord: String) -> Bool {
        queryWord.count <= 2 ? nameWord == queryWord : nameWord.hasPrefix(queryWord)
    }

    /// Rangliste: alle Suchwörter vor einigen, dann mehr Treffer, dann höhere Abdeckung, dann jüngere Datei.
    static func ranked(_ hits: [Hit], limit: Int = candidateLimit) -> [Hit] {
        Array(hits.sorted { a, b in
            if a.score.matchesAll != b.score.matchesAll { return a.score.matchesAll }
            if a.score.matchedQueryWords != b.score.matchedQueryWords {
                return a.score.matchedQueryWords > b.score.matchedQueryWords
            }
            if abs(a.score.coverage - b.score.coverage) > 1e-9 { return a.score.coverage > b.score.coverage }
            if a.mtime != b.mtime { return a.mtime > b.mtime }
            return a.path < b.path
        }.prefix(limit))
    }

    /// Kleingeschrieben, ohne Akzente (auch bei zerlegten Umlauten aus Netzlaufwerken), an Satzzeichen getrennt.
    private static func words(in text: String) -> [String] {
        text.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "ß", with: "ss")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
}
