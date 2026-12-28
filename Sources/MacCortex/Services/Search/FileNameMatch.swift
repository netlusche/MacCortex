import Foundation

/// Suche über Dateinamen: Wie gut trifft eine Anfrage den Namen einer Datei?
///
/// Der Dateiname zählt in der Suche als eigene Rangliste neben Bedeutung und Stichwörtern (siehe `SearchService`).
/// Ganz nach oben rückt eine Datei nur bei einer klaren Namenssuche: mindestens zwei Wörter, alle im Namen,
/// und sie decken einen großen Teil des Namens ab („PSM II Cheat Sheet“ → „PSM II Cheat Sheet - 2017er Guide.png“).
/// Bei „Rechnung“ entscheidet dagegen der Inhalt; passende Namen bekommen nur Pluspunkte.
///
/// Tippfehler („Sheat“, „Rechnug“) werden toleriert – aber nur bei Suchwörtern, die in keinem Dateinamen
/// vorkommen. Ein richtig geschriebenes Wort bleibt exakt: „Vertrag“ findet nicht „Vortrag“.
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
        /// Davon nur mit Tippfehler-Toleranz gefunden – genaue Treffer stehen davor.
        var fuzzyQueryWords = 0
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

    /// Bewertung eines Dateinamens; nil, wenn weniger als die Hälfte der Suchwörter vorkommt
    /// (mit `requiringHalf: false` genügt ein Wort). `tolerant`: Suchwörter, bei denen Tippfehler zählen.
    static func score(query: [String], fileName: String, tolerant: Set<String> = [], requiringHalf: Bool = true) -> Score? {
        score(query: query, nameWords: nameWords(fileName), tolerant: tolerant, requiringHalf: requiringHalf)
    }

    /// Wie `score(query:fileName:tolerant:)`, mit schon zerlegtem Namen (`nameWords`).
    static func score(
        query: [String], nameWords name: [String], tolerant: Set<String> = [], requiringHalf: Bool = true
    ) -> Score? {
        guard !query.isEmpty, !name.isEmpty else { return nil }
        func hits(_ word: String, _ nameWord: String) -> Bool {
            matches(word, nameWord) || (tolerant.contains(word) && matchesWithTypo(word, nameWord))
        }
        let exact = query.filter { word in name.contains { matches(word, $0) } }
        let fuzzy = query.filter { word in !exact.contains(word) && tolerant.contains(word) && name.contains { hits(word, $0) } }
        let matchedQuery = exact.count + fuzzy.count
        guard matchedQuery > 0, !requiringHalf || matchedQuery * 2 >= query.count else { return nil }
        let coveredName = name.filter { nameWord in query.contains { hits($0, nameWord) } }.count
        return Score(
            matchedQueryWords: matchedQuery, queryWords: query.count, fuzzyQueryWords: fuzzy.count,
            coverage: Double(coveredName) / Double(name.count)
        )
    }

    // MARK: Chat

    /// Wörter, die in Chatfragen fast immer vorkommen und über eine Datei nichts sagen („Wo liegt …“, „Ich suche …“).
    static let chatFillers: Set<String> = [
        "wo", "liegt", "liegen", "suche", "suchen", "finde", "finden", "findest", "etwas", "irgendwo", "bitte", "gerne",
        "dokument", "dokumente", "dokumenten", "datei", "dateien", "ordner", "buch", "bucher", "ebook", "ueberall", "uberall",
        "alle", "alles", "mir", "zeig", "zeige", "gib", "where", "find", "file", "files", "document", "documents", "book",
        "folder", "show", "look", "looking", "something", "everywhere", "please", "all",
        // Kurze Funktionswörter, die die allgemeinen Füllwörter nicht abdecken.
        "in", "im", "an", "am", "es", "da", "so", "ob", "on", "my", "me", "is", "of", "to", "a", "i"
    ]

    /// Inhaltswörter einer Chatfrage – ohne Füllwörter.
    static func chatQueryWords(_ question: String) -> [String] {
        queryWords(question).filter { !chatFillers.contains($0) }
    }

    /// Passt der Name klar zur Chatfrage? Mindestens zwei Inhaltswörter und mindestens zwei Drittel der Frage.
    /// Allgemeine Fragen („Was steht im Mietvertrag?“) und nur halb passende Namen holen so keine Dateien herein.
    static func isChatMatch(_ score: Score) -> Bool {
        score.matchedQueryWords >= 2 && score.matchedQueryWords * 3 >= score.queryWords * 2
    }

    /// Suchwörter, die in keinem der Wörter vorkommen – weder genau noch als Wortanfang. Nur bei ihnen
    /// zählen Tippfehler.
    static func unknownWords(_ query: [String], vocabulary: Set<String>) -> Set<String> {
        Set(query.filter { word in
            allowedErrors(word) > 0 && !vocabulary.contains(word) && !vocabulary.contains { $0.hasPrefix(word) }
        })
    }

    /// Erlaubte Tippfehler: ab 5 Buchstaben einer, ab 9 zwei; Zahlen und kürzere Wörter nur genau.
    static func allowedErrors(_ word: String) -> Int {
        if word.allSatisfy(\.isNumber) || word.count < 5 { return 0 }
        return word.count < 9 ? 1 : 2
    }

    /// Gleicher erster Buchstabe und höchstens `allowedErrors` Fehler – gegen das ganze Wort oder seinen Anfang
    /// gleicher Länge (zusammengesetzte Wörter: „Versicherrung“ → „Versicherungsschein“).
    static func matchesWithTypo(_ queryWord: String, _ nameWord: String) -> Bool {
        let limit = allowedErrors(queryWord)
        guard limit > 0, queryWord.first == nameWord.first, !nameWord.allSatisfy(\.isNumber) else { return false }
        let query = Array(queryWord), name = Array(nameWord)
        if editDistance(query, name, limit: limit) <= limit { return true }
        return name.count > query.count && editDistance(query, Array(name.prefix(query.count)), limit: limit) <= limit
    }

    /// Abstand nach Damerau-Levenshtein (vertauschte Nachbarn zählen als ein Fehler); bricht ab, sobald `limit`
    /// sicher überschritten ist, und liefert dann `limit + 1`.
    static func editDistance(_ a: [Character], _ b: [Character], limit: Int) -> Int {
        guard abs(a.count - b.count) <= limit else { return limit + 1 }
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var previous2 = [Int](repeating: 0, count: b.count + 1)
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            var rowMinimum = current[0]
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var value = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { value = min(value, previous2[j - 2] + 1) }
                current[j] = value
                rowMinimum = min(rowMinimum, value)
            }
            if rowMinimum > limit { return limit + 1 }
            (previous2, previous, current) = (previous, current, previous2)
        }
        return previous[b.count]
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
            if a.score.fuzzyQueryWords != b.score.fuzzyQueryWords { return a.score.fuzzyQueryWords < b.score.fuzzyQueryWords }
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
