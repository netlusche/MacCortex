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
            "Welche Rolle spielt der Retter und Beschützer?"
        ]
        for question in questions {
            guard let request = MusicQuestion.analyze(question, vocabulary: vocabulary) else {
                print("MUSIK? nein ·", question)
                continue
            }
            let matches = MusicCandidates.matching(albums, request: request, genreTerms: Set(request.genres))
            var generator = SystemRandomNumberGenerator()
            let chosen = MusicCandidates.diversified(matches, request: request, using: &generator)
            print("MUSIK ·", question, "→ genres", request.genres, "artists", request.artists,
                  "years", request.firstYear ?? 0, "wish", request.wish, "| passend", matches.count, "| Auswahl", chosen.count)
            for album in chosen.prefix(6) { print("   ", album.line) }
            if matches.count > chosen.count { print(MusicCandidates.overview(of: matches, request: request)) }
        }
    }
}
