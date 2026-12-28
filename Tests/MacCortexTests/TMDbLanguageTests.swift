import Foundation
import Testing
@testable import MacCortex

@Suite("TMDb: Sprache von Handlung und Genres")
struct TMDbLanguageTests {
    private static let movieJSON = """
        {"id":348,"title":"Alien - Das unheimliche Wesen aus einer fremden Welt","original_title":"Alien",
         "original_language":"en","release_date":"1979-05-25","runtime":117,"vote_average":8.15,
         "overview":"Die Besatzung der Nostromo empfängt ein Notsignal.",
         "genres":[{"id":27,"name":"Horror"},{"id":878,"name":"Science Fiction"},{"id":35,"name":"Komödie"}],
         "translations":{"translations":[
            {"iso_639_1":"en","iso_3166_1":"GB","data":{"title":"Alien","overview":"British text"}},
            {"iso_639_1":"en","iso_3166_1":"US","data":{"title":"Alien","overview":"The crew of the Nostromo receives a signal."}}]}}
        """

    private func client(_ body: String = movieJSON) -> TMDbClient {
        var client = TMDbClient(key: "abc")
        client.fetch = { request in
            (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        return client
    }

    @Test func storesTheEnglishPlotAlongsideTheGermanOne() async throws {
        let movie = try await client().movie(id: 348)
        #expect(movie.overview == "Die Besatzung der Nostromo empfängt ein Notsignal.")
        #expect(movie.englishOverview == "The crew of the Nostromo receives a signal.")
        #expect(movie.localizedOverview(language: "de") == movie.overview)
        #expect(movie.localizedOverview(language: "en") == movie.englishOverview)
    }

    @Test func fallsBackToTheOtherLanguage() {
        var movie = TMDbMovie(
            id: 1, title: "Film", originalTitle: "Film", genres: [], overview: "Nur deutsch", cast: []
        )
        #expect(movie.localizedOverview(language: "en") == "Nur deutsch")
        movie.overview = nil
        movie.englishOverview = "Only English"
        #expect(movie.localizedOverview(language: "de") == "Only English")
    }

    @Test func translatesGenresForTheEnglishInterfaceOnly() {
        let movie = TMDbMovie(
            id: 1, title: "Film", originalTitle: "Film", genres: ["Komödie", "Krimi", "Science Fiction", "Unbekannt"],
            cast: []
        )
        #expect(movie.localizedGenres(language: "en") == ["Comedy", "Crime", "Science Fiction", "Unbekannt"])
        #expect(movie.localizedGenres(language: "de") == movie.genres)
        #expect(TMDbGenre.localizedList("Liebesfilm, Kriegsfilm", language: "en") == "Romance, War")
        #expect(TMDbGenre.localizedList("Liebesfilm, Kriegsfilm", language: "de") == "Liebesfilm, Kriegsfilm")
        // Alle 19 Genres von TMDb sind übersetzt.
        #expect(TMDbGenre.englishNames.count == 19)
    }

    @Test func olderStoredDetailsStillLoad() throws {
        let old = #"{"id":5,"title":"T","originalTitle":"T","genres":["Drama"],"overview":"Alt","cast":[]}"#
        let movie = try JSONDecoder().decode(TMDbMovie.self, from: Data(old.utf8))
        #expect(movie.englishOverview == nil)
        #expect(movie.localizedOverview(language: "en") == "Alt")
    }

    @Test func storedFilmsAreRefreshedOncePostersStay() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        let old = TMDbMovie(id: 348, title: "Alien", originalTitle: "Alien", genres: ["Horror"], overview: "Alt", cast: [])
        try await store.saveTMDbMovie(old, posterFile: "alien.jpg")

        let enrichment = FilmEnrichment(store: store, client: client(), gate: PauseGate(), delay: .zero)
        #expect(try await enrichment.refreshStoredMovies { _, _ in } == 1)
        let refreshed = try #require(try await store.tmdbMovie(id: 348))
        #expect(refreshed.englishOverview == "The crew of the Nostromo receives a signal.")
        // Nur einmal je neuem Stand.
        #expect(try await enrichment.refreshStoredMovies { _, _ in } == 0)
        #expect(try await store.tmdbMoviesNeedingRefresh().isEmpty)
    }

    @Test func profileTextFollowsTheAppLanguage() {
        let movie = TMDbMovie(
            id: 1, title: "Film", originalTitle: "Film", genres: ["Komödie"], overview: "Deutsch", cast: [],
            englishOverview: "English"
        )
        // Der Steckbrief nutzt die Sprache der laufenden App.
        let expected = AppLanguage.running == "de" ? "Deutsch" : "English"
        #expect(movie.localizedOverview() == expected)
    }
}
