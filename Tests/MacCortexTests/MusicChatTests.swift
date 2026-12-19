import Foundation
import Testing
@testable import MacCortex

/// Vorhersagbarer Zufall für die Mischung der Kandidaten.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

@Suite("Musik im Chat")
struct MusicChatTests {
    private static func album(
        _ id: Int64, _ artist: String?, _ title: String, year: Int? = nil, genre: String? = nil
    ) -> MusicAlbum {
        MusicAlbum(itemID: id, title: title, artist: artist, year: year, genre: genre, path: "/m/\(id)")
    }

    private static let albums = MusicCandidates.prepared([
        album(1, "Saxon", "Wheels Of Steel", year: 1980, genre: "Heavy Metal"),
        album(2, "Saxon", "Strong Arm Of The Law", year: 1980, genre: "Heavy Metal"),
        album(3, "Saxon", "Denim And Leather", year: 1981, genre: "Heavy Metal"),
        album(4, "Saxon", "Crusader", year: 1984, genre: "Heavy Metal"),
        album(5, "Saxon", "The Eagle Has Landed - Live", year: 1982, genre: "Heavy Metal"),
        album(6, "Judas Priest", "British Steel", year: 1980, genre: "Heavy Metal"),
        album(7, "Judas Priest", "Painkiller", year: 1990),                       // ohne Genre → vom Künstler
        album(8, "Judas Priest", "The Essential Judas Priest", year: 2006, genre: "Heavy Metal"),
        album(9, "Depeche Mode", "Violator", year: 1990, genre: "Synthpop/New Wave"),
        album(10, "Joy Division", "Closer", year: 1980, genre: "Post-Punk, New Wave"),
        album(11, "Motörhead", "Ace Of Spades", year: 1980, genre: "Heavy Metal"),
        album(12, "Various Artists", "Metal Hits", year: 1999, genre: "Heavy Metal"),
        album(13, "Miles Davis", "Kind Of Blue", year: 1959, genre: "Jazz")
    ])
    private static let vocabulary = MusicCandidates.vocabulary(albums)

    // MARK: Erkennen

    @Test func recognizesSuggestionsWithGenreAndCount() throws {
        let request = try #require(MusicQuestion.analyze(
            "Kannst du mir die 3 empfehlenswertesten Heavy Metal Alben aus meiner Sammlung vorschlagen?",
            vocabulary: Self.vocabulary
        ))
        #expect(request.genres == ["heavy metal"])
        #expect(request.count == 3)
        #expect(request.artists.isEmpty)
        #expect(request.wish.isEmpty)
    }

    @Test func recognizesListeningWishes() throws {
        let request = try #require(MusicQuestion.analyze("Ich würde heute gerne New Wave oder Post Punk hören", vocabulary: Self.vocabulary))
        #expect(request.genres == ["new wave", "post punk"])
        let jazz = try #require(MusicQuestion.analyze("Ich hätte Lust auf Jazz", vocabulary: Self.vocabulary))
        #expect(jazz.genres == ["jazz"])
        let postpunk = try #require(MusicQuestion.analyze("Empfiehl mir was aus dem Postpunk", vocabulary: Self.vocabulary))
        #expect(postpunk.genres == ["post punk"])
    }

    @Test func recognizesArtistsDecadesAndLive() throws {
        let artist = try #require(MusicQuestion.analyze("Was habe ich von Depeche Mode?", vocabulary: Self.vocabulary))
        #expect(artist.artists == ["Depeche Mode"])
        let umlaut = try #require(MusicQuestion.analyze("Alben von Motörhead", vocabulary: Self.vocabulary))
        #expect(umlaut.artists == ["Motörhead"])
        let plain = try #require(MusicQuestion.analyze("Alben von Motorhead", vocabulary: Self.vocabulary))
        #expect(plain.artists == ["Motörhead"])
        let decade = try #require(MusicQuestion.analyze("Welche Alben aus den 80ern habe ich?", vocabulary: Self.vocabulary))
        #expect(decade.firstYear == 1980 && decade.lastYear == 1989)
        let words = try #require(MusicQuestion.analyze("Musik aus den Neunzigern", vocabulary: Self.vocabulary))
        #expect(words.firstYear == 1990)
        let live = try #require(MusicQuestion.analyze("Gibt es Live-Alben von Saxon?", vocabulary: Self.vocabulary))
        #expect(live.includesLive && live.artists == ["Saxon"])
        let wish = try #require(MusicQuestion.analyze("Schlag mir Musik für etwas Düsteres vor", vocabulary: Self.vocabulary))
        #expect(wish.wish == "duesteres")
    }

    @Test func ignoresDocumentQuestions() {
        #expect(MusicQuestion.analyze("Wo ist die Rechnung für die Musikanlage?", vocabulary: Self.vocabulary) == nil)
        #expect(MusicQuestion.analyze("Wie hoch war meine Steuererstattung 2023?", vocabulary: Self.vocabulary) == nil)
        #expect(MusicQuestion.analyze("Was steht im Vertrag zur Band?", vocabulary: Self.vocabulary) == nil)
        #expect(MusicQuestion.analyze("Was findest du zu Kanban?", vocabulary: Self.vocabulary) == nil)
    }

    @Test func followUpsInheritTheWish() throws {
        let previous = MusicRequest(genres: ["heavy metal"], count: 3)
        #expect(MusicQuestion.isFollowUp("Noch andere?"))
        #expect(MusicQuestion.isFollowUp("Hast du noch was Ruhigeres aus der Richtung?"))
        let more = try #require(MusicQuestion.analyze("Noch andere?", vocabulary: Self.vocabulary, previous: previous, isFollowUp: true))
        #expect(more.genres == ["heavy metal"])
        let switched = try #require(MusicQuestion.analyze("Und was von Joy Division?", vocabulary: Self.vocabulary, previous: previous, isFollowUp: true))
        #expect(switched.artists == ["Joy Division"] && switched.genres.isEmpty)
        // Ohne vorige Musik-Antwort ist „Noch andere?“ keine Musikfrage.
        #expect(MusicQuestion.analyze("Noch andere?", vocabulary: Self.vocabulary) == nil)
    }

    // MARK: Kandidaten

    @Test func genresAreSplitAndInheritedFromArtist() throws {
        let painkiller = try #require(Self.albums.first { $0.itemID == 7 })
        #expect(painkiller.terms == ["heavy metal"])
        let closer = try #require(Self.albums.first { $0.itemID == 10 })
        #expect(closer.terms == ["post punk", "new wave"])
    }

    @Test func matchingRespectsGenreLiveCompilationsYearsAndExclusions() {
        let metal = MusicCandidates.matching(Self.albums, request: MusicRequest(genres: ["heavy metal"]), genreTerms: ["heavy metal"])
        let ids = Set(metal.map(\.itemID))
        #expect(ids.contains(7))                       // Genre vom Künstler
        #expect(!ids.contains(5) && !ids.contains(8))  // Live, Best-of
        #expect(!ids.contains(12))                     // Various Artists
        #expect(ids == [1, 2, 3, 4, 6, 7, 11])

        // „Punk“ passt auch auf „Post Punk“.
        #expect(MusicCandidates.matching(Self.albums, request: MusicRequest(), genreTerms: ["punk"]).map(\.itemID) == [10])

        var live = MusicRequest(artists: ["Saxon"])
        live.includesLive = true
        #expect(MusicCandidates.matching(Self.albums, request: live, genreTerms: []).contains { $0.itemID == 5 })

        let eighties = MusicRequest(firstYear: 1980, lastYear: 1989)
        #expect(!MusicCandidates.matching(Self.albums, request: eighties, genreTerms: []).contains { $0.itemID == 9 })

        let again = MusicCandidates.matching(Self.albums, request: MusicRequest(), genreTerms: ["heavy metal"], excluding: [1, 6])
        #expect(!again.contains { $0.itemID == 1 || $0.itemID == 6 })
    }

    @Test func diversificationCapsArtistsAndKeepsArtistQueriesChronological() {
        // Viele passende Alben (20 Künstler × 5): höchstens 3 je Künstler, erste Runde je Künstler eins.
        let many = MusicCandidates.prepared((0..<100).map { index in
            Self.album(Int64(1000 + index), "Band \(index % 20)", "Album \(index)", year: 1980 + index % 10, genre: "Rock")
        })
        var generator = SeededGenerator(state: 42)
        let chosen = MusicCandidates.diversified(many, request: MusicRequest(), using: &generator)
        #expect(chosen.count == MusicCandidates.maxCandidates)
        #expect(Dictionary(grouping: chosen, by: { $0.artist ?? "" }).values.allSatisfy { $0.count <= MusicCandidates.maxPerArtist })
        #expect(Set(chosen.prefix(20).compactMap(\.artist)).count == 20)
        // Wenige passende Alben: alle.
        let metal = MusicCandidates.matching(Self.albums, request: MusicRequest(), genreTerms: ["heavy metal"])
        #expect(MusicCandidates.diversified(metal, request: MusicRequest(), using: &generator).count == metal.count)

        let saxon = MusicCandidates.matching(Self.albums, request: MusicRequest(artists: ["Saxon"]), genreTerms: [])
        let byYear = MusicCandidates.diversified(saxon, request: MusicRequest(artists: ["Saxon"]), using: &generator)
        #expect(byYear.map(\.itemID) == [2, 1, 3, 4])
    }

    @Test func shorterGenreTermsInsideLongerOnesAreDropped() throws {
        let albums = MusicCandidates.prepared(Self.albums + [
            Self.album(20, "Ramones", "Ramones", year: 1976, genre: "Punk"),
            Self.album(21, "Ultravox", "Vienna", year: 1980, genre: "Wave")
        ])
        let request = try #require(MusicQuestion.analyze(
            "Ich würde heute gerne New Wave oder Post Punk hören", vocabulary: MusicCandidates.vocabulary(albums)
        ))
        #expect(request.genres == ["new wave", "post punk"])
    }

    @Test func bestQuestionsGetAllMatchingAlbums() throws {
        let request = try #require(MusicQuestion.analyze("Was sind die besten Heavy Metal Alben?", vocabulary: Self.vocabulary))
        #expect(request.wantsBest == true)
        let metal = MusicCandidates.matching(Self.albums, request: request, genreTerms: Set(request.genres))
        var generator = SeededGenerator(state: 7)
        let chosen = MusicCandidates.diversified(metal, request: request, using: &generator)
        #expect(chosen.count == metal.count)                            // alle, nicht nur 3 je Künstler
        #expect(chosen.filter { $0.artist == "Saxon" }.count == 4)
        #expect(chosen.first?.artist == "Judas Priest")                 // nach Künstler sortiert
        #expect(MusicQuestion.analyze("Ich würde gern New Wave hören", vocabulary: Self.vocabulary)?.wantsBest == nil)
    }

    @Test func semanticTermsUseThresholds() {
        #expect(MusicCandidates.semanticTerms(similarities: ["hard rock": 0.77, "heavy metal": 0.74, "soft rock": 0.67]) == ["hard rock", "heavy metal"])
        #expect(MusicCandidates.semanticTerms(similarities: ["dark wave": 0.62, "mystic": 0.60, "gothic": 0.59]) == ["dark wave", "mystic"])
        #expect(MusicCandidates.semanticTerms(similarities: ["meditation": 0.55, "easy listening": 0.55]).isEmpty)
    }

    // MARK: Nachbesserungen nach dem ersten Test

    private static let vocabularyWithPop = MusicCandidates.vocabulary(MusicCandidates.prepared(albums + [
        album(30, "Phil Collins", "Face Value", year: 1981, genre: "Pop, Rock"),
        album(31, "Karajan", "Beethoven 9", year: 1977, genre: "Classical")
    ]))

    @Test func threeDigitCitationsAreRecognized() {
        #expect(ChatPrompt.citedNumbersInOrder(in: "**[127] Metallica** … [66] … [146]") == [127, 66, 146])
    }

    @Test func decadeWithSuggestionIsMusic() throws {
        let request = try #require(MusicQuestion.analyze(
            "Kannst du mir etwas Ruhiges aus den Achtzigern empfehlen?", vocabulary: Self.vocabularyWithPop
        ))
        #expect(request.firstYear == 1980)
        #expect(request.wish == "ruhiges")
    }

    @Test func musicConversationStaysMusic() throws {
        let question = "Ich hatte weniger an Klassik gedacht, sondern etwas ruhiges aus Pop oder Rock"
        // Ohne vorige Musik-Antwort: keine Musikfrage (kein Musik- oder Vorschlagswort).
        #expect(MusicQuestion.analyze(question, vocabulary: Self.vocabularyWithPop) == nil)
        let previous = MusicRequest(wish: "ruhiges", firstYear: 1980, lastYear: 1989)
        let request = try #require(MusicQuestion.analyze(
            question, vocabulary: Self.vocabularyWithPop, previous: previous, isFollowUp: false
        ))
        #expect(request.genres == ["classical", "pop", "rock"])
        #expect(request.firstYear == 1980)
        // Ohne Bezug zur Musik bleibt eine Frage auch im Musik-Gespräch eine Dokumentfrage.
        #expect(MusicQuestion.analyze("Wie hoch war meine Steuererstattung?", vocabulary: Self.vocabularyWithPop,
                                      previous: previous, isFollowUp: false) == nil)
    }

    @Test func germanGenreWordsMapToTags() throws {
        let request = try #require(MusicQuestion.analyze("Ich möchte Klassik hören", vocabulary: Self.vocabularyWithPop))
        #expect(request.genres == ["classical"])
        #expect(request.wish.isEmpty)
    }

    @Test func inventoryQuestionsGetAllAlbumsAndAnOverview() throws {
        let request = try #require(MusicQuestion.analyze("Welche Alben aus den 80ern habe ich?", vocabulary: Self.vocabulary))
        #expect(request.wantsOverview == true)
        let matches = MusicCandidates.matching(Self.albums, request: request, genreTerms: [])
        var generator = SeededGenerator(state: 3)
        let chosen = MusicCandidates.diversified(matches, request: request, using: &generator)
        #expect(chosen.count == matches.count)
        #expect(chosen.map(\.year) == chosen.map(\.year).sorted { ($0 ?? 0) < ($1 ?? 0) })
        let overview = MusicCandidates.overview(of: matches, request: request)
        #expect(overview.contains("Alben je Jahr: 1980: 5, 1981: 1, 1984: 1"))
        #expect(overview.contains("Häufigste Künstler: Saxon (4)"))
        #expect(MusicCandidates.isCompilation(Self.album(40, "Ideal", "Eitel Optimal: Das Beste")))
    }

    // MARK: Prompt und Verlauf

    @Test func promptListsCandidatesWithNumbers() {
        let sources = Self.albums.prefix(2).enumerated().map { offset, album in
            ChatSource(number: offset + 1, path: album.path, location: nil, text: album.line, score: 0)
        }
        let message = MusicPrompt.contextMessage(
            question: "Heavy Metal?", sources: sources, matchCount: 188, request: MusicRequest(count: 3)
        )
        #expect(message.contains("Insgesamt passen 188 Alben der Sammlung. Hier eine Auswahl von 2"))
        #expect(message.contains("gewünscht: 3"))
        #expect(message.contains("[1] Saxon – Wheels Of Steel (1980) · Heavy Metal"))
        #expect(message.hasSuffix("Frage: Heavy Metal?"))
        #expect(MusicPrompt.systemPrompt.contains("Nenne kein Album und keinen Song, der nicht in der Liste steht"))
    }

    @Test func contextCollectsRecommendedAlbums() {
        let info = MusicAnswerInfo(request: MusicRequest(genres: ["heavy metal"]), matchCount: 7)
        let sources = [
            ChatSource(number: 1, path: "/m/1", location: nil, text: "", score: 0),
            ChatSource(number: 2, path: "/m/2", location: nil, text: "", score: 0)
        ]
        let turns = [
            ChatTurn(role: .user, text: "Heavy Metal?"),
            ChatTurn(role: .assistant, text: "Wheels of Steel [2]", sources: sources, music: info)
        ]
        let context = MusicContext(turns: turns)
        #expect(context.request == info.request)
        #expect(context.recommendedPaths == ["/m/2"])
        #expect(ChatPrompt.citedNumbersInOrder(in: "A [3], B [1][3], C [2]") == [3, 1, 2])
    }

    @Test func chatStoreKeepsMusicAnswers() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try ChatStore(url: dir.url.appending(path: "chats.sqlite"))
        let chatID = UUID()
        try await store.createChat(id: chatID, title: "Musik", scope: .all)
        let info = MusicAnswerInfo(request: MusicRequest(genres: ["new wave"], firstYear: 1980, lastYear: 1989), matchCount: 42)
        try await store.saveTurn(ChatTurn(role: .assistant, text: "…", music: info), in: chatID, position: 0)
        let loaded = try await store.turns(in: chatID)
        #expect(loaded.first?.music == info)
    }
}

/// Erkennung auf Deutsch und Englisch: Suchen/Bestand, Sampler, Künstler ohne Artikel.
@Suite("Musik im Chat – Erkennung DE/EN")
struct MusicQuestionLanguageTests {
    private static func album(
        _ id: Int64, _ artist: String?, _ title: String, year: Int? = nil, genre: String? = nil
    ) -> MusicAlbum {
        MusicAlbum(itemID: id, title: title, artist: artist, year: year, genre: genre, path: "/m/\(id)")
    }

    private static let albums = MusicCandidates.prepared([
        album(1, "The Smiths", "The Queen Is Dead", year: 1986, genre: "Indie Rock, Post-Punk"),
        album(2, "The Smiths", "Meat Is Murder", year: 1985),
        album(3, "Die Ärzte", "Planet Punk", year: 1995, genre: "Deutschrock, Punk"),
        album(4, "The Police", "Synchronicity", year: 1983, genre: "Rock, New Wave"),
        album(5, "The Clash", "London Calling", year: 1979, genre: "Punk"),
        album(6, "Various Artists", "Riot City Records", year: 1982, genre: "Punk, Indie"),
        album(7, "Various Artists", "No Thanks! The '70s Punk Rebellion", year: 2003),
        album(8, "Various Artists", "Kuschelrock 5", year: 1991),
        album(9, "Various Artists", "Ambient Dreams", year: 1995, genre: "Meditation"),
        album(10, "Compilations", "Party Hits 2000", year: 2000),
        album(11, "The Who", "Tommy", year: 1969, genre: "Rock"),
        album(12, "Saxon", "Wheels Of Steel", year: 1980, genre: "Heavy Metal"),
        album(13, "Ideal", "Bi Nuu", year: 1982, genre: "Other"),
        album(14, "Editors", "Papillon (Single)", year: 2009, genre: "Post-Punk"),
        album(15, "The Smiths", "Singles", year: 1995, genre: "Indie Rock"),
        album(16, "Iggy Pop", "Lust For Life - The Best Of", year: 2005, genre: "Punk"),
        album(17, "Alien Sex Fiend", "The Single Collection 1983-1987", year: 1988, genre: "Gothic Punk"),
        album(18, "Trio", "Bum Bum (Maxi-Version)", year: 1983, genre: "Punk")
    ])
    private static let vocabulary = MusicCandidates.vocabulary(albums)

    private func analyze(_ question: String) -> MusicRequest? {
        MusicQuestion.analyze(question, vocabulary: Self.vocabulary)
    }

    // MARK: Suchen und Bestand

    @Test func lookupQuestionsWithGenreAreMusic() throws {
        let german = try #require(analyze("Welche Punk Compilations findest du in meiner Sammlung?"))
        #expect(german.genres == ["punk"])
        #expect(german.onlyCompilations == [.samplers] && german.includesCompilations)
        #expect(german.wantsOverview == true)
        #expect(german.wish.isEmpty)

        let english = try #require(analyze("What punk compilations can you find in my collection?"))
        #expect(english.genres == ["punk"] && english.onlyCompilations == [.samplers])
        #expect(english.wish.isEmpty)

        let withoutMusicWord = try #require(analyze("What punk do you find in my collection?"))
        #expect(withoutMusicWord.genres == ["punk"] && withoutMusicWord.onlyCompilations == nil)
        #expect(withoutMusicWord.wish.isEmpty)

        let germanThere = try #require(analyze("Gibt es Heavy Metal in meiner Sammlung?"))
        #expect(germanThere.genres == ["heavy metal"])
        let englishThere = try #require(analyze("Is there any heavy metal?"))
        #expect(englishThere.genres == ["heavy metal"])
        #expect(try #require(analyze("Such mir Punk raus")).genres == ["punk"])
    }

    @Test func samplerWordsAreMusic() throws {
        #expect(try #require(analyze("Welche Sampler habe ich?")).onlyCompilations == [.samplers])
        #expect(try #require(analyze("Show me some samplers from the 90s")).firstYear == 1990)
    }

    @Test func lookupQuestionsWithoutClearMusicStayDocuments() {
        // Genres, die auch Dokumentthemen sind, reichen beim Suchen nicht.
        #expect(analyze("Was findest du zu Meditation?") == nil)
        #expect(analyze("What do you find about meditation?") == nil)
        #expect(analyze("Gibt es was zur Party?") == nil)
        // Jahr allein ist kein Hinweis auf Musik.
        #expect(analyze("Was findest du von 2023?") == nil)
        #expect(analyze("What can you find from 2023?") == nil)
        // Dokumentwörter, auch englische Mehrzahl.
        #expect(analyze("Find documents about punk") == nil)
        #expect(analyze("Can you find the police report?") == nil)
        #expect(analyze("Welche Berichte findest du über Punk?") == nil)
        // „Other“ ist kein Genre.
        #expect(analyze("Can you suggest other options?") == nil)
    }

    // MARK: Vorschlagswörter

    @Test func suggestWordFormsAreRecognized() throws {
        #expect(try #require(analyze("Welchen Punk empfiehlst du mir?")).genres == ["punk"])
        #expect(try #require(analyze("Was schlägst du an Heavy Metal vor?")).genres == ["heavy metal"])
        #expect(try #require(analyze("Welchen Punk empfiehlt MacCortex?")).genres == ["punk"])
        #expect(try #require(analyze("Which punk would you recommend?")).genres == ["punk"])
    }

    // MARK: Künstler ohne Artikel

    @Test func artistsWithoutArticle() throws {
        let songs = try #require(analyze("Welche Songs von The Smiths empfiehlst du mir?"))
        #expect(songs.artists == ["The Smiths"])
        let english = try #require(analyze("Which Smiths songs do you recommend?"))
        #expect(english.artists == ["The Smiths"])
        #expect(english.wish.isEmpty)
        let dative = try #require(analyze("Was habe ich von den Smiths?"))
        #expect(dative.artists == ["The Smiths"])
        let aerzte = try #require(analyze("Empfiehl mir ein Album der Ärzte"))
        #expect(aerzte.artists == ["Die Ärzte"])
        let english2 = try #require(analyze("Do I have anything by The Clash?"))
        #expect(english2.artists == ["The Clash"])
        #expect(english2.wish.isEmpty)
        // Zu kurz ohne Artikel („The Who“ → „who“).
        #expect(analyze("Who recommended this?")?.artists.contains("The Who") != true)
        // Ohne Musikbezug bleibt „Police“ ein Wort.
        #expect(analyze("Gibt es was zur Police?") == nil)
    }

    // MARK: Jahrzehnte

    @Test func englishDecadesWithApostrophe() throws {
        let request = try #require(analyze("Recommend some albums from the 80's"))
        #expect(request.firstYear == 1980 && request.lastYear == 1989)
        #expect(request.wish.isEmpty)
        let calm = try #require(analyze("Can you recommend something calm from the eighties?"))
        #expect(calm.firstYear == 1980 && calm.wish == "calm")
    }

    // MARK: Sampler

    @Test func compilationArtistsDoNotInheritAllGenres() throws {
        let rebellion = try #require(Self.albums.first { $0.itemID == 7 })
        #expect(rebellion.terms == ["punk"])                     // aus dem Titel
        let kuschelrock = try #require(Self.albums.first { $0.itemID == 8 })
        #expect(kuschelrock.terms.isEmpty)                       // „kuschelrock“ ist kein ganzes Wort „rock“
        let party = try #require(Self.albums.first { $0.itemID == 10 })
        #expect(party.terms.isEmpty)
        // Normale Künstler erben weiter.
        let meat = try #require(Self.albums.first { $0.itemID == 2 })
        #expect(meat.terms == ["indie rock", "post punk"])
    }

    @Test func onlyCompilationsWhenAskedForCompilations() throws {
        let request = try #require(analyze("Welche Punk Compilations findest du in meiner Sammlung?"))
        let matches = MusicCandidates.matching(Self.albums, request: request, genreTerms: Set(request.genres))
        #expect(Set(matches.map(\.itemID)) == [6, 7])
        // Ohne Sampler-Wort: keine Sampler, dafür alle Punk-Alben.
        let plain = try #require(analyze("Welche Punk-Alben habe ich?"))
        let albums = MusicCandidates.matching(Self.albums, request: plain, genreTerms: Set(plain.genres))
        #expect(Set(albums.map(\.itemID)) == [1, 2, 3, 5])
    }

    @Test func followUpKeepsCompilationWish() throws {
        let previous = try #require(analyze("Welche Punk Compilations findest du?"))
        let more = try #require(MusicQuestion.analyze(
            "Noch andere?", vocabulary: Self.vocabulary, previous: previous, isFollowUp: true
        ))
        #expect(more.onlyCompilations == [.samplers] && more.genres == ["punk"])
    }
}

extension MusicQuestionLanguageTests {
    private func ids(_ question: String) throws -> Set<Int64> {
        let request = try #require(analyze(question))
        return Set(MusicCandidates.matching(Self.albums, request: request, genreTerms: Set(request.genres)).map(\.itemID))
    }

    @Test func compilationKindsFromQuestion() throws {
        #expect(try #require(analyze("Welche Greatest Hits habe ich?")).onlyCompilations == [.bestOfs])
        #expect(try #require(analyze("Zeig mir Best-of-Alben mit Punk")).onlyCompilations == [.bestOfs])
        #expect(try #require(analyze("Show me some punk best ofs")).onlyCompilations == [.bestOfs])
        #expect(try #require(analyze("Welche Singles von Editors habe ich?")).onlyCompilations == [.singles])
        #expect(try #require(analyze("Which singles do I have?")).onlyCompilations == [.singles])
        // „the best of Saxon“ meint die besten Alben, nicht nur Best-ofs.
        let best = try #require(analyze("Recommend the best of Saxon"))
        #expect(best.onlyCompilations == nil && best.wantsBest == true)
        // „best“ allein lässt keine Best-ofs zu („the best punk albums“).
        let bestAlbums = try #require(analyze("What are the best punk albums?"))
        #expect(!bestAlbums.includesCompilations && bestAlbums.onlyCompilations == nil)
        #expect(bestAlbums.wish.isEmpty)
        // „a single album“ ist keine Frage nach Singles.
        #expect(try #require(analyze("Recommend a single punk album")).onlyCompilations == nil)
    }

    @Test func compilationKindsFilterAlbums() throws {
        // Sampler: nur Various Artists – keine Best-ofs, keine Singles.
        #expect(try ids("Welche Punk Compilations findest du in meiner Sammlung?") == [6, 7])
        // Best-ofs samt Singles-Sammlungen, keine einzelnen Singles, keine Sampler.
        #expect(try ids("Which punk greatest hits do I have?") == [16, 17])
        // Singles: einzelne Singles, Maxis und Singles-Sammlungen – keine Best-ofs.
        #expect(try ids("Welche Punk Singles habe ich?") == [14, 17, 18])
        #expect(try ids("Which singles by The Smiths do I have?") == [15])
        #expect(MusicCandidates.isSingle(Self.albums.first { $0.itemID == 14 }!))
        #expect(!MusicCandidates.isSingle(Self.albums.first { $0.itemID == 15 }!))
        #expect(!MusicCandidates.isSingle(Self.albums.first { $0.itemID == 17 }!))
        #expect(MusicCandidates.isSinglesCollection(Self.albums.first { $0.itemID == 17 }!))
        #expect(MusicCandidates.isSingle(Self.albums.first { $0.itemID == 18 }!))
        #expect(!MusicCandidates.isSingle(MusicCandidates.prepared([Self.album(40, "Kraftwerk", "Minimum-Maximum")])[0]))
        // Ohne solche Wörter: weder Best-ofs noch Singles noch Sampler.
        #expect(try ids("Welche Punk-Alben habe ich?") == [1, 2, 3, 5])
    }
}

/// „Kannst du mir alle auflisten?“ nach einer Musik-Antwort.
@Suite("Musik im Chat – alle auflisten")
struct MusicListAllTests {
    private static let albums = MusicCandidates.prepared([
        MusicAlbum(itemID: 1, title: "Greatest Hits", artist: "Queen", year: 1981, genre: "Rock", path: "/m/1"),
        MusicAlbum(itemID: 2, title: "Greatest Hits", artist: "Bruce Springsteen", year: 1995, genre: "Rock", path: "/m/2"),
        MusicAlbum(itemID: 3, title: "Scrum", artist: "Agile Band", year: 2001, genre: "Pop", path: "/m/3")
    ])
    private static let vocabulary = MusicCandidates.vocabulary(albums)
    private static let previous = MusicRequest(includesCompilations: true, onlyCompilations: [.bestOfs], wantsOverview: true)

    private func followUp(_ question: String) -> MusicRequest? {
        MusicQuestion.analyze(
            question, vocabulary: Self.vocabulary, previous: Self.previous, isFollowUp: MusicQuestion.isFollowUp(question)
        )
    }

    @Test func listAllFollowUpsStayMusic() throws {
        for question in [
            "Kannst du mir alle auflisten?", "Bitte vollständig", "Zeig mir alle", "Liste bitte alle auf",
            "Kannst du mir die komplette Liste zeigen?", "Can you list them all?", "Show me the full list",
            "List all of them, please", "Could you show me every one?"
        ] {
            #expect(MusicQuestion.isFollowUp(question), "\(question)")
            let request = try #require(followUp(question), "\(question)")
            #expect(request.listsAll == true, "\(question)")
            #expect(request.wantsOverview == true)
            #expect(request.onlyCompilations == [.bestOfs])
            #expect(request.wish.isEmpty, "\(question)")
        }
    }

    @Test func listAllWithContentIsANewQuestion() {
        #expect(!MusicQuestion.isFollowUp("Kannst du mir alle Notizen zu Kanban auflisten?"))
        #expect(followUp("Kannst du mir alle Notizen zu Kanban auflisten?") == nil)
        #expect(followUp("Can you list all my notes about kanban?") == nil)
        // Ohne vorige Musik-Antwort keine Musikfrage.
        #expect(MusicQuestion.analyze("Kannst du mir alle auflisten?", vocabulary: Self.vocabulary) == nil)
        // „listen“ (hören) heißt nicht „alle zeigen“.
        #expect(MusicQuestion.analyze("I want to listen to rock", vocabulary: Self.vocabulary)?.listsAll == nil)
    }

    @Test func listsAllIsNotInherited() throws {
        let all = try #require(followUp("Kannst du mir alle auflisten?"))
        let more = try #require(MusicQuestion.analyze("Noch andere?", vocabulary: Self.vocabulary, previous: all, isFollowUp: true))
        #expect(more.listsAll == nil)
        #expect(more.onlyCompilations == [.bestOfs])
    }

    @Test func promptAsksToListAll() {
        #expect(MusicPrompt.systemPrompt.contains("alle auflisten"))
    }
}

/// Liste mit Cover und ▶︎ unter einer Musik-Antwort.
@Suite("Musik im Chat – Albenliste")
struct MusicSourceSelectionTests {
    private static let sources = (1...12).map { ChatSource(number: $0, path: "/m/\($0)", location: nil, text: "Album \($0)", score: 0) }

    @Test func citedAlbumsInAnswerOrderWithoutDuplicates() {
        let selection = MusicSourceSelection(sources: Self.sources, cited: [4, 2, 4, 99], isFinal: true)
        #expect(selection.isCited)
        #expect(selection.albums.map(\.number) == [4, 2])
        #expect(!selection.hasMore)
    }

    @Test func finishedAnswerWithoutCitationsShowsMatchingAlbums() {
        let selection = MusicSourceSelection(sources: Self.sources, cited: [], isFinal: true)
        #expect(!selection.isCited)
        #expect(selection.albums.count == 12)
        #expect(selection.hasMore)
        #expect(selection.shown(expanded: false).map(\.number) == Array(1...8))
        #expect(selection.shown(expanded: true).count == 12)
    }

    @Test func answerInProgressWaitsForCitations() {
        let selection = MusicSourceSelection(sources: Self.sources, cited: [], isFinal: false)
        #expect(selection.albums.isEmpty)
        let growing = MusicSourceSelection(sources: Self.sources, cited: [3], isFinal: false)
        #expect(growing.albums.map(\.number) == [3])
    }

    @Test func manyCitationsShowFirstEight() {
        let selection = MusicSourceSelection(sources: Self.sources, cited: Array((1...10).reversed()), isFinal: true)
        #expect(selection.hasMore)
        #expect(selection.shown(expanded: false).map(\.number) == [10, 9, 8, 7, 6, 5, 4, 3])
    }
}

/// Songfragen: Erkennung, Titellisten, Prompt und die Songs in der Antwort.
@Suite("Musik im Chat – Songs")
struct MusicSongTests {
    private static func album(
        _ id: Int64, _ artist: String?, _ title: String, year: Int? = nil, genre: String? = nil
    ) -> MusicAlbum {
        MusicAlbum(itemID: id, title: title, artist: artist, year: year, genre: genre, path: "/m/\(id)")
    }

    private static let albums = MusicCandidates.prepared([
        album(1, "The Smiths", "The World Won't Listen", year: 1987, genre: "Indie Rock"),
        album(2, "The Smiths", "Meat Is Murder", year: 1985, genre: "Indie Rock"),
        album(3, "The Clash", "London Calling", year: 1979, genre: "Punk"),
        album(4, "New Order", "Substance", year: 1987, genre: "New Wave")
    ])
    private static let vocabulary = MusicCandidates.vocabulary(albums)

    private func analyze(_ question: String, after previous: MusicRequest? = nil) -> MusicRequest? {
        MusicQuestion.analyze(
            question, vocabulary: Self.vocabulary, previous: previous,
            isFollowUp: previous != nil && MusicQuestion.isFollowUp(question)
        )
    }

    @Test func detectsSongQuestionsInGermanAndEnglish() throws {
        let german = try #require(analyze("Welche Songs von The Smiths empfiehlst du mir?"))
        #expect(german.wantsSongs == true && german.artists == ["The Smiths"])
        let english = try #require(analyze("Which Smiths songs do you recommend?"))
        #expect(english.wantsSongs == true && english.artists == ["The Smiths"])
        #expect(try #require(analyze("Mach mir eine Playlist mit Punk")).wantsSongs == true)
        #expect(try #require(analyze("Welche Lieder von The Clash habe ich?")).wantsSongs == true)
        #expect(try #require(analyze("Recommend some punk tracks")).wantsSongs == true)
        // Alben bleiben Alben; „Titel“ allein ist keine Musikfrage.
        #expect(try #require(analyze("Welche Punk-Alben habe ich?")).wantsSongs == nil)
        #expect(analyze("Welchen Titel hat meine Diplomarbeit?") == nil)
        #expect(try #require(analyze("Welche Songs von The Smiths empfiehlst du mir?")).wish.isEmpty)
    }

    @Test func compoundSongWordsAreSplit() throws {
        let newOrder = try #require(analyze("Whic New Ordersongs do you recommend?"))
        #expect(newOrder.wantsSongs == true && newOrder.artists == ["New Order"])
        let smiths = try #require(analyze("Welche Smithssongs empfiehlst du?"))
        #expect(smiths.wantsSongs == true && smiths.artists == ["The Smiths"])
        #expect(analyze("Ich suche Hintergrundmusik zum Arbeiten") != nil)
        #expect(analyze("Some punktracks please") != nil)
        // Gegenproben: keine Musikfragen.
        #expect(analyze("Wo ist mein Fotoalbum?") == nil)
        #expect(analyze("Liste der Vereinsmitglieder") == nil)
        #expect(analyze("Meine Festplatte ist voll") == nil)
        #expect(MusicQuestion.splittingCompounds("ordersongs songs hintergrundmusik musik") == "order songs songs hintergrund musik musik")
    }

    @Test func followUpsKeepOrLeaveSongs() throws {
        let songs = try #require(analyze("Welche Songs von The Smiths empfiehlst du mir?"))
        #expect(try #require(analyze("Noch mehr?", after: songs)).wantsSongs == true)
        #expect(try #require(analyze("More?", after: songs)).wantsSongs == true)
        #expect(try #require(analyze("Kannst du mir alle Titel auflisten?", after: songs)).wantsSongs == true)
        #expect(try #require(analyze("Und welche Alben?", after: songs)).wantsSongs == nil)
        let albums = try #require(analyze("Welche Punk-Alben habe ich?"))
        #expect(try #require(analyze("Und welche Songs davon?", after: albums)).wantsSongs == true)
    }

    @Test func songQuestionsGetFewerAlbumsWithTrackLists() {
        let many = (1...30).map { Self.album(Int64(100 + $0), "Band \($0)", "Album \($0)", year: 1980 + $0, genre: "Punk") }
        var generator = SystemRandomNumberGenerator()
        let chosen = MusicCandidates.diversified(many, request: MusicRequest(wantsSongs: true), using: &generator)
        #expect(chosen.count == MusicCandidates.maxSongAlbums)

        let album = Self.album(1, "Saxon", "Wheels Of Steel", year: 1980)
        #expect(MusicCandidates.songLine(album, tracks: []) == "Saxon – Wheels Of Steel (1980)")
        let tracks = (1...30).map { "Song \($0)" }
        let line = MusicCandidates.songLine(album, tracks: tracks)
        #expect(line.hasPrefix("Saxon – Wheels Of Steel (1980)\n    Titel: Song 1; Song 2;"))
        #expect(line.contains("Song 25; … (30 Titel insgesamt)") && !line.contains("Song 26"))
    }

    @Test func promptAsksForSongsOnlyInSongMode() {
        let sources = [ChatSource(number: 1, path: "/m/1", location: nil, text: "The Smiths – Meat Is Murder (1985)\n    Titel: Barbarism Begins At Home", score: 0)]
        let songs = MusicPrompt.contextMessage(question: "Songs?", sources: sources, matchCount: 1, request: MusicRequest(wantsSongs: true))
        #expect(songs.contains("hier alle, jeweils mit Titelliste:"))
        #expect(songs.contains(MusicPrompt.songInstructions))
        let albums = MusicPrompt.contextMessage(question: "Alben?", sources: sources, matchCount: 1, request: MusicRequest())
        #expect(!albums.contains(MusicPrompt.songInstructions))
        #expect(MusicPrompt.systemPrompt.contains("Songs nur aus ihren Titellisten"))
    }

    @Test func findsRecommendedSongsInTheAnswer() {
        let answer = """
            Hier ein paar Songs:
            1. „How Soon Is Now?“ – The Smiths (Meat Is Murder) [2] – hypnotisch.
            2. **Ask** – The Smiths (The World Won't Listen) [1]
            Ask yourself why Panic is so great.
            3. „Panic“ – The Smiths [1], dazu „London“ [1]
            - Ask Me Twice von The Smiths [1]
            """
        let tracks = [1: ["Panic", "Ask", "London", "Ask Me Twice"], 2: ["How Soon Is Now_", "Meat Is Murder"]]
        let songs = MusicSongMatcher.songs(in: answer, tracks: tracks)
        #expect(songs == [
            .init(number: 2, title: "How Soon Is Now_"), .init(number: 1, title: "Ask"),
            .init(number: 1, title: "Panic"), .init(number: 1, title: "London"), .init(number: 1, title: "Ask Me Twice")
        ])
        // Die Titellisten stehen in den Quellen – ohne den Hinweis auf weitere Titel.
        let album = Self.album(1, "Saxon", "Wheels Of Steel", year: 1980)
        let sources = [
            ChatSource(number: 1, path: "/m/1", location: nil,
                       text: MusicCandidates.songLine(album, tracks: (1...30).map { "Song \($0)" }), score: 0),
            ChatSource(number: 2, path: "/m/2", location: nil, text: album.line, score: 0)
        ]
        let parsed = MusicSongMatcher.tracks(in: sources)
        #expect(parsed[1] == (1...25).map { "Song \($0)" })
        #expect(parsed[2] == nil)
        // Ohne Zitat und ohne passenden Titel: nichts.
        #expect(MusicSongMatcher.songs(in: "„Panic“ – The Smiths", tracks: tracks).isEmpty)
        #expect(MusicSongMatcher.songs(in: "„Shoplifters“ [1]", tracks: tracks).isEmpty)
    }
}

/// Cover in Musik-Antworten: gemerkt an der Quelle, für ältere Chats nachgetragen.
@Suite("Musik im Chat – Cover")
struct ChatArtworkTests {
    private static func source(_ number: Int, artwork: String? = nil) -> ChatSource {
        ChatSource(number: number, path: "/m/\(number)", location: nil, text: "Album \(number)", score: 0, artwork: artwork)
    }

    @Test func olderSourcesWithoutArtworkStillDecode() throws {
        let json = #"[{"number":1,"path":"/m/1","text":"Album","score":0}]"#
        let sources = try JSONDecoder().decode([ChatSource].self, from: Data(json.utf8))
        #expect(sources.first?.artwork == nil)
        let encoded = try JSONEncoder().encode([Self.source(2, artwork: "abc.jpg")])
        #expect(try JSONDecoder().decode([ChatSource].self, from: encoded).first?.artwork == "abc.jpg")
    }

    @Test func fillsMissingArtworkOnlyInMusicAnswers() {
        let info = MusicAnswerInfo(request: MusicRequest(), matchCount: 3)
        let music = ChatTurn(role: .assistant, text: "[1][2][3]",
                             sources: [Self.source(1), Self.source(2, artwork: "known.jpg"), Self.source(3)], music: info)
        let document = ChatTurn(role: .assistant, text: "[1]", sources: [Self.source(4)])
        let turns = [ChatTurn(role: .user, text: "Punk?"), music, document]

        let missing = ChatArtwork.missingPaths(in: turns)
        #expect(missing == ["/m/1", "/m/3"])

        // /m/3 steht nicht im Index-Ergebnis: kein Cover („“), damit nicht jedes Mal neu gefragt wird.
        let (filled, changed) = ChatArtwork.filled(turns, files: ["/m/1": "one.jpg"], queried: Set(missing))
        #expect(changed == [music.id])
        #expect(filled[1].sources.map(\.artwork) == ["one.jpg", "known.jpg", ""])
        #expect(filled[2].sources.first?.artwork == nil)
        #expect(ChatArtwork.missingPaths(in: filled).isEmpty)
    }

    /// Filme und Alben zwischen Dokumenten: Poster bzw. Cover nachtragen, Dokumente nicht anfassen.
    @Test func fillsArtworkOfMediaSourcesInDocumentAnswers() {
        let film = ChatSource(number: 1, path: "/nas/movies/Contact (1997).mp4", location: nil, text: "Contact", score: 0)
        let filmAgain = ChatSource(number: 2, path: film.path, location: nil, text: "Regie", score: 0)
        let noPoster = ChatSource(number: 3, path: "/nas/movies/Unbekannt.avi", location: nil, text: "x", score: 0)
        let document = ChatSource(number: 4, path: "/Users/a/Notizen.md", location: nil, text: "x", score: 0)
        let answer = ChatTurn(role: .assistant, text: "[1][3][4]", sources: [film, filmAgain, noPoster, document])
        let isMedia = { (path: String) in path.hasPrefix("/nas/movies/") }

        let missing = ChatArtwork.missingPaths(in: [answer], isMedia: isMedia)
        #expect(missing == [film.path, noPoster.path]) // ohne Dokument, ohne Doppelte
        #expect(ChatArtwork.missingPaths(in: [answer]).isEmpty) // ohne Mediatheken: nichts

        // Film ohne Poster steht mit „“ im Index-Ergebnis; was fehlt, bleibt offen (z. B. Mediathek noch nicht eingelesen).
        let (filled, changed) = ChatArtwork.filled(
            [answer], files: [film.path: "contact.jpg"], queried: Set(missing)
        )
        #expect(changed == [answer.id])
        #expect(filled[0].sources.map(\.artwork) == ["contact.jpg", "contact.jpg", nil, nil])
        let (_, unchanged) = ChatArtwork.filled([answer], files: [:], queried: Set(missing))
        #expect(unchanged.isEmpty)
        let (poster, _) = ChatArtwork.filled([answer], files: [noPoster.path: ""], queried: Set(missing))
        #expect(poster[0].sources[2].artwork == "")
    }
}

/// Alben und Filme gehören nicht in Mappen: Ihre Steckbriefe liegen in einer Mediathek.
@Suite("Mappen – keine Medien")
struct MediaProfilePathTests {
    @Test func recognizesMediaProfilesInLibraries() {
        let roots = ["/Volumes/nas/Music", "/Volumes/nas/movies/"]
        #expect(MediaController.isMediaProfile("/Volumes/nas/Music/Black Sabbath/Paranoid", libraryRoots: roots))
        #expect(MediaController.isMediaProfile("/Volumes/nas/movies/Alien (1979)/Alien.mkv", libraryRoots: roots))
        // Dokumente bleiben Dokumente – auch in einer Mediathek (Booklet) und in ähnlich benannten Ordnern.
        #expect(!MediaController.isMediaProfile("/Volumes/nas/Music/Black Sabbath/Paranoid/Booklet.pdf", libraryRoots: roots))
        #expect(!MediaController.isMediaProfile("/Volumes/nas/Music Notes/Liste.txt", libraryRoots: roots))
        #expect(!MediaController.isMediaProfile("/Users/a/Documents/Steuer.pdf", libraryRoots: roots))
        #expect(!MediaController.isMediaProfile("/Volumes/nas/Music2/Album", libraryRoots: roots))
    }
}
