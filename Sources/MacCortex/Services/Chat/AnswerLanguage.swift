import Foundation
import NaturalLanguage

/// Sprache, in der das Modell antworten soll. Die Prompts sind deutsch; eine kurze englische Frage ging darin unter,
/// und das Modell antwortete deutsch. Darum steht am Ende der Nachricht eine ausdrückliche Anweisung.
enum AnswerLanguage {
    /// Ab dieser Wahrscheinlichkeit gilt die Erkennung als sicher.
    static let minimumConfidence = 0.8

    /// Sicher erkannte Sprache einer Frage – oder nil (z. B. bei Stichwörtern wie „Greatest Hits Punk“).
    static func detected(in text: String) -> NLLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).max(by: { $0.value < $1.value }),
              best.value >= minimumConfidence, best.key != .undetermined else { return nil }
        return best.key
    }

    /// Sprache der Frage; ist sie unsicher, die der letzten sicher erkannten Vorfrage („More?“ nach einer englischen Frage).
    static func language(of question: String, previousQuestions: [String]) -> NLLanguage? {
        detected(in: question) ?? previousQuestions.reversed().lazy.compactMap(detected).first
    }

    /// Anweisung für das Ende der Nachricht, z. B. „Antworte auf Englisch.“ – nil, wenn die Sprache unklar ist.
    static func instruction(for question: String, previousQuestions: [String]) -> String? {
        guard let language = language(of: question, previousQuestions: previousQuestions),
              let name = Locale(identifier: "de").localizedString(forLanguageCode: language.rawValue)
        else { return nil }
        return "Antworte auf \(name)."
    }

    /// Fragen des Nutzers aus dem Verlauf, älteste zuerst.
    static func previousQuestions(in history: [ChatMessage]) -> [String] {
        history.filter { $0.role == .user }.map(\.content)
    }
}
