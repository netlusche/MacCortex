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
        #expect(MusicPrompt.systemPrompt.contains("Nenne kein Album, das nicht in der Liste steht"))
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
