import Foundation

/// Vorauswahl aus dem Index für Titel-Treffer: ein Eintrag oder ein Titel seiner Titelliste.
struct MediaTitleCandidate: Sendable, Equatable {
    var itemID: Int64
    var title: String
    var artist: String?
    var year: Int?
    /// Gesetzt, wenn der Kandidat über einen Liedtitel gefunden wurde.
    var trackTitle: String?
}

/// Ein Medien-Treffer in Suche und Vorschau: der Eintrag mit seinen Fassungen (bevorzugte zuerst).
struct MediaHit: Sendable, Equatable {
    var details: MediaItemDetails
    /// Fassungen, bevorzugte zuerst (Einstellung „Bevorzugte Filmfassung“, bei Musik verlustfrei zuerst).
    var versions: [MediaVersion]
    var summary: MediaProfile.Summary
    /// Liedtitel, auf den die Suche passt (nicht Titel oder Künstler selbst).
    var matchedTrack: MediaTrack?
    /// Die Suche passt genau auf Titel, Künstler oder einen Liedtitel – steht deshalb oben.
    var isTitleMatch = false
    /// Fundorte, deren Dateien gerade erreichbar sind.
    var availableLocationIDs: Set<Int64> = []

    var kind: MediaItemKind { details.kind }
    var preferred: MediaVersion? { versions.first }

    /// Sind alle Teile dieser Fassung erreichbar?
    func isAvailable(_ version: MediaVersion) -> Bool {
        version.parts.allSatisfy { availableLocationIDs.contains($0.id) }
    }

    /// Die bevorzugte erreichbare Fassung – zum Abspielen.
    var playableVersion: MediaVersion? { versions.first(where: isAvailable) }

    /// Titel des Albums (aller CDs) bzw. Teile des Films aus der bevorzugten Fassung.
    var tracks: [MediaTrack] { preferred?.tracks ?? [] }
}

/// Erkennt, ob eine Suche genau einen Titel, Künstler oder Liedtitel meint.
enum MediaTitleMatch {
    /// Höchstens so viele Titel-Treffer stehen oben.
    static let maxPinned = 5

    /// Wort für die grobe Vorauswahl im Index: das längste Wort der Suche (mindestens 2 Zeichen).
    static func prefilterTerm(_ query: String) -> String? {
        query.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 }
            .max { $0.count < $1.count }
    }

    /// Genau passende Einträge, beste zuerst: Titel, dann Künstler (bzw. „Künstler Titel“), dann Liedtitel.
    /// - Returns: Eintrag und – bei einem Liedtitel – dessen Titel.
    static func matches(query: String, candidates: [MediaTitleCandidate]) -> [(itemID: Int64, track: String?)] {
        let wanted = MediaNaming.normalized(query)
        guard !wanted.isEmpty else { return [] }
        var titleMatches: [MediaTitleCandidate] = []
        var artistMatches: [MediaTitleCandidate] = []
        var trackMatches: [MediaTitleCandidate] = []
        for candidate in candidates {
            if let track = candidate.trackTitle {
                if isSameTitle(track, wanted) { trackMatches.append(candidate) }
                continue
            }
            let title = MediaNaming.normalized(candidate.title)
            let artist = candidate.artist.map(MediaNaming.normalized) ?? ""
            if title == wanted || (!artist.isEmpty && (wanted == "\(artist) \(title)" || wanted == "\(title) \(artist)")) {
                titleMatches.append(candidate)
            } else if !artist.isEmpty, artist == wanted {
                artistMatches.append(candidate)
            }
        }
        // Künstler: chronologisch, damit die Auswahl nachvollziehbar ist.
        artistMatches.sort { ($0.year ?? Int.max, $0.title) < ($1.year ?? Int.max, $1.title) }

        var seen = Set<Int64>()
        var result: [(itemID: Int64, track: String?)] = []
        for candidate in titleMatches + artistMatches + trackMatches where seen.insert(candidate.itemID).inserted {
            result.append((candidate.itemID, candidate.trackTitle))
        }
        return result
    }

    /// „Enjoy The Silence“ passt auf „Enjoy the Silence“, „Enjoy the Silence (Remastered)“ und
    /// „Enjoy the Silence - Live“ – nicht aber auf „Enjoy the Silence Again“ oder „Milk And Honey“ bei „Milk“.
    static func isSameTitle(_ title: String, _ normalizedQuery: String) -> Bool {
        if MediaNaming.normalized(title) == normalizedQuery { return true }
        // Zusatz in Klammern bzw. nach „ - “ weglassen.
        let core = title
            .replacing(/\s*[\(\[].*$/, with: "")
            .replacing(/\s+[-–]\s+.*$/, with: "")
        return !core.isEmpty && MediaNaming.normalized(core) == normalizedQuery
    }

    /// Gibt es eine Fassung in dieser Sprache (bei „original“: eine Originalfassung)?
    static func hasVersion(_ locations: [MediaLocationRecord], in language: FilmVersionPreference) -> Bool {
        guard let code = language.languageCode else { return locations.contains(where: \.isOriginalVersion) }
        return locations.contains { $0.effectiveAudioLanguages.contains(code) }
    }

    /// Der Liedtitel, auf den die Suche passt – nur wenn sie nicht schon Titel oder Künstler trifft.
    /// Ein Lied, das genau so heißt wie die Suche, wird immer gezeigt – auch auf dem gleichnamigen Album.
    static func matchedTrack(query: String, summary: MediaProfile.Summary, tracks: [MediaTrack]) -> MediaTrack? {
        let normalizedQuery = MediaNaming.normalized(query)
        let words = normalizedQuery.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return nil }
        if let exact = tracks.first(where: { isSameTitle($0.title, normalizedQuery) }) { return exact }
        let heading = MediaNaming.normalized([summary.artist, summary.title].compactMap { $0 }.joined(separator: " "))
        if words.allSatisfy({ heading.contains($0) }) { return nil }
        return tracks.first { track in
            let title = MediaNaming.normalized(track.title)
            return words.allSatisfy { title.contains($0) }
        }
    }
}

/// Sprachwörter in der Suche („Control deutsch“, „Alien original“): bevorzugte Filmfassung nur für diese
/// Suche. Für Titel-Treffer und Liedtitel wird das Wort herausgenommen.
enum MediaQueryLanguage {
    static let words: [String: FilmVersionPreference] = [
        "deutsch": .german, "deutsche": .german, "deutschen": .german, "deutscher": .german, "german": .german,
        "englisch": .english, "englische": .english, "englischen": .english, "englischer": .english, "english": .english,
        "original": .original, "originalfassung": .original, "originalversion": .original, "ov": .original, "omu": .original
    ]

    /// - Returns: die Suche ohne Sprachwörter und die gewünschte Fassung. Besteht die Suche nur aus
    ///   Sprachwörtern, bleibt sie, wie sie ist (dann ist das Wort selbst gemeint).
    static func extract(_ query: String) -> (remaining: String, preference: FilmVersionPreference?) {
        var preference: FilmVersionPreference?
        var kept: [Substring] = []
        for token in query.split(whereSeparator: \.isWhitespace) {
            let word = token.lowercased().trimmingCharacters(in: .punctuationCharacters)
            if let match = words[word] {
                preference = match
            } else {
                kept.append(token)
            }
        }
        guard preference != nil, !kept.isEmpty else { return (query, nil) }
        return (kept.joined(separator: " "), preference)
    }
}
