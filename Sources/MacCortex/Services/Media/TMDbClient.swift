import Foundation

/// Ein Suchtreffer bei TMDb.
struct TMDbSearchResult: Sendable, Equatable, Codable {
    var id: Int
    var title: String
    var originalTitle: String
    var originalLanguage: String?
    var releaseDate: String?
    var posterPath: String?

    var year: Int? { MediaNaming.year(from: releaseDate) }
}

/// Die Angaben zu einem Film, wie MacCortex sie speichert.
struct TMDbMovie: Sendable, Equatable, Codable {
    var id: Int
    /// Titel in der Sprache der Abfrage (Deutsch) und auf Englisch.
    var title: String
    var englishTitle: String?
    var originalTitle: String
    var originalLanguage: String?
    var year: Int?
    var genres: [String]
    var overview: String?
    var runtime: Int?
    var rating: Double?
    var director: String?
    var cast: [String]
    var posterPath: String?
    /// Handlung auf Englisch (aus den Übersetzungen); fehlt bei Angaben, die vor Version 2 geladen wurden.
    var englishOverview: String? = nil

    /// Handlung in der Sprache der App – sonst in der anderen Sprache, lieber etwas als nichts.
    func localizedOverview(language: String = AppLanguage.running) -> String? {
        language == "de" ? (overview ?? englishOverview) : (englishOverview ?? overview)
    }

    /// Genres in der Sprache der App. Gespeichert (und intern verglichen) werden die deutschen Namen von TMDb.
    func localizedGenres(language: String = AppLanguage.running) -> [String] {
        language == "de" ? genres : genres.map(TMDbGenre.english)
    }
}

/// Die Genres von TMDb: gespeichert mit ihren deutschen Namen, für die englische Oberfläche übersetzt.
enum TMDbGenre {
    static let englishNames: [String: String] = [
        "Abenteuer": "Adventure", "Action": "Action", "Animation": "Animation", "Dokumentarfilm": "Documentary",
        "Drama": "Drama", "Familie": "Family", "Fantasy": "Fantasy", "Historie": "History", "Horror": "Horror",
        "Komödie": "Comedy", "Kriegsfilm": "War", "Krimi": "Crime", "Liebesfilm": "Romance", "Musik": "Music",
        "Mystery": "Mystery", "Science Fiction": "Science Fiction", "TV-Film": "TV Movie", "Thriller": "Thriller",
        "Western": "Western"
    ]

    /// Ein unbekanntes Genre bleibt, wie es ist.
    static func english(_ german: String) -> String { englishNames[german] ?? german }

    /// „Komödie, Krimi“ → „Comedy, Crime“ in der englischen Oberfläche.
    static func localizedList(_ list: String, language: String = AppLanguage.running) -> String {
        guard language != "de" else { return list }
        return list.components(separatedBy: ", ").map(english).joined(separator: ", ")
    }
}

enum TMDbError: LocalizedError, Equatable {
    case missingKey
    case keychainDenied
    case unauthorized
    case http(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .missingKey: String(localized: "No TMDb key is set.")
        case .keychainDenied: String(localized: "MacCortex was not allowed to read the TMDb key from the keychain.")
        case .unauthorized: String(localized: "TMDb did not accept the key.")
        case .http(let status): String(localized: "TMDb answered with error \(status).")
        case .invalidResponse: String(localized: "TMDb sent an unexpected answer.")
        }
    }
}

/// Zugriff auf die TMDb-API (v3). Gesendet werden nur Titel, Jahr und die Filmnummer – nie Pfade.
/// Der Schlüssel ist entweder ein API-Schlüssel (v3) oder ein Lese-Token (v4, „eyJ…“).
struct TMDbClient: Sendable {
    let key: String
    var language = "de-DE"
    /// Austauschbar für Tests (aufgezeichnete Antworten, kein Internet).
    var fetch: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { request in
        try await URLSession.shared.data(for: request)
    }

    static let apiBase = URL(string: "https://api.themoviedb.org/3/")!
    static let imageBase = URL(string: "https://image.tmdb.org/t/p/w342")!

    /// Ein Lese-Token (v4) ist ein JWT – sonst ist es ein API-Schlüssel (v3).
    private var isBearerToken: Bool { key.hasPrefix("eyJ") && key.contains(".") }

    // MARK: Abfragen

    /// Prüft den Schlüssel (ohne Film-Daten zu senden).
    func validate() async throws {
        _ = try await get("configuration", query: [:])
    }

    /// Suche nach Titel (und Jahr). Ohne Treffer mit Jahr wird ohne Jahr gesucht.
    /// Titel aus Dateinamen vom NAS kommen oft zerlegt („u“ + Trema statt „ü“, NFD) – damit findet TMDb nichts.
    func search(title: String, year: Int?) async throws -> [TMDbSearchResult] {
        var query = ["query": title.precomposedStringWithCanonicalMapping, "include_adult": "false", "language": language]
        if let year { query["year"] = String(year) }
        var results = try Self.decodeSearch(try await get("search/movie", query: query))
        if results.isEmpty, year != nil {
            query["year"] = nil
            results = try Self.decodeSearch(try await get("search/movie", query: query))
        }
        return results
    }

    func movie(id: Int) async throws -> TMDbMovie {
        let data = try await get("movie/\(id)", query: ["language": language, "append_to_response": "credits,translations"])
        return try Self.decodeMovie(data)
    }

    func poster(path: String) async throws -> Data {
        let url = Self.imageBase.appending(path: path.hasPrefix("/") ? String(path.dropFirst()) : path)
        let (data, response) = try await fetch(URLRequest(url: url))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw TMDbError.invalidResponse }
        return data
    }

    private func get(_ path: String, query: [String: String]) async throws -> Data {
        guard !key.isEmpty else { throw TMDbError.missingKey }
        var components = URLComponents(url: Self.apiBase.appending(path: path), resolvingAgainstBaseURL: false)!
        var items = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        if !isBearerToken { items.append(URLQueryItem(name: "api_key", value: key)) }
        components.queryItems = items.isEmpty ? nil : items
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if isBearerToken { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await fetch(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200: return data
        case 401: throw TMDbError.unauthorized
        default: throw TMDbError.http(status)
        }
    }

    // MARK: Antworten lesen

    static func decodeSearch(_ data: Data) throws -> [TMDbSearchResult] {
        struct Page: Decodable { let results: [Item] }
        struct Item: Decodable {
            let id: Int
            let title: String?
            let original_title: String?
            let original_language: String?
            let release_date: String?
            let poster_path: String?
        }
        guard let page = try? JSONDecoder().decode(Page.self, from: data) else { throw TMDbError.invalidResponse }
        return page.results.map { item in
            TMDbSearchResult(
                id: item.id, title: item.title ?? item.original_title ?? "", originalTitle: item.original_title ?? item.title ?? "",
                originalLanguage: item.original_language, releaseDate: item.release_date, posterPath: item.poster_path
            )
        }
    }

    static func decodeMovie(_ data: Data) throws -> TMDbMovie {
        struct Movie: Decodable {
            struct Genre: Decodable { let name: String }
            struct Credits: Decodable {
                struct Person: Decodable { let name: String; let job: String?; let order: Int? }
                let cast: [Person]?
                let crew: [Person]?
            }
            struct Translations: Decodable {
                struct Translation: Decodable {
                    struct Content: Decodable { let title: String?; let overview: String? }
                    let iso_639_1: String
                    let iso_3166_1: String?
                    let data: Content?
                }
                let translations: [Translation]
            }
            let id: Int
            let title: String?
            let original_title: String?
            let original_language: String?
            let release_date: String?
            let genres: [Genre]?
            let overview: String?
            let runtime: Int?
            let vote_average: Double?
            let poster_path: String?
            let credits: Credits?
            let translations: Translations?
        }
        guard let movie = try? JSONDecoder().decode(Movie.self, from: data) else { throw TMDbError.invalidResponse }
        let english = movie.translations?.translations
            .filter { $0.iso_639_1 == "en" }
            .sorted { ($0.iso_3166_1 == "US" ? 0 : 1) < ($1.iso_3166_1 == "US" ? 0 : 1) }
            .first?.data
        let englishTitle = english?.title.flatMap { $0.isEmpty ? nil : $0 }
            ?? (movie.original_language == "en" ? movie.original_title : nil)
        let englishOverview = english?.overview.flatMap { $0.isEmpty ? nil : $0 }
        let overview = movie.overview.flatMap { $0.isEmpty ? nil : $0 } ?? englishOverview
        let cast = (movie.credits?.cast ?? []).sorted { ($0.order ?? 99) < ($1.order ?? 99) }.prefix(5).map(\.name)
        return TMDbMovie(
            id: movie.id, title: movie.title ?? movie.original_title ?? "", englishTitle: englishTitle,
            originalTitle: movie.original_title ?? movie.title ?? "", originalLanguage: movie.original_language,
            year: MediaNaming.year(from: movie.release_date), genres: (movie.genres ?? []).map(\.name),
            overview: overview, runtime: movie.runtime.flatMap { $0 > 0 ? $0 : nil },
            rating: movie.vote_average.flatMap { $0 > 0 ? $0 : nil },
            director: movie.credits?.crew?.first { $0.job == "Director" }?.name, cast: Array(cast),
            posterPath: movie.poster_path, englishOverview: englishOverview
        )
    }
}
