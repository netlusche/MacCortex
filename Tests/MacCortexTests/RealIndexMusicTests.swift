import Foundation
import Testing
@testable import MacCortex

/// Nur auf Wunsch (`MACCORTEX_MUSIC_INDEX=<Kopie von index.sqlite>`): Erkennung und Kandidaten an echten Daten.
@Suite("Musik im Chat – echter Index", .enabled(if: ProcessInfo.processInfo.environment["MACCORTEX_MUSIC_INDEX"] != nil))
struct RealIndexMusicTests {
    @Test func printsCandidatesForTypicalQuestions() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["MACCORTEX_MUSIC_INDEX"])
        let store = try IndexStore(url: URL(fileURLWithPath: path))
        let albums = MusicCandidates.prepared(try await store.musicAlbums())
        let vocabulary = MusicCandidates.vocabulary(albums)
        let questions = [
            "Kannst du mir die 3 empfehlenswertesten Heavy Metal Alben aus meiner Sammlung vorschlagen?",
            "Ich würde heute gerne New Wave oder Post Punk hören",
            "Was habe ich von Depeche Mode?",
            "Welche Alben aus den 80ern habe ich?",
            "Kannst du mir etwas Ruhiges aus den Achtzigern empfehlen?",
            "Ich möchte Klassik hören",
            "Wo ist meine Diplomarbeit?",
            "Was findest du zu Scrum und Kanban?",
            "Wie hoch war meine Steuererstattung 2023?",
            "Welche Rolle spielt der Retter und Beschützer?",
            "Welche Punk Compilations findest du in meiner Sammlung?",
            "What punk compilations can you find in my collection?",
            "Welche Songs von The Smiths empfiehlst du mir?",
            "Which Smiths songs do you recommend?",
            "Was habe ich von den Toten Hosen?",
            "Do I have anything by The Cure?",
            "Is there any post punk from the 80's?",
            "Can you recommend something calm for tonight?",
            "Was findest du zu Meditation?",
            "What can you find about my tax return 2023?",
            "Gibt es was zur Police?",
            "Find the alarm system manual",
            "Welche Greatest Hits habe ich aus dem Punk?",
            "Which punk singles do I have?",
            "Welche Singles habe ich?",
            "Which singles do I have?",
            "Welche Greatest Hits habe ich?",
            "Mach mir eine Playlist zum Autofahren",
            "Welche Songs von Depeche Mode habe ich?",
            "Recommend some punk tracks",
            "Whic New Ordersongs do you recommend?",
            "What are the best punk albums?"
        ]
        for question in questions {
            guard let request = MusicQuestion.analyze(question, vocabulary: vocabulary) else {
                print("MUSIK? nein ·", question)
                continue
            }
            let matches = MusicCandidates.matching(albums, request: request, genreTerms: Set(request.genres))
            if request.onlyCompilations == [.singles] {
                // Singles: nur einzelne Singles, Maxis und Singles-Sammlungen – keine anderen Best-ofs.
                let others = matches.filter { !MusicCandidates.isSingle($0) && !MusicCandidates.isSinglesCollection($0) }
                #expect(others.isEmpty, "keine Singles: \(others.map(\.line))")
                print("   Singles-Sammlungen:", matches.filter(MusicCandidates.isSinglesCollection).map(\.title))
            }
            var generator = SystemRandomNumberGenerator()
            let chosen = MusicCandidates.diversified(matches, request: request, using: &generator)
            print("MUSIK ·", question, "→ genres", request.genres, "artists", request.artists,
                  "years", request.firstYear ?? 0, "wish", request.wish, "| passend", matches.count, "| Auswahl", chosen.count)
            if request.wantsSongs == true {
                // Songs: Titellisten innerhalb des Budgets (wie im Chat).
                let tracks = try await store.musicTracks(itemIDs: chosen.map(\.itemID))
                let lines = chosen.map { MusicCandidates.songLine($0, tracks: tracks[$0.itemID] ?? []) }
                let characters = lines.reduce(0) { $0 + $1.count }
                print("   Songs: \(chosen.count) Alben, \(characters) Zeichen, ohne Titel: \(chosen.filter { tracks[$0.itemID] == nil }.count)")
                for line in lines.prefix(2) { print("   ", line) }
            } else {
                for album in chosen.prefix(6) { print("   ", album.line) }
            }
            if matches.count > chosen.count { print(MusicCandidates.overview(of: matches, request: request)) }
        }
    }
}
