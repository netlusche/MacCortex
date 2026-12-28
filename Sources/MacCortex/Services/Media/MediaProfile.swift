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

    // MARK: Fassungen

    /// Fundorte zu Fassungen bündeln: CDs bzw. Teile derselben Mediathek gehören zusammen, alles andere
    /// ist eine eigene Fassung. Mehrere Fassungen in einer Mediathek bekommen einen unterscheidenden Zusatz.
    static func versions(_ locations: [MediaLocationRecord], kind: MediaItemKind) -> [MediaVersion] {
        var groups: [String: [MediaLocationRecord]] = [:]
        var order: [String] = []
        for location in locations.sorted(by: stableOrder) {
            let key: String
            if location.part != nil {
                // Alle CDs eines Albums bzw. Teile derselben Filmfassung (z. B. „Extended“) in einer Mediathek.
                let edition = kind == .film ? MediaNaming.filmEdition(baseName(location)).map(MediaNaming.normalized) ?? "" : ""
                key = "\(location.libraryID)|parts|\(edition)"
            } else {
                key = "\(location.libraryID)|\(location.path)"
            }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(location)
        }
        var versions = order.compactMap { key -> MediaVersion? in
            guard let parts = groups[key], !parts.isEmpty else { return nil }
            return MediaVersion(parts: parts.sorted { ($0.part ?? 0, $0.path) < ($1.part ?? 0, $1.path) })
        }
        let perLibrary = Dictionary(grouping: versions.indices, by: { versions[$0].libraryID })
        for (_, indices) in perLibrary where indices.count > 1 {
            for index in indices { versions[index].edition = editionLabel(versions[index], kind: kind) }
        }
        return versions
    }

    /// Bevorzugte Fassung zuerst (siehe `ordered`), sonst feste Reihenfolge.
    static func orderedVersions(
        _ locations: [MediaLocationRecord], kind: MediaItemKind, preference: FilmVersionPreference
    ) -> [MediaVersion] {
        versions(locations, kind: kind).sorted { lhs, rhs in
            let left = rank(lhs.primary, kind: kind, preference: preference)
            let right = rank(rhs.primary, kind: kind, preference: preference)
            if left != right { return left < right }
            return stableOrder(lhs.primary, rhs.primary)
        }
    }

    /// „Extended“, „Kinofassung“ – sonst das Format („AVI“) bzw. der Ordnername.
    private static func editionLabel(_ version: MediaVersion, kind: MediaItemKind) -> String? {
        let name = baseName(version.primary)
        if kind == .film, let edition = MediaNaming.filmEdition(name) { return edition }
        return kind == .film ? version.format ?? name : name
    }

    /// Datei- bzw. Ordnername ohne Endung.
    private static func baseName(_ location: MediaLocationRecord) -> String {
        let name = (location.path as NSString).lastPathComponent
        return location.isFile ? (name as NSString).deletingPathExtension : name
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

    /// Angaben aus der bevorzugten Fassung; die Dauer mehrteiliger Filme ist die Summe der Teile.
    /// Mit TMDb-Angaben: Titel in der Sprache der App, Jahr, Genres und – falls unbekannt – Laufzeit von dort.
    static func summary(ofVersions versions: [MediaVersion], film: TMDbMovie? = nil) -> Summary? {
        guard var summary = summary(of: versions.map(\.primary)) else { return nil }
        if let film {
            summary.title = displayTitle(film)
            summary.year = film.year ?? summary.year
            if !film.genres.isEmpty { summary.genre = film.localizedGenres().joined(separator: ", ") }
            summary.duration = versions.lazy.compactMap(\.duration).first ?? film.runtime.map { Double($0 * 60) }
            return summary
        }
        summary.duration = versions.lazy.compactMap(\.duration).first ?? summary.duration
        // Mehrere CDs: „Heavy Metal Thunder (1)“ aus den Tags der ersten CD → „Heavy Metal Thunder“.
        if versions.first?.isMultiPart == true {
            let base = MediaNaming.albumPart(summary.title).base
            if !base.isEmpty { summary.title = base }
        }
        return summary
    }

    // MARK: Text

    /// Titel eines TMDb-Films in der Sprache der App.
    static func displayTitle(_ film: TMDbMovie) -> String {
        AppLanguage.running == "de" ? film.title : (film.englishTitle ?? film.title)
    }

    /// Abschnitte des Steckbriefs. Alben: verlustfrei zuerst; Filme: Fassungen in fester Reihenfolge.
    static func chunks(kind: MediaItemKind, locations: [MediaLocationRecord], film: TMDbMovie? = nil) -> [TextChunk] {
        switch kind {
        case .album:
            let ordered = orderedVersions(locations, kind: .album, preference: .original)
            guard let preferred = ordered.first, let summary = summary(ofVersions: ordered) else { return [] }
            return albumChunks(summary, preferred: preferred, ordered: ordered)
        case .film:
            let ordered = versions(locations, kind: .film)
            guard let preferred = ordered.first, let summary = summary(ofVersions: ordered, film: film) else { return [] }
            return [TextChunk(location: nil, text: filmText(summary, preferred: preferred.primary, ordered: ordered, film: film))]
        }
    }

    /// „2 CDs“ bzw. „2 Teile“.
    static func partCount(_ version: MediaVersion, kind: MediaItemKind) -> String? {
        guard version.isMultiPart else { return nil }
        return kind == .album
            ? String(localized: "\(version.parts.count) CDs")
            : String(localized: "\(version.parts.count) parts")
    }

    private static func albumChunks(_ summary: Summary, preferred: MediaVersion, ordered: [MediaVersion]) -> [TextChunk] {
        let header = join([
            String(localized: "Album"), summary.artist, summary.title, summary.year.map(String.init), summary.genre
        ])
        let locations = String(localized: "Locations:") + " " + ordered.map { version in
            let facts = [version.format, partCount(version, kind: .album)].compactMap { $0 }
            return facts.isEmpty ? version.label : "\(version.label) (\(facts.joined(separator: ", ")))"
        }.joined(separator: " · ")
        // Bei mehreren CDs steht vor dem ersten Titel jeder CD „CD n:“.
        var lastDisc: Int?
        let tracks = preferred.tracks.enumerated().map { index, track -> String in
            var text = "\(track.number ?? index + 1). \(track.title)"
            if preferred.isMultiPart, let disc = track.disc, disc != lastDisc {
                text = "CD \(disc): " + text
                lastDisc = disc
            }
            return text
        }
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

    private static func filmText(
        _ summary: Summary, preferred: MediaLocationRecord, ordered: [MediaVersion], film: TMDbMovie? = nil
    ) -> String {
        var lines = [join([String(localized: "Film"), summary.title, summary.year.map(String.init), summary.genre])]
        if let film {
            // Beide Titel und die Namen aus den Dateien – damit „Zurück in die Zukunft“ wie „Back to the Future“ findet.
            var titles: [String] = []
            if film.originalTitle != summary.title {
                let language = film.originalLanguage.flatMap(languageName).map { " (\($0))" } ?? ""
                lines.append(String(localized: "Original title:") + " " + film.originalTitle + language)
                titles.append(film.originalTitle)
            }
            for title in [film.title, film.englishTitle].compactMap({ $0 }) where title != summary.title && !titles.contains(title) {
                titles.append(title)
            }
            let fileTitles = ordered.map(\.primary.title).filter { title in
                MediaNaming.normalized(title) != MediaNaming.normalized(summary.title)
                    && !titles.contains { MediaNaming.normalized($0) == MediaNaming.normalized(title) }
            }
            let alsoKnown = Array(Set(titles.dropFirst(film.originalTitle != summary.title ? 1 : 0) + fileTitles)).sorted()
            if !alsoKnown.isEmpty { lines.append(String(localized: "Also known as:") + " " + alsoKnown.joined(separator: " · ")) }
            if let director = film.director { lines.append(String(localized: "Directed by:") + " " + director) }
            if !film.cast.isEmpty { lines.append(String(localized: "Starring:") + " " + film.cast.joined(separator: ", ")) }
        }
        let details = join([
            summary.duration.map(durationText),
            preferred.width.flatMap { width in preferred.height.map { "\(width)×\($0)" } },
            film?.rating.map { String(localized: "Rating") + " " + $0.formatted(.number.precision(.fractionLength(1))) }
        ])
        if !details.isEmpty { lines.append(details) }
        if let overview = film?.localizedOverview() {
            lines.append(String(localized: "Plot:") + " " + String(overview.prefix(900)))
        }
        lines.append(String(localized: "Versions:") + " " + ordered.map { version in
            var facts = [version.format].compactMap { $0 }
            if version.isOriginalVersion { facts.append(String(localized: "Original Version")) }
            let audio = version.effectiveAudioLanguages.compactMap(languageName)
            if !audio.isEmpty { facts.append(String(localized: "Audio:") + " " + audio.joined(separator: ", ")) }
            let subtitles = version.subtitleLanguages.compactMap(languageName)
            if !subtitles.isEmpty {
                facts.append(String(localized: "Subtitles:") + " " + subtitles.joined(separator: ", "))
            } else if version.hasSubtitles {
                facts.append(String(localized: "Subtitles"))
            }
            let parts = version.isMultiPart ? version.parts.count : version.primary.tracks.count
            if parts > 1 { facts.append(String(localized: "\(parts) parts")) }
            return facts.isEmpty ? version.label : "\(version.label) (\(facts.joined(separator: "; ")))"
        }.joined(separator: " · "))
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
