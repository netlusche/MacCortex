import Foundation

/// Übersetzt eine Suchanfrage in einen FTS5-Ausdruck und prüft, wie gut ein Text die Begriffe abdeckt.
struct KeywordQuery: Sendable, Equatable {
    struct Term: Sendable, Equatable {
        enum Kind: Sendable, Equatable {
            /// Einzelnes Wort ab 4 Zeichen – auch als Wortanfang („qualität“ → „Qualitätsmanagement“).
            case prefix
            /// Kurzes Wort oder Zahl – nur exakt.
            case exact
            /// Wortfolge, z. B. aus „RE-2024-0815“ oder einer Anfrage in Anführungszeichen.
            case phrase
        }

        let text: String
        let kind: Kind
    }

    let terms: [Term]

    /// Häufige Füllwörter (Deutsch/Englisch), die für die Stichwortsuche nichts aussagen.
    static let stopwords: Set<String> = [
        "der", "die", "das", "den", "dem", "des", "ein", "eine", "einer", "eines", "einem", "einen",
        "und", "oder", "aber", "nicht", "mit", "von", "vom", "zum", "zur", "beim", "auf", "aus",
        "bei", "fur", "uber", "unter", "nach", "vor", "wie", "was", "wer", "wann", "warum", "wieso",
        "welche", "welcher", "welches", "ist", "sind", "war", "waren", "wird", "werden", "hat", "haben",
        "habe", "hast", "ich", "sie", "wir", "ihr", "mein", "meine", "meinen", "meinem", "dein", "deine",
        "mir", "mich", "dir", "dich", "sich", "auch", "noch", "nur", "schon", "sehr", "mehr", "als",
        "dass", "ob", "gibt", "steht", "stehen", "kann", "konnen", "soll", "sollen", "muss", "uns", "zu",
        "the", "and", "for", "with", "are", "was", "were", "been", "what", "which", "who", "how", "why",
        "when", "where", "this", "that", "these", "those", "its", "your", "our", "from", "not", "does",
        "did", "can", "could", "would", "should", "will", "there", "here", "about", "into", "than",
        "then", "them", "they", "she", "you", "have", "has", "had"
    ]

    init(_ query: String) {
        var terms: [Term] = []

        // 1. Anführungszeichen → exakte Wortfolge
        let quoted = try! NSRegularExpression(pattern: #"[\"„“”]([^\"„“”]+)[\"„“”]"#)
        let nsQuery = query as NSString
        let matches = quoted.matches(in: query, range: NSRange(location: 0, length: nsQuery.length))
        for match in matches {
            let words = Self.words(in: nsQuery.substring(with: match.range(at: 1)))
            if !words.isEmpty { terms.append(Term(text: words.joined(separator: " "), kind: .phrase)) }
        }
        var rest = query as NSString
        for match in matches.reversed() {
            rest = rest.replacingCharacters(in: match.range, with: " ") as NSString
        }

        // 2. Übrige Wörter; zusammengesetzte Kennungen („RE-2024-0815“, „IT-Migration“) als Wortfolge
        for token in (rest as String).split(whereSeparator: \.isWhitespace) {
            let words = Self.words(in: String(token))
            if words.count > 1 {
                terms.append(Term(text: words.joined(separator: " "), kind: .phrase))
            } else if let word = words.first, word.count >= 3, !Self.stopwords.contains(word) {
                let isNumber = word.allSatisfy(\.isNumber)
                terms.append(Term(text: word, kind: (word.count >= 4 && !isNumber) ? .prefix : .exact))
            }
        }

        var seen = Set<String>()
        self.terms = terms.filter { seen.insert($0.text).inserted }
    }

    var isEmpty: Bool { terms.isEmpty }

    /// FTS5-Ausdruck, Begriffe mit ODER verknüpft (BM25 bevorzugt Treffer mit mehr Begriffen).
    var matchExpression: String? {
        guard !terms.isEmpty else { return nil }
        return terms.map { term in
            term.kind == .prefix ? "\"\(term.text)\"*" : "\"\(term.text)\""
        }.joined(separator: " OR ")
    }

    /// Deckt der Text die Anfrage „wörtlich“ ab? Bei bis zu drei Begriffen müssen alle vorkommen,
    /// bei mehr mindestens zwei Drittel. Nur solche Treffer dürfen die Mindestrelevanz unterschreiten.
    func isStrongMatch(_ text: String) -> Bool {
        guard !terms.isEmpty else { return false }
        let haystack = " " + Self.words(in: text).joined(separator: " ") + " "
        let found = terms.filter { term in
            switch term.kind {
            case .prefix: haystack.contains(" " + term.text)
            case .exact, .phrase: haystack.contains(" " + term.text + " ")
            }
        }.count
        return terms.count <= 3 ? found == terms.count : found * 3 >= terms.count * 2
    }

    /// Kleingeschriebene Wörter ohne Umlaut-/Akzentzeichen, getrennt an allem außer Buchstaben/Ziffern.
    static func words(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }
}
