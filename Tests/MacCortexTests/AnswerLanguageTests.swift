import Foundation
import NaturalLanguage
import Testing
@testable import MacCortex

@Suite("Antwortsprache")
struct AnswerLanguageTests {
    @Test func detectsShortQuestions() {
        #expect(AnswerLanguage.detected(in: "Which singles do I have?") == .english)
        #expect(AnswerLanguage.detected(in: "Can you list them all?") == .english)
        #expect(AnswerLanguage.detected(in: "Where is my tax return?") == .english)
        #expect(AnswerLanguage.detected(in: "Welche Singles habe ich?") == .german)
        #expect(AnswerLanguage.detected(in: "Was habe ich von The Cure?") == .german)
        #expect(AnswerLanguage.detected(in: "Noch was?") == .german)
    }

    @Test func keywordsAloneAreUncertain() {
        #expect(AnswerLanguage.detected(in: "Greatest Hits Punk") == nil)
    }

    @Test func uncertainQuestionTakesLanguageOfEarlierQuestion() {
        #expect(AnswerLanguage.instruction(for: "Greatest Hits Punk", previousQuestions: ["Was empfiehlst du mir heute?"])
            == "Antworte auf Deutsch.")
        #expect(AnswerLanguage.instruction(for: "Greatest Hits Punk", previousQuestions: ["Which albums do you recommend?", "Punk"])
            == "Antworte auf Englisch.")
        #expect(AnswerLanguage.instruction(for: "Greatest Hits Punk", previousQuestions: []) == nil)
        // Eine sichere Frage geht dem Verlauf vor.
        #expect(AnswerLanguage.instruction(for: "Which singles do I have?", previousQuestions: ["Welche Alben habe ich?"])
            == "Antworte auf Englisch.")
    }

    @Test func instructionEndsBothMessages() {
        let history = [ChatMessage(role: .user, content: "Was habe ich von The Cure?"), ChatMessage(role: .assistant, content: "…")]
        let document = ChatPrompt.messages(history: history, question: "Where is my tax return?", sources: [])
        #expect(document.last?.content.hasSuffix("Frage: Where is my tax return?\nAntworte auf Englisch.") == true)

        let music = MusicPrompt.contextMessage(
            question: "Which singles do I have?", sources: [], matchCount: 0, request: MusicRequest(),
            languageInstruction: AnswerLanguage.instruction(for: "Which singles do I have?", previousQuestions: [])
        )
        #expect(music.hasSuffix("Frage: Which singles do I have?\nAntworte auf Englisch."))
        // Ohne erkennbare Sprache bleibt die Nachricht wie bisher.
        let plain = MusicPrompt.contextMessage(question: "Punk", sources: [], matchCount: 0, request: MusicRequest())
        #expect(plain.hasSuffix("Frage: Punk"))
    }
}
