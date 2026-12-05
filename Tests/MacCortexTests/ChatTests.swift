import Foundation
import Testing
@testable import MacCortex

@Suite("Chat-Prompt")
struct ChatPromptTests {
    private func detail(_ id: Int64, _ path: String, text: String) -> ChunkDetail {
        ChunkDetail(id: id, path: path, ordinal: 0, location: "Seite \(id)", text: text)
    }

    @Test func extendsShortFollowUpWithPreviousQuestion() {
        #expect(ChatPrompt.retrievalQuery(question: "Und 1900?", previousQuestions: ["Wie hoch war die Bevölkerung 1800?"])
                == "Wie hoch war die Bevölkerung 1800? Und 1900?")
        // Neue, ausführliche Frage ohne Verweis bleibt für sich („gibt es“ zählt nicht als Verweis).
        let long = "Welche Grundsätze des Qualitätsmanagements gibt es laut der ISO-Norm genau?"
        #expect(ChatPrompt.retrievalQuery(question: long, previousQuestions: ["Vorher"]) == long)
        #expect(ChatPrompt.retrievalQuery(question: "Und 1900?", previousQuestions: []) == "Und 1900?")
    }

    @Test func extendsFollowUpsUpToEightWordsOrWithReference() {
        let previous = ["Was steht in meinen Dokumenten zu Scrum?"]
        // Genau 6 Wörter – fiel früher durch die Grenze.
        #expect(ChatPrompt.retrievalQuery(question: "Fasse das in drei Sätzen zusammen.", previousQuestions: previous)
                == "Was steht in meinen Dokumenten zu Scrum? Fasse das in drei Sätzen zusammen.")
        // Länger, aber mit Verweis („davon“).
        let withReference = "Welche Rollen und Artefakte davon sind für kleine Teams am wichtigsten?"
        #expect(ChatPrompt.isFollowUp(withReference))
        #expect(ChatPrompt.retrievalQuery(question: withReference, previousQuestions: previous).hasPrefix(previous[0]))
        // Englisch.
        #expect(ChatPrompt.isFollowUp("Can you explain the most important part of that in simple words?"))
        #expect(!ChatPrompt.isFollowUp("Which insurance contracts can be cancelled at the end of the year?"))
    }

    @Test func chainedFollowUpsKeepTheTopicQuestion() {
        let scrum = "Was steht in meinen Dokumenten zu Scrum?"
        let summary = "Fasse das in drei Sätzen zusammen."
        // Gleiche Folgefrage noch einmal: zurück bis zur Themenfrage, Wiederholung nur einmal.
        #expect(ChatPrompt.retrievalQuery(question: summary, previousQuestions: [scrum, summary])
                == "\(scrum) \(summary)")
        #expect(ChatPrompt.retrievalQuery(question: "Und noch kürzer?", previousQuestions: [scrum, summary])
                == "\(scrum) \(summary) Und noch kürzer?")
        // Höchstens zwei Vorfragen; ältere Themen bleiben draußen.
        let chain = ["Wie hoch war die Bevölkerung 1800?", "Und 1900?", "Und 1950?"]
        #expect(ChatPrompt.retrievalQuery(question: "Und 2000?", previousQuestions: chain) == "Und 1900? Und 1950? Und 2000?")
        // Eine eigenständige Vorfrage beendet die Suche nach Bezug.
        let topics = ["Was kostet meine Hausratversicherung im Jahr?", scrum]
        #expect(ChatPrompt.retrievalQuery(question: summary, previousQuestions: topics) == "\(scrum) \(summary)")
    }

    @Test func selectsSourcesWithinBudgetWithoutDuplicates() {
        let matches: [VectorIndex.Match] = [
            .init(chunkID: 1, score: 0.9), .init(chunkID: 2, score: 0.8),
            .init(chunkID: 3, score: 0.7), .init(chunkID: 4, score: 0.6)
        ]
        let details: [Int64: ChunkDetail] = [
            1: detail(1, "/a.txt", text: String(repeating: "a", count: 600)),
            2: detail(2, "/kopie.txt", text: String(repeating: "a", count: 600)), // gleicher Text → übersprungen
            3: detail(3, "/b.pdf", text: String(repeating: "b", count: 600)),     // sprengt das Budget
            4: detail(4, "/c.md", text: "kurz")
        ]
        let sources = ChatPrompt.selectSources(matches: matches, details: details, maxSources: 8, characterBudget: 1_000)
        #expect(sources.map(\.path) == ["/a.txt", "/c.md"])
        #expect(sources.map(\.number) == [1, 2])
    }

    @Test func buildsMessagesWithSystemPromptHistoryAndSources() {
        let source = ChatSource(number: 1, path: "/x/Bericht.pdf", location: "Seite 2", text: "Umsatz 2024: 5 Mio.", score: 0.7)
        let history = [ChatMessage(role: .user, content: "Hallo"), ChatMessage(role: .assistant, content: "Hi")]
        let messages = ChatPrompt.messages(history: history, question: "Wie hoch war der Umsatz?", sources: [source])

        #expect(messages.first?.role == .system)
        #expect(messages.count == 4)
        let last = messages[3].content
        #expect(last.contains("[1] Datei: Bericht.pdf · Seite 2\nSpeicherort der Datei: /x\nUmsatz 2024: 5 Mio."))
        #expect(last.hasSuffix("Frage: Wie hoch war der Umsatz?"))
    }

    @Test func storageLocationStartsAtIndexedRoot() {
        let roots = IndexRoots([.init(path: "/Users/a/Documents", name: "Documents"),
                                .init(path: "/Users/a/Library/Mobile Documents/com~apple~CloudDocs", name: "iCloud Drive")])
        let source = ChatSource(number: 1, path: "/Users/a/Documents/Finanzen/Versicherungen/Police.pdf",
                                location: nil, text: "Text", score: 0.7)
        let context = ChatPrompt.contextMessage(question: "Wo?", sources: [source], roots: roots)
        #expect(context.contains("Speicherort der Datei: Documents/Finanzen/Versicherungen\n"))
        #expect(roots.displayFolder(ofFile: "/Users/a/Library/Mobile Documents/com~apple~CloudDocs/Notiz.txt") == "iCloud Drive")
        #expect(ChatPrompt.systemPrompt(roots: roots).contains("eingelesen: Documents, iCloud Drive."))
        // Gleiche Anzeigenamen werden über den Pfad unterschieden.
        let twins = IndexRoots(folders: [IndexedFolder(path: "/Volumes/A/Documents", isEnabled: true),
                                         IndexedFolder(path: "/Volumes/B/Documents", isEnabled: true)])
        #expect(twins.displayFolder(ofFile: "/Volumes/B/Documents/x/y.txt") == "/Volumes/B/Documents/x")
    }

    @Test func findsCitedNumbers() {
        #expect(ChatPrompt.citedNumbers(in: "A [1], B [2][3] und C [1, 4]. Link [x](y)") == [1, 2, 3, 4])
        #expect(ChatPrompt.citedNumbers(in: "Ohne Verweise") == [])
    }

    @Test func linkifiesOnlyKnownSources() {
        let text = "Laut Bericht [1] und [1, 2] – aber nicht [9]."
        let linked = ChatPrompt.linkifiedMarkdown(text, validNumbers: [1, 2])
        #expect(linked == "Laut Bericht [[1]](maccortex-source://1) und [[1]](maccortex-source://1)[[2]](maccortex-source://2) – aber nicht [9].")
        // Unvollständiger Verweis während des Streamings bleibt unverändert.
        #expect(ChatPrompt.linkifiedMarkdown("Text [1", validNumbers: [1]) == "Text [1")
    }

    @Test func linksCarryTurnAndCanBeReadBack() throws {
        let turn = UUID()
        let linked = ChatPrompt.linkifiedMarkdown("Siehe [3].", validNumbers: [3], turnID: turn)
        #expect(linked == "Siehe [[3]](maccortex-source://3?turn=\(turn.uuidString)).")

        let link = try #require(ChatPrompt.sourceLink(from: URL(string: "maccortex-source://3?turn=\(turn.uuidString)")!))
        #expect(link.number == 3)
        #expect(link.turnID == turn)

        let withoutTurn = try #require(ChatPrompt.sourceLink(from: URL(string: "maccortex-source://7")!))
        #expect(withoutTurn.number == 7)
        #expect(withoutTurn.turnID == nil)

        #expect(ChatPrompt.sourceLink(from: URL(string: "https://example.com/3")!) == nil)
        #expect(ChatPrompt.sourceLink(from: URL(string: "maccortex-source://abc")!) == nil)
    }

    @Test func preparesBlockMarkdownForInlineDisplay() {
        let text = "## Überblick\n* **Punkt A** [1]\n  - Unterpunkt\nNormaler Text mit 5 * 3"
        #expect(ChatPrompt.displayMarkdown(text) == "**Überblick**\n• **Punkt A** [1]\n  • Unterpunkt\nNormaler Text mit 5 * 3")
    }

    @Test func readsContextLengthFromModelParameters() throws {
        let json = #"{"parameters":"num_ctx                        65536\ntemperature                    1"}"#
        #expect(try JSONDecoder().decode(OllamaShowResponse.self, from: Data(json.utf8)).contextLength == 65536)
        let without = #"{"parameters":"temperature 1"}"#
        #expect(try JSONDecoder().decode(OllamaShowResponse.self, from: Data(without.utf8)).contextLength == nil)
    }
}
