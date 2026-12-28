import Foundation

/// Bewertet TMDb-Suchtreffer zu einem Film aus dem Dateinamen.
enum FilmMatcher {
    enum Decision: Equatable {
        /// Eindeutig: Titel (deutsch, englisch oder original) passt, Jahr ±1.
        case matched(Int)
        /// Unsicher – vermuteter Treffer zum Prüfen.
        case review(Int)
        case notFound
    }

    static func decide(title: String, year: Int?, results: [TMDbSearchResult]) -> Decision {
        let search = searchTitle(title)
        let wanted = Set([title, shortTitle(title), search.title, shortTitle(search.title)].compactMap { $0 }
            .map(MediaNaming.normalized))
        let year = year ?? search.year
        func titleMatches(_ result: TMDbSearchResult) -> Bool {
            [result.title, result.originalTitle].contains { wanted.contains(MediaNaming.normalized($0)) }
        }
        func yearFits(_ result: TMDbSearchResult) -> Bool {
            guard let year, let found = result.year else { return true }
            return abs(found - year) <= 1
        }
        let exact = results.filter { titleMatches($0) && yearFits($0) }
        if exact.count == 1 { return .matched(exact[0].id) }
        if exact.count > 1 {
            // Mehrere gleichnamige (Remakes): eindeutig nur, wenn genau einer im selben Jahr erschien.
            let sameYear = exact.filter { $0.year == year }
            return sameYear.count == 1 ? .matched(sameYear[0].id) : .review(exact[0].id)
        }
        // Genauer Titel, aber anderes Jahr („Das Boot (1985)“ – bei TMDb 1981): zum Prüfen statt „nicht gefunden“.
        if let titled = results.first(where: titleMatches) { return .review(titled.id) }
        if let first = results.first, yearFits(first) { return .review(first.id) }
        return .notFound
    }

    /// Titel für die Suche ohne Zusätze aus dem Dateinamen: „Bohemian Rhapsody (1080p HD)“ → „Bohemian Rhapsody“,
    /// „Ferris macht blau (Teenagerkomödie, USA 1986)“ → „Ferris macht blau“ (und 1986), „Harry Potter -5- und der
    /// Orden des Phönix“ → „Harry Potter und der Orden des Phönix“, „Robin Hood - Directors Cut“ → „Robin Hood“.
    static func searchTitle(_ title: String) -> (title: String, year: Int?) {
        var text = title
        var year: Int?
        // Klammern: Jahr merken, Inhalt entfernen.
        while let open = text.firstIndex(of: "("), let close = text[open...].firstIndex(of: ")") {
            let inside = String(text[text.index(after: open)..<close])
            if year == nil, let match = inside.firstMatch(of: /(19|20)\d\d/), let found = Int(match.output.0) { year = found }
            text.removeSubrange(open...close)
        }
        // Teilnummern zwischen Bindestrichen („-5-“, „-7.2-“).
        text = text.replacing(/\s-\d+(\.\d+)?-(\s|$)/, with: " ")
        // Fassungen.
        text = text.replacing(/(?i)[\s\-–]*(director'?s cut|extended( edition)?|uncut|kinofassung)\s*$/, with: "")
        text = text.replacing(/\s{2,}/, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -–"))
        return (text.isEmpty ? title : text, year)
    }

    /// „Alien - Das unheimliche Wesen aus einer fremden Welt“ → „Alien“ (deutsche Untertitel im Dateinamen).
    static func shortTitle(_ title: String) -> String? {
        guard let range = title.range(of: " - ") ?? title.range(of: " – ") else { return nil }
        return String(title[..<range.lowerBound])
    }
}

/// Lädt Filmangaben von TMDb und ordnet die Filme zu. Gesendet werden nur Titel und Jahr.
struct FilmEnrichment: Sendable {
    struct Summary: Sendable, Equatable {
        var matched = 0
        var review = 0
        var notFound = 0
        var failed = 0
        /// Neu geladene Angaben bereits zugeordneter Filme (nach einem neuen Stand, z. B. englische Handlung).
        var refreshed = 0
    }

    let store: IndexStore
    let client: TMDbClient
    let gate: PauseGate
    var artwork: MediaArtworkStore?
    /// Pause zwischen zwei Filmen – schont die Schnittstelle (TMDb erlaubt etwa 50 Anfragen je Sekunde).
    var delay: Duration = .milliseconds(50)

    /// Sucht alle Filme, die noch keine Zuordnung haben, und führt danach gleiche Filme zusammen.
    func run(progress: @Sendable (Int, Int) async -> Void) async throws -> Summary {
        try await store.resetNotFoundFilmLinksIfNeeded()
        var summary = Summary()
        summary.refreshed = try await refreshStoredMovies(progress: progress)
        let pending = try await store.filmNamesWithoutLink()
        for (index, film) in pending.enumerated() {
            await gate.waitIfPaused()
            try Task.checkCancellation()
            await progress(index, pending.count)
            do {
                let search = FilmMatcher.searchTitle(film.title)
                let results = try await client.search(title: search.title, year: film.year ?? search.year)
                switch FilmMatcher.decide(title: film.title, year: film.year, results: results) {
                case .matched(let id):
                    try await ensureMovie(id)
                    try await store.setFilmLink(nameKey: film.key, tmdbID: id, status: "matched", title: film.title, year: film.year)
                    summary.matched += 1
                case .review(let id):
                    try await ensureMovie(id)
                    try await store.setFilmLink(nameKey: film.key, tmdbID: id, status: "review", title: film.title, year: film.year)
                    summary.review += 1
                case .notFound:
                    try await store.setFilmLink(nameKey: film.key, tmdbID: nil, status: "notFound", title: film.title, year: film.year)
                    summary.notFound += 1
                }
            } catch TMDbError.unauthorized {
                throw TMDbError.unauthorized
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                summary.failed += 1
            }
            try await Task.sleep(for: delay)
        }
        await progress(pending.count, pending.count)
        try await store.applyFilmLinks()
        return summary
    }

    /// Von Hand: anderen Film wählen (`tmdbID`) oder „Keiner davon“ (`nil`) – für alle Fassungen des Eintrags.
    func correct(itemID: Int64, tmdbID: Int?) async throws {
        if let tmdbID { try await ensureMovie(tmdbID) }
        for key in try await store.filmNameKeys(itemID: itemID) {
            try await store.setFilmLink(nameKey: key, tmdbID: tmdbID, status: tmdbID == nil ? "rejected" : "manual")
        }
        try await store.applyFilmLinks()
    }

    /// Unsichere Zuordnung bestätigen.
    func confirm(itemID: Int64, tmdbID: Int) async throws {
        try await correct(itemID: itemID, tmdbID: tmdbID)
    }

    /// Einmal je neuem Stand der Filmangaben: alle gespeicherten Filme neu laden (Poster bleiben).
    /// Scheitert ein Abruf, bleibt der alte Stand vermerkt – der nächste Lauf versucht es erneut.
    func refreshStoredMovies(progress: @Sendable (Int, Int) async -> Void) async throws -> Int {
        let outdated = try await store.tmdbMoviesNeedingRefresh()
        for (index, id) in outdated.enumerated() {
            await gate.waitIfPaused()
            try Task.checkCancellation()
            await progress(index, outdated.count)
            try await store.saveTMDbMovie(try await client.movie(id: id), posterFile: nil)
        }
        try await store.markTMDbMoviesRefreshed()
        return outdated.count
    }

    /// Angaben und Poster laden, falls noch nicht gespeichert.
    private func ensureMovie(_ id: Int) async throws {
        guard try await store.tmdbMovie(id: id) == nil else { return }
        let movie = try await client.movie(id: id)
        var posterFile: String?
        if let path = movie.posterPath, let artwork, let data = try? await client.poster(path: path) {
            posterFile = artwork.save(data, groupKey: "film|tmdb:\(id)")
        }
        try await store.saveTMDbMovie(movie, posterFile: posterFile)
    }
}
