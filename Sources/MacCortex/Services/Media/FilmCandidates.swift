import Foundation

/// Ein Film der Sammlung, wie ihn Filmfragen im Chat brauchen – mit den Angaben von TMDb, falls zugeordnet.
struct ChatFilm: Sendable, Equatable {
    var itemID: Int64
    var title: String
    var year: Int?
    /// Pfad des Steckbriefs (Quelle im Chat).
    var path: String
    /// Poster-Datei (nil = keines).
    var artworkFile: String?
    /// Von TMDb – nil, wenn der Film nicht zugeordnet ist.
    var tmdb: TMDbMovie?

    var genres: [String] { tmdb?.genres ?? [] }
    var director: String? { tmdb?.director }
    var cast: [String] { tmdb?.cast ?? [] }
    var rating: Double? { tmdb?.rating }

    /// „Krieg der Sterne (1977)“.
    var titleLine: String {
        let name = tmdb?.title.isEmpty == false ? tmdb!.title : title
        return year.map { "\(name) (\($0))" } ?? name
    }

    /// „Krieg der Sterne (1977) · engl. Star Wars · Science Fiction, Abenteuer · Regie: George Lucas ·
    /// mit Mark Hamill, Harrison Ford, Carrie Fisher · 2 h 1 min · Bewertung 8.2“ – eine Zeile der Liste für das Modell.
    var line: String { line(compact: false) }

    /// `compact`: für lange Listen (Bestand) ohne englischen Titel, Besetzung und Laufzeit.
    func line(compact: Bool) -> String {
        var parts = [titleLine]
        if !compact, let english = tmdb?.englishTitle, !english.isEmpty,
           MusicQuestion.transliterated(english) != MusicQuestion.transliterated(tmdb?.title ?? title) {
            parts.append("engl. " + english)
        }
        if !genres.isEmpty { parts.append(genres.joined(separator: ", ")) }
        if let director { parts.append("Regie: " + director) }
        if !compact, !cast.isEmpty { parts.append("mit " + cast.prefix(FilmCandidates.castInLine).joined(separator: ", ")) }
        if !compact, let minutes = tmdb?.runtime, minutes > 0 { parts.append(MediaProfile.durationText(Double(minutes * 60))) }
        if let rating, rating > 0 { parts.append(String(format: "Bewertung %.1f", rating)) }
        return parts.joined(separator: " · ")
    }
}

/// Sammelt zu einem Wunsch passende Filme aus der ganzen Sammlung und wählt aus.
enum FilmCandidates {
    /// So viele Filme bekommt das Modell für eine Empfehlung.
    static let maxCandidates = 40
    /// Bei Bestand, „die besten“, „alle auflisten“ und Personen: alle passenden bis zu dieser Zahl
    /// (Filmzeilen sind länger als Albumzeilen – rund 20.000 Zeichen).
    static let maxCandidatesForAll = 150
    static let castInLine = 3
    /// Höchstens so viele Zeichen Filmzeilen – damit Liste, Verlauf und Antwort ins Kontextfenster passen.
    static let characterBudget = 20_000

    // MARK: Wortschatz

    /// Genres und Personen (Regie, Besetzung) der Sammlung.
    static func vocabulary(_ films: [ChatFilm]) -> FilmVocabulary {
        var vocabulary = FilmVocabulary()
        var bySurname: [String: Set<String>] = [:]
        for film in films {
            vocabulary.genres.formUnion(film.genres)
            for name in [film.director].compactMap({ $0 }) + film.cast where !name.isEmpty {
                for key in MusicQuestion.keys(name) {
                    vocabulary.people[key] = name
                    if let surname = key.split(separator: " ").last.map(String.init), surname.count >= 4 {
                        bySurname[surname, default: []].insert(name)
                    }
                }
            }
        }
        // Nur eindeutige Nachnamen („Kubrick“, nicht „Scott“ bei Ridley und Tony Scott).
        for (surname, names) in bySurname where names.count == 1 { vocabulary.surnames[surname] = names.first }
        return vocabulary
    }

    // MARK: Auswählen

    /// Alle Filme, die zu Genres, Personen und Jahren passen. Ohne TMDb-Angaben nur, wenn weder Genre noch
    /// Person gefragt ist.
    static func matching(_ films: [ChatFilm], request: FilmRequest, excluding excluded: Set<Int64> = []) -> [ChatFilm] {
        let people = Set(request.people)
        return films.filter { film in
            if excluded.contains(film.itemID) { return false }
            if request.needsDetails, film.tmdb == nil { return false }
            if !request.genres.isEmpty {
                let genres = Set(film.genres)
                let fits = request.anyGenre ? !genres.isDisjoint(with: request.genres) : genres.isSuperset(of: request.genres)
                guard fits else { return false }
            }
            if !people.isEmpty {
                guard film.director.map(people.contains) == true || film.cast.contains(where: people.contains) else { return false }
            }
            if let first = request.firstYear, let last = request.lastYear {
                guard let year = film.year, (first...last).contains(year) else { return false }
            }
            return true
        }
    }

    /// Die Filme für das Modell. `ranked`: Treffer der Suche nach Bedeutung schon in ihrer Reihenfolge –
    /// dann bleibt sie erhalten. `generator` macht die Mischung in Tests vorhersagbar.
    static func selection<G: RandomNumberGenerator>(
        _ matches: [ChatFilm], request: FilmRequest, ranked: Bool = false, using generator: inout G
    ) -> [ChatFilm] {
        if ranked { return Array(matches.prefix(request.wantsOverview == true ? maxCandidatesForAll : maxCandidates)) }
        let byYear: (ChatFilm, ChatFilm) -> Bool = { lhs, rhs in
            (lhs.year ?? 9999, sortKey(lhs)) < (rhs.year ?? 9999, sortKey(rhs))
        }
        // „Die besten“: nach Bewertung.
        if request.wantsBest == true {
            return Array(matches.sorted { lhs, rhs in
                lhs.rating ?? 0 != rhs.rating ?? 0 ? (lhs.rating ?? 0) > (rhs.rating ?? 0) : sortKey(lhs) < sortKey(rhs)
            }.prefix(maxCandidatesForAll))
        }
        // Personen, Bestand, alle auflisten, wenige Treffer: alle bis zur Grenze – sonst eine Zufallsauswahl.
        let all = !request.people.isEmpty || request.wantsOverview == true || matches.count <= maxCandidates
        let limit = all ? maxCandidatesForAll : maxCandidates
        let chosen = matches.count <= limit ? matches : Array(matches.shuffled(using: &generator).prefix(limit))
        // Bei Jahren und Personen chronologisch, sonst nach Titel.
        if request.firstYear != nil || !request.people.isEmpty { return chosen.sorted(by: byYear) }
        return chosen.sorted { sortKey($0) < sortKey($1) }
    }

    /// Filme mit ihrer Zeile für das Modell: ausführlich, wenn alle ins Zeichenbudget passen, sonst kurz –
    /// und notfalls nur die ersten, die hineinpassen (mindestens einer).
    static func lines(for films: [ChatFilm], budget: Int = characterBudget) -> [(film: ChatFilm, line: String)] {
        let full = films.map { ($0, $0.line(compact: false)) }
        let lines = length(of: full) <= budget ? full : films.map { ($0, $0.line(compact: true)) }
        var used = 0
        var result: [(film: ChatFilm, line: String)] = []
        for (film, line) in lines {
            guard used + line.count + 6 <= budget || result.isEmpty else { break }
            used += line.count + 6
            result.append((film, line))
        }
        return result
    }

    private static func length(of lines: [(ChatFilm, String)]) -> Int {
        lines.reduce(0) { $0 + $1.1.count + 6 }
    }

    static func sortKey(_ film: ChatFilm) -> String { MusicQuestion.transliterated(film.titleLine) }

    /// Von MacCortex ausgezählt (nicht vom Modell): Filme je Jahrzehnt, häufigste Genres und Regie – damit das
    /// Modell bei einer Auswahl richtige Zahlen nennt.
    static func overview(of matches: [ChatFilm]) -> String {
        var lines: [String] = []
        let decades = Dictionary(grouping: matches.compactMap(\.year), by: { $0 / 10 * 10 }).mapValues(\.count)
        if !decades.isEmpty {
            lines.append("Filme je Jahrzehnt: " + decades.keys.sorted().map { "\($0)er: \(decades[$0] ?? 0)" }.joined(separator: ", "))
        }
        let genres = Dictionary(grouping: matches.flatMap(\.genres), by: { $0 }).mapValues(\.count)
        let topGenres = genres.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(10)
        if !topGenres.isEmpty {
            lines.append("Häufigste Genres: " + topGenres.map { "\($0.key) (\($0.value))" }.joined(separator: ", "))
        }
        let directors = Dictionary(grouping: matches.compactMap(\.director), by: { $0 }).mapValues(\.count)
            .filter { $0.value > 1 }
        let topDirectors = directors.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(8)
        if !topDirectors.isEmpty {
            lines.append("Häufigste Regie: " + topDirectors.map { "\($0.key) (\($0.value))" }.joined(separator: ", "))
        }
        let unknown = matches.filter { $0.tmdb == nil }.count
        if unknown > 0 { lines.append("Ohne Angaben zu Genre und Regie: \(unknown)") }
        return lines.joined(separator: "\n")
    }
}
