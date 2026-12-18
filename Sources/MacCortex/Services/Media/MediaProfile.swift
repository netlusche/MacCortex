import Foundation

/// Der „Steckbrief“ eines Albums oder Films: der Text, über den Suche, Chat und „Ähnliche Dokumente“
/// den Eintrag finden – z. B. „Album · A Flock of Seagulls · Listen · 1983 · Synthpop/New Wave“
/// samt Titelliste und Fundorten.
enum MediaProfile {
    /// Wird erhöht, wenn sich der Aufbau des Steckbriefs ändert.
    static let version = 1
    /// Höchstlänge eines Abschnitts – lange Titellisten werden auf mehrere Abschnitte verteilt.
    static let maxChunkLength = 1_500

    // MARK: Reihenfolge der Fundorte

    /// Bevorzugter Fundort zuerst: Musik verlustfrei vor komprimiert; Filme nach der Einstellung
    /// „Bevorzugte Filmfassung“ (Tonspur in dieser Sprache zuerst; „Original“: Reihenfolge der Mediatheken).
    /// Danach in der Reihenfolge der Mediatheken. Bestimmt Anzeige, Abspielen und den Pfad des Steckbriefs.
    static func ordered(
        _ locations: [MediaLocationRecord], kind: MediaItemKind, preference: FilmVersionPreference
    ) -> [MediaLocationRecord] {
        locations.sorted { lhs, rhs in
            let left = rank(lhs, kind: kind, preference: preference)
            let right = rank(rhs, kind: kind, preference: preference)
            if left != right { return left < right }
            return stableOrder(lhs, rhs)
        }
    }

    /// Feste Reihenfolge (Mediathek, Pfad) – für den Text des Steckbriefs, damit eine andere Einstellung
    /// kein neues Einbetten auslöst.
    static func stableOrder(_ lhs: MediaLocationRecord, _ rhs: MediaLocationRecord) -> Bool {
        lhs.libraryID != rhs.libraryID ? lhs.libraryID < rhs.libraryID : lhs.path < rhs.path
    }

    private static func rank(_ location: MediaLocationRecord, kind: MediaItemKind, preference: FilmVersionPreference) -> Int {
        switch kind {
        case .album:
            return location.isLossless ? 0 : 1
        case .film:
            // „Originalfassung“: Fassungen aus Mediatheken mit Originalfassungen zuerst.
            guard let code = preference.languageCode else { return location.isOriginalVersion ? 0 : 1 }
            let languages = location.effectiveAudioLanguages
            return languages.contains(code) ? 0 : (languages.isEmpty ? 1 : 2)
        }
    }

    // MARK: Angaben

    /// Die Angaben eines Eintrags: aus dem bevorzugten Fundort, Lücken aus den übrigen.
    struct Summary: Sendable, Equatable {
        var title: String
        var artist: String?
        var year: Int?
        var genre: String?
        var duration: Double?
    }

    static func summary(of ordered: [MediaLocationRecord]) -> Summary? {
        guard let first = ordered.first else { return nil }
        return Summary(
            title: first.title,
            artist: first.artist ?? ordered.lazy.compactMap(\.artist).first,
            year: first.year ?? ordered.lazy.compactMap(\.year).first,
            genre: first.genre ?? ordered.lazy.compactMap(\.genre).first,
            duration: first.duration ?? ordered.lazy.compactMap(\.duration).first
        )
    }

    // MARK: Text

    /// Abschnitte des Steckbriefs. Alben: verlustfrei zuerst; Filme: Fassungen in fester Reihenfolge.
    static func chunks(kind: MediaItemKind, locations: [MediaLocationRecord]) -> [TextChunk] {
        switch kind {
        case .album:
            let ordered = ordered(locations, kind: .album, preference: .original)
            guard let preferred = ordered.first, let summary = summary(of: ordered) else { return [] }
            return albumChunks(summary, preferred: preferred, ordered: ordered)
        case .film:
            let ordered = locations.sorted(by: stableOrder)
            guard let preferred = ordered.first, let summary = summary(of: ordered) else { return [] }
            return [TextChunk(location: nil, text: filmText(summary, preferred: preferred, ordered: ordered))]
        }
    }

    private static func albumChunks(_ summary: Summary, preferred: MediaLocationRecord, ordered: [MediaLocationRecord]) -> [TextChunk] {
        let header = join([
            String(localized: "Album"), summary.artist, summary.title, summary.year.map(String.init), summary.genre
        ])
        let locations = String(localized: "Locations:") + " " + ordered.map { location in
            location.format.map { "\(location.libraryName) (\($0))" } ?? location.libraryName
        }.joined(separator: " · ")
        let tracks = preferred.tracks.enumerated().map { index, track in "\(track.number ?? index + 1). \(track.title)" }
        let trackHeader = String(localized: "\(tracks.count) tracks:")

        // Titel auf Abschnitte verteilen; jeder Abschnitt beginnt mit der Kopfzeile.
        var chunks: [TextChunk] = []
        var lines = [header, locations]
        var current = trackHeader
        for track in tracks {
            let addition = (current == trackHeader ? " " : " · ") + track
            if (lines + [current]).joined(separator: "\n").count + addition.count > maxChunkLength, current != trackHeader {
                chunks.append(TextChunk(location: nil, text: (lines + [current]).joined(separator: "\n")))
                lines = [header]
                current = trackHeader + " " + track
            } else {
                current += addition
            }
        }
        chunks.append(TextChunk(location: nil, text: (lines + [current]).joined(separator: "\n")))
        return chunks
    }

    private static func filmText(_ summary: Summary, preferred: MediaLocationRecord, ordered: [MediaLocationRecord]) -> String {
        var lines = [join([String(localized: "Film"), summary.title, summary.year.map(String.init), summary.genre])]
        let details = join([
            summary.duration.map(durationText),
            preferred.width.flatMap { width in preferred.height.map { "\(width)×\($0)" } }
        ])
        if !details.isEmpty { lines.append(details) }
        lines.append(String(localized: "Versions:") + " " + ordered.map { location in
            var facts = [location.format].compactMap { $0 }
            if location.isOriginalVersion { facts.append(String(localized: "Original Version")) }
            let audio = location.effectiveAudioLanguages.compactMap(languageName)
            if !audio.isEmpty { facts.append(String(localized: "Audio:") + " " + audio.joined(separator: ", ")) }
            let subtitles = location.subtitleLanguages.compactMap(languageName)
            if !subtitles.isEmpty {
                facts.append(String(localized: "Subtitles:") + " " + subtitles.joined(separator: ", "))
            } else if !location.subtitles.isEmpty {
                facts.append(String(localized: "Subtitles"))
            }
            return facts.isEmpty ? location.libraryName : "\(location.libraryName) (\(facts.joined(separator: "; ")))"
        }.joined(separator: " · "))
        if preferred.tracks.count > 1 {
            lines.append(String(localized: "\(preferred.tracks.count) parts"))
        }
        return lines.joined(separator: "\n")
    }

    static func durationText(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    static func languageName(_ code: String) -> String? {
        Locale.current.localizedString(forLanguageCode: code)
    }

    private static func join(_ parts: [String?]) -> String {
        parts.compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
