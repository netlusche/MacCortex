import Foundation
import Testing
@testable import MacCortex

/// Filmfragen im Chat: Erkennung (DE/EN), Auswahl, Prompt, Speichern.
@Suite("Filme im Chat")
struct FilmChatTests {
    static func film(
        _ id: Int64, _ title: String, year: Int?, genres: [String] = [], director: String? = nil, cast: [String] = [],
        rating: Double? = nil, english: String? = nil, tmdb: Bool = true
    ) -> ChatFilm {
        ChatFilm(
            itemID: id, title: title, year: year, path: "/nas/movies/\(title).mkv", artworkFile: "p\(id).jpg",
            tmdb: tmdb ? TMDbMovie(
                id: Int(id), title: title, englishTitle: english, originalTitle: english ?? title, originalLanguage: "en",
                year: year, genres: genres, overview: nil, runtime: 121, rating: rating, director: director, cast: cast,
                posterPath: nil
            ) : nil
        )
    }

    static let films: [ChatFilm] = [
        film(1, "Krieg der Sterne", year: 1977, genres: ["Abenteuer", "Action", "Science Fiction"], director: "George Lucas",
             cast: ["Mark Hamill", "Harrison Ford", "Carrie Fisher"], rating: 8.2, english: "Star Wars"),
        film(2, "2001: Odyssee im Weltraum", year: 1968, genres: ["Science Fiction", "Mystery"], director: "Stanley Kubrick",
             cast: ["Keir Dullea"], rating: 8.0, english: "2001: A Space Odyssey"),
        film(3, "Shining", year: 1980, genres: ["Horror", "Thriller"], director: "Stanley Kubrick", cast: ["Jack Nicholson"], rating: 8.2),
        film(4, "Forrest Gump", year: 1994, genres: ["Komödie", "Drama", "Liebesfilm"], director: "Robert Zemeckis",
             cast: ["Tom Hanks", "Robin Wright"], rating: 8.5),
        film(5, "Speed", year: 1994, genres: ["Action", "Abenteuer", "Krimi", "Thriller"], director: "Jan de Bont",
             cast: ["Keanu Reeves", "Sandra Bullock"], rating: 7.2),
        film(6, "Blade Runner", year: 1982, genres: ["Science Fiction", "Drama", "Thriller"], director: "Ridley Scott",
             cast: ["Harrison Ford", "Rutger Hauer"], rating: 7.9),
        film(7, "Thelma & Louise", year: 1991, genres: ["Krimi", "Drama"], director: "Ridley Scott", cast: ["Susan Sarandon"]),
        film(8, "Top Gun", year: 1986, genres: ["Action", "Drama"], director: "Tony Scott", cast: ["Tom Cruise"], rating: 7.0),
        film(9, "Der Soldat James Ryan", year: 1998, genres: ["Drama", "Historie", "Kriegsfilm"], director: "Steven Spielberg",
             cast: ["Tom Hanks", "Matt Damon"], rating: 8.2, english: "Saving Private Ryan"),
        film(10, "Die fabelhafte Welt der Amélie", year: 2001, tmdb: false),
        film(11, "Blues Brothers", year: 1980, genres: ["Musik", "Komödie", "Action"], director: "John Landis",
             cast: ["John Belushi", "Dan Aykroyd"], rating: 7.6),
    ]
    static let vocabulary = FilmCandidates.vocabulary(films)

    private func analyze(_ question: String, previous: FilmRequest? = nil) -> FilmRequest? {
        FilmQuestion.analyze(
            question, vocabulary: Self.vocabulary, previous: previous,
            isFollowUp: previous != nil && FilmQuestion.isFollowUp(question)
        )
    }

    // MARK: Erkennung

    @Test func recognizesGenreQuestionsInGermanAndEnglish() throws {
        let german = try #require(analyze("Welche Science Fiction Filme habe ich?"))
        #expect(german.genres == ["Science Fiction"])
        #expect(german.wantsOverview == true)
        #expect(german.wish.isEmpty)
        #expect(analyze("Welche Science-Fiction-Filme habe ich?")?.genres == ["Science Fiction"])
        #expect(analyze("Which sci-fi movies do I have?")?.genres == ["Science Fiction"])
        #expect(analyze("Empfiehl mir ein paar Horrorfilme")?.genres == ["Horror"])
        #expect(analyze("Recommend me a good war movie")?.genres == ["Kriegsfilm"])
        #expect(analyze("Which comedies or dramas movies do I have?")?.anyGenre == true)
        let action = try #require(analyze("Zeig mir Actionfilme aus den 90ern"))
        #expect(action.genres == ["Action"])
        #expect(action.firstYear == 1990 && action.lastYear == 1999)
        // „Musikfilme“ sind Filme – „Filmmusik“ ist Musik.
        #expect(analyze("Welche Musikfilme habe ich?")?.genres == ["Musik"])
        #expect(analyze("Welche Filmmusik habe ich?") == nil)
    }

    @Test func recognizesPeopleByFullNameOrUniqueSurname() {
        #expect(analyze("Welche Filme von Kubrick habe ich?")?.people == ["Stanley Kubrick"])
        #expect(analyze("Movies with Tom Hanks?")?.people == ["Tom Hanks"])
        #expect(analyze("Welche Filme mit Hanks habe ich?")?.people == ["Tom Hanks"])
        // „Scott“ gehört zwei Personen – nur mit Vornamen.
        #expect(analyze("Welche Filme von Scott habe ich?")?.people == [])
        #expect(analyze("Which movies by Ridley Scott do I have?")?.people == ["Ridley Scott"])
    }

    @Test func leavesDocumentAndOtherQuestionsAlone() {
        #expect(analyze("Was steht in den Dokumenten zum Filmprojekt?") == nil)
        #expect(analyze("Wo ist die Rechnung für den Film?") == nil)
        #expect(analyze("Wer hat bei Alien Regie geführt?") == nil) // nur ein Filmwort, sonst nichts
        #expect(analyze("Empfiehl mir Punk-Alben") == nil)
        #expect(analyze("Was ist dein Lieblingsfilm?") == nil)
        #expect(!FilmQuestion.mightBeFilmQuestion("Where is my tax return?", inFilmConversation: false))
        #expect(FilmQuestion.mightBeFilmQuestion("Welche Horrorfilme habe ich?", inFilmConversation: false))
        #expect(FilmQuestion.mightBeFilmQuestion("Noch andere?", inFilmConversation: true))
    }

    @Test func keepsWishesAndFollowUps() throws {
        // Stimmung → Genres (eines genügt); ein freier Wunsch bleibt für die Suche nach Bedeutung.
        let mood = try #require(analyze("Empfiehl mir einen spannenden Film für heute Abend"))
        #expect(mood.genres == ["Action", "Krimi", "Mystery", "Thriller"])
        #expect(mood.anyGenre)
        #expect(mood.wish.isEmpty)
        let wish = try #require(analyze("Empfiehl mir einen Film über Zeitreisen"))
        #expect(wish.genres.isEmpty)
        #expect(wish.wish == "ueber zeitreisen" || wish.wish == "zeitreisen")

        let first = try #require(analyze("Welche Science Fiction Filme habe ich?"))
        let more = try #require(analyze("Noch andere?", previous: first))
        #expect(more.genres == ["Science Fiction"])
        let eighties = try #require(analyze("Und aus den 80ern?", previous: first))
        #expect(eighties.genres == ["Science Fiction"])
        #expect(eighties.firstYear == 1980)
        let all = try #require(analyze("Kannst du mir alle auflisten?", previous: first))
        #expect(all.listsAll == true)
        // Ohne Film-Gespräch ist „Noch andere?“ keine Filmfrage.
        #expect(analyze("Noch andere?") == nil)
    }

    /// Ohne Filmwort: schauen/gucken/watch mit eindeutigem Genre oder einer Stimmung.
    @Test func recognizesWatchingWithGenreOrMoodWithoutFilmWord() throws {
        #expect(analyze("Ich möchte eine Komödie schauen.")?.genres == ["Komödie"])
        #expect(analyze("Ich möchte was zum Schmunzeln schauen")?.genres == ["Komödie"])
        #expect(analyze("Something scary to watch tonight?")?.genres == ["Horror"])
        #expect(analyze("I want to watch something funny")?.genres == ["Komödie"])
        let thrilling = try #require(analyze("Ich will heute Abend was Spannendes gucken"))
        #expect(thrilling.genres == ["Action", "Krimi", "Mystery", "Thriller"] && thrilling.anyGenre)
        // Genannt ist ein Genre: Die Stimmung ändert es nicht.
        #expect(analyze("Ich möchte eine spannende Komödie schauen")?.genres == ["Komödie"])
        #expect(analyze("Lass uns einen Thriller gucken")?.genres == ["Thriller"])

        // Keine Filmfragen: mehrdeutiges Genre, Dokumente, „sehen“, ohne Schau-Wort, ohne Genre und Stimmung.
        #expect(analyze("Ich möchte mir die Notizen zur Familie ansehen") == nil)
        #expect(analyze("Ich möchte mir Unterlagen zur Familie ansehen") == nil)
        #expect(analyze("Kannst du dir den Vertrag anschauen?") == nil)
        #expect(analyze("Ich möchte sehen, welche Krimis ich habe") == nil)
        #expect(analyze("Empfiehl mir einen Krimi") == nil)
        #expect(analyze("Ich möchte mir die Präsentation anschauen") == nil)
        #expect(analyze("Ich möchte die Leichtathletik schauen") == nil)
        #expect(analyze("Ich möchte ein Drama schauen") == nil) // Drama ist mehrdeutig (Theater)
        #expect(FilmQuestion.mightBeFilmQuestion("Ich möchte eine Komödie schauen", inFilmConversation: false))
    }

    /// Weitere Stimmungen, „was … schauen“, Lesen, und wann „In deinen Filmen suchen“ erscheint.
    @Test func recognizesSomethingToWatchAndKeepsBooksApart() throws {
        let dark = try #require(analyze("Ich möchte was düsteres schauen."))
        #expect(dark.genres == ["Horror", "Krimi", "Mystery", "Thriller"] && dark.anyGenre)
        #expect(analyze("Something dark to watch?")?.genres == ["Horror", "Krimi", "Mystery", "Thriller"])
        #expect(analyze("Ich will einen Feel-Good-Film schauen")?.genres == ["Komödie", "Liebesfilm"]) // Familie fehlt im Test
        #expect(analyze("Ich möchte was Nachdenkliches gucken")?.genres == ["Drama"])
        let weird = try #require(analyze("Something weird to watch tonight"))
        #expect(weird.genres.isEmpty && weird.wish == "weird")
        let melancholic = try #require(analyze("Ich möchte was Melancholisches schauen"))
        #expect(melancholic.wish == "melancholisches")
        #expect(analyze("Ich möchte was schauen") != nil)
        // Ein Thema ist kein Wunsch; Dokumente, die man sich ansieht, sind keine Filme.
        #expect(analyze("Ich möchte mir was zu Scrum anschauen") == nil)
        #expect(analyze("Ich möchte mir die Action Items anschauen") == nil)
        // Lesen: Bücher – außer mit Filmwort.
        #expect(analyze("Ich möchte einen spannenden Krimi lesen") == nil)
        #expect(analyze("Welche Krimi-Bücher habe ich?") == nil)
        #expect(analyze("Welche Filme nach Romanen habe ich?") != nil)
        // Erzwungen („In deinen Filmen suchen“): immer eine Filmfrage.
        #expect(analyze("Welche Krimis habe ich?") == nil)
        let forced = try #require(FilmQuestion.analyze("Welche Krimis habe ich?", vocabulary: Self.vocabulary, forced: true))
        #expect(forced.genres == ["Krimi"] && forced.wantsOverview == true)

        #expect(FilmQuestion.couldMeanFilms("Welche Krimis habe ich in meiner Sammlung?"))
        #expect(FilmQuestion.couldMeanFilms("Empfiehl mir eine Komödie"))
        #expect(FilmQuestion.couldMeanFilms("Which thrillers do I have?"))
        #expect(!FilmQuestion.couldMeanFilms("Welche Krimis habe ich als Buch?"))
        #expect(!FilmQuestion.couldMeanFilms("Welche Krimi-Filme habe ich?")) // schon eine Filmfrage
        #expect(!FilmQuestion.couldMeanFilms("Was habe ich zum Thema Krieg?"))
        #expect(!FilmQuestion.couldMeanFilms("Welche Action Items habe ich?"))
        #expect(!FilmQuestion.couldMeanFilms("Welche Familienfotos habe ich?"))
        #expect(!FilmQuestion.couldMeanFilms("Was ist ein Krimi?")) // keine Frage nach Bestand oder Empfehlung
    }

    /// „klassische Filme“ meint die besten (nach Bewertung) – „klassische Musik“ bleibt ein Musik-Genre.
    @Test func classicFilmsMeanTheBest() throws {
        let classic = try #require(analyze("Empfiehl mir drei klassische Science-Fiction-Filme"))
        #expect(classic.wantsBest == true)
        #expect(classic.genres == ["Science Fiction"])
        #expect(classic.wish.isEmpty)
        #expect(analyze("Recommend some classic sci-fi movies")?.wantsBest == true)
        #expect(analyze("Ich möchte klassische Musik hören") == nil)
    }

    // MARK: Auswahl

    @Test func matchesGenresPeopleYearsAndSkipsFilmsWithoutDetails() {
        func titles(_ request: FilmRequest) -> Set<String> {
            Set(FilmCandidates.matching(Self.films, request: request).map(\.title))
        }
        #expect(titles(FilmRequest(genres: ["Science Fiction"])) == ["Krieg der Sterne", "2001: Odyssee im Weltraum", "Blade Runner"])
        // Mehrere Genres: alle – mit „oder“: eines genügt.
        #expect(titles(FilmRequest(genres: ["Action", "Komödie"])) == ["Blues Brothers"])
        #expect(titles(FilmRequest(genres: ["Horror", "Kriegsfilm"], anyGenre: true)) == ["Shining", "Der Soldat James Ryan"])
        #expect(titles(FilmRequest(people: ["Harrison Ford"])) == ["Krieg der Sterne", "Blade Runner"])
        #expect(titles(FilmRequest(people: ["Stanley Kubrick"])) == ["2001: Odyssee im Weltraum", "Shining"])
        // Jahrzehnt ohne Genre: auch Filme ohne TMDb.
        #expect(titles(FilmRequest(firstYear: 2000, lastYear: 2009)) == ["Die fabelhafte Welt der Amélie"])
        #expect(FilmCandidates.matching(Self.films, request: FilmRequest(genres: ["Drama"]), excluding: [4, 6, 7, 8]).map(\.title)
            == ["Der Soldat James Ryan"])
    }

    @Test func selectsBestByRatingAndAllForInventory() {
        var generator = SystemRandomNumberGenerator()
        let best = FilmCandidates.selection(Self.films, request: FilmRequest(wantsBest: true), using: &generator)
        #expect(best.first?.title == "Forrest Gump")
        let people = FilmCandidates.selection(
            FilmCandidates.matching(Self.films, request: FilmRequest(people: ["Tom Hanks"])),
            request: FilmRequest(people: ["Tom Hanks"]), using: &generator
        )
        #expect(people.map(\.title) == ["Forrest Gump", "Der Soldat James Ryan"]) // chronologisch

        let many = (1...300).map { Self.film(Int64($0 + 100), "Film \($0)", year: 1990, genres: ["Drama"]) }
        #expect(FilmCandidates.selection(many, request: FilmRequest(), using: &generator).count == FilmCandidates.maxCandidates)
        #expect(FilmCandidates.selection(many, request: FilmRequest(wantsOverview: true), using: &generator).count
            == FilmCandidates.maxCandidatesForAll)
        // Zeichenbudget: Erst Kurzzeilen, dann vorne abschneiden – mindestens ein Film.
        let full = FilmCandidates.lines(for: Self.films)
        #expect(full.count == Self.films.count && full[0].line.contains("mit Mark Hamill"))
        let compact = FilmCandidates.lines(for: Self.films, budget: 1_000)
        #expect(compact.count == Self.films.count)
        #expect(compact[0].line == "Krieg der Sterne (1977) · Abenteuer, Action, Science Fiction · Regie: George Lucas · Bewertung 8.2")
        let cut = FilmCandidates.lines(for: Self.films, budget: 300)
        #expect(cut.count >= 1 && cut.count < Self.films.count)
        #expect(FilmCandidates.lines(for: Self.films, budget: 10).count == 1)
        // Reihenfolge der Bedeutungssuche bleibt.
        let ranked = FilmCandidates.selection(Array(Self.films.reversed()), request: FilmRequest(), ranked: true, using: &generator)
        #expect(ranked.first?.title == "Blues Brothers")
    }

    @Test func writesLinesOverviewAndPrompt() {
        let starWars = Self.films[0]
        #expect(starWars.line == "Krieg der Sterne (1977) · engl. Star Wars · Abenteuer, Action, Science Fiction · Regie: George Lucas · mit Mark Hamill, Harrison Ford, Carrie Fisher · \(MediaProfile.durationText(121 * 60)) · Bewertung 8.2")
        #expect(Self.films[9].line == "Die fabelhafte Welt der Amélie (2001)")

        let source = ChatSource(number: 1, path: starWars.path, location: nil, text: starWars.line, score: 0)
        let row = FilmPrompt.titleAndGenres(of: source)
        #expect(row.title == "Krieg der Sterne (1977)")
        #expect(row.genres == "Abenteuer, Action, Science Fiction")

        let overview = FilmCandidates.overview(of: Self.films)
        #expect(overview.contains("1990er: 4"))
        #expect(overview.contains("Häufigste Regie: Ridley Scott (2), Stanley Kubrick (2)"))
        #expect(overview.contains("Ohne Angaben zu Genre und Regie: 1"))

        let message = FilmPrompt.contextMessage(
            question: "Welche Science Fiction Filme habe ich?", sources: [source], matchCount: 3,
            request: FilmRequest(genres: ["Science Fiction"], count: 2), overview: "Filme je Jahrzehnt: 1970er: 1",
            languageInstruction: "Antworte auf Deutsch."
        )
        #expect(message.hasPrefix("Insgesamt passen 3 Filme der Sammlung. Hier eine Auswahl von 1 (gewünscht: 2 Vorschläge):\n[1] Krieg der Sterne (1977)"))
        #expect(message.contains("Übersicht über alle 3 passenden Filme"))
        #expect(message.hasSuffix("Frage: Welche Science Fiction Filme habe ich?\nAntworte auf Deutsch."))
    }

    @Test func buildsFilmCollectionInListOrderWithoutDuplicatesOrAlbums() {
        func source(_ number: Int, _ path: String) -> ChatSource {
            ChatSource(number: number, path: path, location: nil, text: "x", score: 0)
        }
        let byPath: [String: MediaCollectionCandidate] = [
            "/f/alien": MediaCollectionCandidate(itemKey: "film|tmdb:348", title: "Alien", year: 1979, artwork: "a.jpg"),
            "/f/alien-de": MediaCollectionCandidate(itemKey: "film|tmdb:348", title: "Alien", year: 1979),
            "/f/brazil": MediaCollectionCandidate(itemKey: "film|tmdb:68", title: "Brazil", year: 1985),
            "/m/album": MediaCollectionCandidate(itemKey: "album|x|y", title: "Y", artist: "X"),
        ]
        let sources = [source(3, "/f/brazil"), source(1, "/f/alien"), source(2, "/f/alien-de"), source(4, "/m/album"),
                       source(5, "/f/unknown")]
        let films = FilmCollectionBuilder.candidates(sources, byPath: byPath)
        #expect(films.map(\.title) == ["Brazil", "Alien"]) // Reihenfolge der Liste, ein Film nur einmal, kein Album
        #expect(films.allSatisfy { $0.kind == .films && !$0.isSong })

        let many = (1...200).map { source($0, "/f/\($0)") }
        let all = Dictionary(uniqueKeysWithValues: (1...200).map {
            ("/f/\($0)", MediaCollectionCandidate(itemKey: "film|tmdb:\($0)", title: "F\($0)"))
        })
        #expect(FilmCollectionBuilder.candidates(many, byPath: all).count == FilmCollectionBuilder.maxFilms)
        #expect(MusicPlaylistBuilder.playlistName(for: "Welche Science Fiction Filme habe ich?") == "Welche Science Fiction Filme habe ich")
    }

    // MARK: Gespräch und Speichern

    @Test func contextAndStoreKeepFilmAnswers() async throws {
        let info = FilmAnswerInfo(request: FilmRequest(genres: ["Western"], firstYear: 1960, lastYear: 1969), matchCount: 12)
        let turns = [
            ChatTurn(role: .user, text: "Western aus den 60ern?"),
            ChatTurn(role: .assistant, text: "Ein Klassiker [2].", sources: [
                ChatSource(number: 1, path: "/f/1", location: nil, text: "A", score: 0),
                ChatSource(number: 2, path: "/f/2", location: nil, text: "B", score: 0),
            ], film: info),
        ]
        let context = FilmContext(turns: turns)
        #expect(context.request == info.request)
        #expect(context.recommendedPaths == ["/f/2"])
        #expect(MusicContext(turns: turns).request == nil)
        #expect(turns[1].isMediaAnswer)

        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try ChatStore(url: dir.url.appending(path: "chats.sqlite"))
        let chatID = UUID()
        try await store.createChat(id: chatID, title: "Filme", scope: .all)
        try await store.saveTurn(turns[1], in: chatID, position: 0)
        let loaded = try await store.turns(in: chatID)
        #expect(loaded.first?.film == info)
        #expect(loaded.first?.music == nil)
    }
}

/// Nur auf Wunsch (`MACCORTEX_MUSIC_INDEX=<Kopie von index.sqlite>`): Filmfragen an echten Daten.
@Suite("Filme im Chat – echter Index", .enabled(if: ProcessInfo.processInfo.environment["MACCORTEX_MUSIC_INDEX"] != nil))
struct RealIndexFilmTests {
    @Test func printsCandidatesForTypicalQuestions() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["MACCORTEX_MUSIC_INDEX"])
        let store = try IndexStore(url: URL(fileURLWithPath: path))
        let films = try await store.chatFilms()
        let vocabulary = FilmCandidates.vocabulary(films)
        print("FILME:", films.count, "mit TMDb:", films.filter { $0.tmdb != nil }.count, "Genres:", vocabulary.genres.sorted())
        let questions = [
            "Welche Science Fiction Filme habe ich?",
            "Welche Filme von Kubrick habe ich?",
            "Zeig mir Actionfilme aus den 90ern",
            "Which comedies movies do I have?",
            "Empfiehl mir einen spannenden Film für heute Abend",
            "Ich möchte eine Komödie schauen.",
            "Ich möchte was zum Schmunzeln schauen",
            "Something scary to watch tonight?",
            "Ich möchte mir die Notizen zur Familie ansehen",
            "Ich möchte was düsteres schauen.",
            "Something weird to watch tonight",
            "What are the best movies with Tom Hanks?",
            "Welche Western-Filme habe ich?",
            "Recommend a good war movie",
            "Welche Filme habe ich?",
            "Was steht in den Dokumenten zum Filmprojekt?",
            "Welche Filmmusik habe ich?",
            "Where is my tax return?",
        ]
        var counts: [String: Int] = [:]
        var chosenCounts: [String: Int] = [:]
        for question in questions {
            guard let request = FilmQuestion.analyze(question, vocabulary: vocabulary) else {
                print("FILM? nein ·", question)
                continue
            }
            let matches = FilmCandidates.matching(films, request: request)
            var generator = SystemRandomNumberGenerator()
            let chosen = FilmCandidates.lines(for: FilmCandidates.selection(matches, request: request, using: &generator))
            counts[question] = matches.count
            chosenCounts[question] = chosen.count
            let characters = chosen.map(\.line.count).reduce(0, +)
            print("FILM ·", question, "→", request.genres, request.people, request.firstYear as Any, "wish:", request.wish,
                  "·", matches.count, "passend,", chosen.count, "vorgelegt,", characters, "Zeichen")
            for entry in chosen.prefix(3) { print("    ", entry.line) }
        }
        #expect(counts["Welche Science Fiction Filme habe ich?"] == 122)
        #expect(chosenCounts["Welche Science Fiction Filme habe ich?"] == 122) // alle, in Kurzform
        #expect(chosenCounts.values.allSatisfy { $0 > 0 })
        #expect(counts["Welche Filme von Kubrick habe ich?"] ?? 0 > 0)
        #expect(counts["Was steht in den Dokumenten zum Filmprojekt?"] == nil)
        #expect(counts["Welche Filmmusik habe ich?"] == nil)
        #expect(counts["Where is my tax return?"] == nil)
        #expect(counts["Ich möchte eine Komödie schauen."] ?? 0 > 100)
        #expect(counts["Ich möchte was zum Schmunzeln schauen"] ?? 0 > 100)
        #expect(counts["Ich möchte mir die Notizen zur Familie ansehen"] == nil)
    }
}
