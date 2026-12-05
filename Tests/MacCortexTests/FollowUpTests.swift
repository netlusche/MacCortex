import Foundation
import Testing
@testable import MacCortex

@Suite("Chat – Folgefragen")
struct FollowUpTests {
    @Test func firstQuestionAndReferencesAndInstructions() {
        #expect(FollowUp.analyze("Wo liegt die Sparrenburg?", previousQuestions: []).kind == .first)
        let scrum = ["Was findest du zu Scrum und Kanban?"]
        // Verweis oder Arbeitsanweisung ohne eigenes Thema.
        #expect(FollowUp.analyze("Fass das bitte zusammen", previousQuestions: scrum).kind == .followUp)
        #expect(FollowUp.analyze("Fasse Kanban nochmal gesondert zusammen", previousQuestions: scrum).kind == .followUp)
        #expect(FollowUp.analyze("Und 2022?", previousQuestions: ["Wie hoch war meine Steuererstattung in 2023?"]).kind == .followUp)
        // Pronomen meinen das Vorige.
        #expect(FollowUp.analyze("Wann habe ich sie abgegeben?", previousQuestions: ["Wo ist meine Diplomarbeit?"]).kind == .followUp)
        #expect(FollowUp.analyze("Welche Belege habe ich dafür eingereicht?",
                                 previousQuestions: ["Wie hoch war meine Steuererstattung 2023?"]).kind == .followUp)
        // Englisch.
        #expect(FollowUp.analyze("Can you explain that in simple words?", previousQuestions: ["What is Scrum?"]).kind == .followUp)
    }

    @Test func newContentWordsNeedTheSecondStage() {
        let analysis = FollowUp.analyze("Wo liegt die Sparrenburg?", previousQuestions: ["Worin unterscheiden sich Scrum und Kanban?"])
        #expect(analysis.kind == .maybeNewTopic)
        #expect(analysis.newWords == ["sparrenburg"]) // „liegt“ sagt nichts über das Thema
        // Gleicher Wortstamm zählt nicht als neu.
        #expect(FollowUp.analyze("Welche Versicherung kostet am meisten?",
                                 previousQuestions: ["Welche Versicherungen habe ich?"]).newWords == ["kostet", "meisten"])
        #expect(FollowUp.topicWords(of: ["Worin unterscheiden sich Scrum und Kanban?"]) == ["scrum", "kanban"])
    }

    @Test func newTopicOnlyWithoutSharedDocument() {
        let sparrenburg = FollowUp.Hit(path: "/Reisen/Die Sparrenburg.pages", text: "Die Sparrenburg liegt in Bielefeld.")
        let scrum = FollowUp.Hit(path: "/Agil/kanban.md", text: "Kanban und Scrum im Vergleich")
        // Die neue Sache gibt es – aber in keinem Dokument zusammen mit dem vorigen Thema: neues Thema.
        #expect(FollowUp.isNewTopic(newWords: ["sparrenburg"], topicWords: ["scrum", "kanban"],
                                    standalone: [sparrenburg], contextual: [scrum, sparrenburg]))
        // Kaution steht im Mietvertrag (auch verteilt auf zwei Stellen derselben Datei): Folgefrage.
        let mietvertrag1 = FollowUp.Hit(path: "/Wohnung/Mietvertrag.pdf", text: "Die Kaution beträgt drei Monatsmieten.")
        let mietvertrag2 = FollowUp.Hit(path: "/Wohnung/Mietvertrag.pdf", text: "Die Kündigung ist schriftlich zu erklären.")
        #expect(!FollowUp.isNewTopic(newWords: ["kaution"], topicWords: ["mietvertrag", "kundigung"],
                                     standalone: [mietvertrag1], contextual: [mietvertrag1, mietvertrag2]))
        // Findet die eigenständige Suche das neue Wort gar nicht, bleibt der Bezug.
        #expect(!FollowUp.isNewTopic(newWords: ["themenmappe"], topicWords: ["sicherheit"],
                                     standalone: [scrum], contextual: [scrum]))
        // Nur Zahlen: kein neues Thema.
        #expect(!FollowUp.isNewTopic(newWords: ["2022"], topicWords: ["steuererstattung"], standalone: [scrum], contextual: []))
    }

    @Test func mergesCitedPreviousSourcesFirst() {
        func source(_ number: Int, _ text: String) -> ChatSource {
            ChatSource(number: number, path: "/\(text).pdf", location: nil, text: text, score: 0.5)
        }
        let answer = ChatTurn(
            role: .assistant, text: "Laut [2] gilt das. Siehe auch [3].",
            sources: [source(1, "a"), source(2, "b"), source(3, "c")]
        )
        let previous = ChatPrompt.reusableSources(of: answer)
        #expect(previous.cited.map(\.text) == ["b", "c"])
        #expect(previous.other.map(\.text) == ["a"])
        // Zitierte zuerst, dann neue Funde (ohne Doppelte), nicht zitierte nur bei Platz.
        let merged = ChatPrompt.merged(previous: previous, found: [source(1, "c"), source(2, "d")],
                                       maxSources: 3, characterBudget: 1_000)
        #expect(merged.map(\.text) == ["b", "c", "d"])
        #expect(merged.map(\.number) == [1, 2, 3])
        // Eine abgebrochene Antwort liefert nichts.
        #expect(ChatPrompt.reusableSources(of: ChatTurn(role: .assistant, text: "", sources: answer.sources, state: .stopped))
                == PreviousSources())
    }
}
