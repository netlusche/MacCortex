import Foundation
import Testing
@testable import MacCortex

/// Aufgezeichnete TMDb-Antworten – kein Internet.
private enum Fixtures {
    static let alienSearch = """
        {"page":1,"results":[
          {"id":348,"title":"Alien - Das unheimliche Wesen aus einer fremden Welt","original_title":"Alien",
           "original_language":"en","release_date":"1979-05-25","poster_path":"/alien.jpg"},
          {"id":8077,"title":"Alien³","original_title":"Alien³","original_language":"en","release_date":"1992-05-22"}
        ]}
        """
    static let alienMovie = """
        {"id":348,"title":"Alien - Das unheimliche Wesen aus einer fremden Welt","original_title":"Alien",
         "original_language":"en","release_date":"1979-05-25","runtime":117,"vote_average":8.15,
         "overview":"Die Besatzung der Nostromo empfängt ein Notsignal.","poster_path":"/alien.jpg",
         "genres":[{"id":27,"name":"Horror"},{"id":878,"name":"Science Fiction"}],
         "credits":{"cast":[{"name":"Tom Skerritt","order":1},{"name":"Sigourney Weaver","order":0}],
                    "crew":[{"name":"Ridley Scott","job":"Director"},{"name":"Dan O'Bannon","job":"Screenplay"}]},
         "translations":{"translations":[{"iso_639_1":"en","iso_3166_1":"US","data":{"title":"Alien","overview":"The crew …"}}]}}
        """
    static let empty = #"{"page":1,"results":[]}"#

    static func response(_ body: String, for request: URLRequest, status: Int = 200) -> (Data, URLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

/// Zählt Anfragen und merkt sich die URLs.
private actor RequestLog {
    private(set) var urls: [URL] = []
    private(set) var headers: [[String: String]] = []
    func add(_ request: URLRequest) {
        urls.append(request.url!)
        headers.append(request.allHTTPHeaderFields ?? [:])
    }
}

private actor FilmEmbedder: TextEmbedder {
    nonisolated let modelName = "fake-embed"
    func embed(_ texts: [String]) async throws -> [[Float]] { texts.map { _ in [1, 0, 0, 0] } }
}

@Suite("Filmangaben von TMDb")
struct FilmEnrichmentTests {
    // MARK: Antworten lesen

    @Test func decodesSearchAndMovie() throws {
        let results = try TMDbClient.decodeSearch(Data(Fixtures.alienSearch.utf8))
        #expect(results.map(\.id) == [348, 8077])
        #expect(results[0].year == 1979)

        let movie = try TMDbClient.decodeMovie(Data(Fixtures.alienMovie.utf8))
        #expect(movie.title == "Alien - Das unheimliche Wesen aus einer fremden Welt")
        #expect(movie.englishTitle == "Alien")
        #expect(movie.originalLanguage == "en")
        #expect(movie.genres == ["Horror", "Science Fiction"])
        #expect(movie.director == "Ridley Scott")
        #expect(movie.cast == ["Sigourney Weaver", "Tom Skerritt"])
        #expect(movie.runtime == 117)
    }

    // MARK: Treffer bewerten

    @Test func decidesMatches() {
        let results = try! TMDbClient.decodeSearch(Data(Fixtures.alienSearch.utf8))
        // Deutscher Titel aus dem Dateinamen, Originaltitel, Kurzform vor „ - “.
        #expect(FilmMatcher.decide(title: "Alien - Das unheimliche Wesen aus einer fremden Welt", year: 1979, results: results) == .matched(348))
        #expect(FilmMatcher.decide(title: "Alien", year: 1979, results: results) == .matched(348))
        #expect(FilmMatcher.decide(title: "Alien", year: 1980, results: results) == .matched(348))   // Jahr ±1
        // Titel passt nicht genau, Jahr schon → prüfen.
        #expect(FilmMatcher.decide(title: "Das Alien", year: 1979, results: results) == .review(348))
        // Fassung im Namen fällt weg → eindeutig.
        #expect(FilmMatcher.decide(title: "Alien Director's Cut", year: 1979, results: results) == .matched(348))
        // Genauer Titel, anderes Jahr → prüfen statt „nicht gefunden“.
        #expect(FilmMatcher.decide(title: "Alien", year: 2005, results: results) == .review(348))
        #expect(FilmMatcher.decide(title: "Gibt es nicht", year: 1999, results: []) == .notFound)

        // Remakes: gleicher Titel, verschiedene Jahre → das Jahr entscheidet.
        let remakes = [
            TMDbSearchResult(id: 1, title: "Psycho", originalTitle: "Psycho", releaseDate: "1960-06-16"),
            TMDbSearchResult(id: 2, title: "Psycho", originalTitle: "Psycho", releaseDate: "1998-12-04")
        ]
        #expect(FilmMatcher.decide(title: "Psycho", year: 1998, results: remakes) == .matched(2))
        #expect(FilmMatcher.decide(title: "Psycho", year: nil, results: remakes) == .review(1))
    }

    // MARK: Client

    @Test func searchTitlesDropFileNameExtras() {
        #expect(FilmMatcher.searchTitle("Bohemian Rhapsody (1080p HD)") == ("Bohemian Rhapsody", nil))
        #expect(FilmMatcher.searchTitle("Ferris macht blau (Teenagerkomödie, USA 1986)") == ("Ferris macht blau", 1986))
        #expect(FilmMatcher.searchTitle("The Tourist (USA 2010)") == ("The Tourist", 2010))
        #expect(FilmMatcher.searchTitle("Harry Potter -5- und der Orden des Phönix").title == "Harry Potter und der Orden des Phönix")
        #expect(FilmMatcher.searchTitle("Harry Potter -7.2- und die Heiligtümer des Todes - Teil 2").title
            == "Harry Potter und die Heiligtümer des Todes - Teil 2")
        #expect(FilmMatcher.searchTitle("Charlotte Link - Das andere Kind -1-").title == "Charlotte Link - Das andere Kind")
        #expect(FilmMatcher.searchTitle("Robin Hood - Directors Cut").title == "Robin Hood")
        #expect(FilmMatcher.searchTitle("Alien").title == "Alien")
        #expect(FilmMatcher.searchTitle("2032 - Eine deutsche Dystopie").title == "2032 - Eine deutsche Dystopie")
        // Genauer Titel nach dem Entfernen → eindeutig.
        let results = try! TMDbClient.decodeSearch(Data(Fixtures.alienSearch.utf8))
        #expect(FilmMatcher.decide(title: "Alien (1080p HD)", year: 1979, results: results) == .matched(348))
    }

    /// Dateinamen vom NAS: „Zuru\u{0308}ck“ (zerlegt) – gesucht wird „Zurück“ in üblicher Form.
    @Test func clientSearchesPrecomposedTitles() async throws {
        let log = RequestLog()
        var client = TMDbClient(key: "abc123")
        client.fetch = { request in
            await log.add(request)
            return Fixtures.response(Fixtures.alienSearch, for: request)
        }
        let decomposed = "Zuru\u{0308}ck in die Zukunft II"
        #expect(decomposed.unicodeScalars.count != "Zurück in die Zukunft II".unicodeScalars.count)
        _ = try await client.search(title: decomposed, year: 1989)
        let url = try #require(await log.urls.first)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "query" }?.value
        #expect(query?.unicodeScalars.elementsEqual("Zurück in die Zukunft II".precomposedStringWithCanonicalMapping.unicodeScalars) == true)
    }

    /// „Nicht gefunden“ wird einmal vergessen (neue Suche) – von Hand gesetzte, abgelehnte und gefundene bleiben.
    @Test func notFoundLinksAreResetOnce() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        try await store.setFilmLink(nameKey: "film|a|2000", tmdbID: nil, status: "notFound")
        try await store.setFilmLink(nameKey: "film|b|2000", tmdbID: 1, status: "matched")
        try await store.setFilmLink(nameKey: "film|c|2000", tmdbID: 2, status: "manual")
        try await store.setFilmLink(nameKey: "film|d|2000", tmdbID: nil, status: "rejected")
        try await store.setFilmLink(nameKey: "film|e|2000", tmdbID: 3, status: "review")
        #expect(try await store.resetNotFoundFilmLinksIfNeeded() == 1)
        let links = try await store.filmLinks()
        #expect(Set(links.keys) == ["film|b|2000", "film|c|2000", "film|d|2000", "film|e|2000"])
        // Nur einmal: Was jetzt wieder nicht gefunden wird, bleibt.
        try await store.setFilmLink(nameKey: "film|a|2000", tmdbID: nil, status: "notFound")
        #expect(try await store.resetNotFoundFilmLinksIfNeeded() == 0)
        #expect(try await store.filmLinks()["film|a|2000"]?.status == "notFound")
    }

    @Test func clientUsesKeyOrTokenAndRetriesWithoutYear() async throws {
        let log = RequestLog()
        var client = TMDbClient(key: "abc123")
        client.fetch = { request in
            await log.add(request)
            let hasYear = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "year" } ?? false
            return Fixtures.response(hasYear ? Fixtures.empty : Fixtures.alienSearch, for: request)
        }
        let results = try await client.search(title: "Alien", year: 1979)
        #expect(results.count == 2)
        let urls = await log.urls
        #expect(urls.count == 2)                                            // erst mit, dann ohne Jahr
        #expect(urls[0].absoluteString.contains("api_key=abc123"))
        #expect(urls.allSatisfy { !$0.absoluteString.contains("Volumes") })  // nie Pfade

        var bearer = TMDbClient(key: "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ4In0.sig")
        bearer.fetch = { request in
            await log.add(request)
            return Fixtures.response("{}", for: request, status: 401)
        }
        await #expect(throws: TMDbError.unauthorized) { try await bearer.validate() }
        let headers = await log.headers
        #expect(headers.last?["Authorization"]?.hasPrefix("Bearer eyJ") == true)
        #expect(await log.urls.last?.absoluteString.contains("api_key") == false)
    }

    // MARK: Ablauf

    /// Deutsche und englische Fassung mit verschiedenen Titeln werden über die TMDb-Nummer ein Eintrag;
    /// die Originalsprache macht die Fassung aus „movies“ zur englischen Originalfassung.
    @Test func mergesVersionsAndKnowsOriginalLanguage() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        let movies = dir.url.appending(path: "movies", directoryHint: .isDirectory)
        let german = dir.url.appending(path: "movies_german", directoryHint: .isDirectory)
        try dir.write("x", to: "movies/Alien (1979).mp4")
        try dir.write("x", to: "movies_german/Alien - Das unheimliche Wesen aus einer fremden Welt (1979).m4v")
        let original = try await store.addMediaLibrary(name: "movies", kind: .films, rootPath: movies.path, language: MediaLibrary.originalVersion)
        let deutsch = try await store.addMediaLibrary(name: "movies_german", kind: .films, rootPath: german.path, language: "de")

        var indexer = MediaIndexer(store: store, gate: PauseGate())
        indexer.scanner = MediaScanner(tagReader: NoTags())
        let embedder = FilmEmbedder()
        _ = try await indexer.sync(original, embedder: embedder) { _ in }
        _ = try await indexer.sync(deutsch, embedder: embedder) { _ in }
        #expect(try await store.mediaItemCount() == 2)

        var client = TMDbClient(key: "abc")
        client.fetch = { request in
            let path = request.url!.path
            if path.hasSuffix("/search/movie") { return Fixtures.response(Fixtures.alienSearch, for: request) }
            if path.hasSuffix("/movie/348") { return Fixtures.response(Fixtures.alienMovie, for: request) }
            return Fixtures.response("{}", for: request, status: 404)
        }
        let enrichment = FilmEnrichment(store: store, client: client, gate: PauseGate(), delay: .zero)
        let summary = try await enrichment.run { _, _ in }
        #expect(summary.matched == 2)
        #expect(try await store.mediaItemCount() == 1)
        _ = try await indexer.rebuildProfiles(embedder: embedder)

        let locations = try await store.mediaLocations(libraryID: original.id)
        let itemID = try #require(locations.values.first?.itemID)
        let details = try #require(try await store.mediaItemDetails(id: itemID))
        #expect(details.tmdbID == 348)
        #expect(details.film?.director == "Ridley Scott")
        let originalVersion = try #require(details.locations.first { $0.libraryID == original.id })
        #expect(originalVersion.effectiveAudioLanguages == ["en"])
        #expect(originalVersion.isOriginalVersion)
        let english = MediaProfile.orderedVersions(details.locations, kind: .film, preference: .english)
        #expect(english.first?.libraryID == original.id)

        let text = MediaProfile.chunks(kind: .film, locations: details.locations, film: details.film).map(\.text).joined()
        #expect(text.contains("Ridley Scott"))
        #expect(text.contains("Sigourney Weaver"))
        #expect(text.contains("Horror, Science Fiction"))
        // Die Handlung steht in der Sprache der App (im Testlauf meist Englisch).
        #expect(text.contains(AppLanguage.running == "de" ? "Die Besatzung der Nostromo" : "The crew"))

        // Von Hand „Keiner davon“: die Fassungen werden wieder getrennte Einträge ohne Angaben.
        try await enrichment.correct(itemID: itemID, tmdbID: nil)
        #expect(try await store.mediaItemCount() == 2)
        #expect(try await store.filmNamesWithoutLink().isEmpty)   // „abgelehnt“ wird nicht erneut gesucht
    }
}

/// Tag-Leser ohne Angaben (Filme ohne Tonspur-Sprache).
private struct NoTags: MediaTagReading {
    func audioTags(of url: URL) async -> AudioTags { AudioTags() }
    func videoInfo(of url: URL) async -> VideoInfo { VideoInfo() }
}
