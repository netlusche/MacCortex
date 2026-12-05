import Foundation

/// Knüpft eine Frage an die vorige an – oder beginnt sie ein neues Thema?
///
/// Erste Stufe, rein am Text: Ein Verweis („das“, „dazu“, „sie“) oder eine Frage ohne eigene Inhaltswörter
/// („Fass das zusammen“, „Und 2022?“, „Fasse Kanban gesondert zusammen“ nach einer Frage zu Kanban) ist eine
/// Folgefrage. Bringt die Frage neue Inhaltswörter mit („Wo liegt die Sparrenburg?“ nach Scrum), entscheidet
/// die zweite Stufe in `ChatService` anhand einer eigenständigen Suche.
struct FollowUp: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        /// Erste Frage im Chat.
        case first
        /// Bezieht sich sicher auf die vorige Frage.
        case followUp
        /// Neue Inhaltswörter – ob es ein neues Thema ist, zeigt erst die Suche.
        case maybeNewTopic
    }

    let kind: Kind
    /// Inhaltswörter der Frage, die in keiner Vorfrage vorkommen (gefaltet: klein, ohne Umlautzeichen).
    let newWords: [String]

    static func analyze(_ question: String, previousQuestions: [String]) -> FollowUp {
        guard !previousQuestions.isEmpty else { return FollowUp(kind: .first, newWords: []) }
        let words = KeywordQuery.words(in: question)
        if words.contains(where: referenceWords.contains) { return FollowUp(kind: .followUp, newWords: []) }

        let previousWords = Set(previousQuestions.flatMap { KeywordQuery.words(in: $0) })
        let newWords = contentWords(words).filter { word in !previousWords.contains { sameStem($0, word) } }
        // Nur Zahlen („Und 2022?“) oder gar nichts Neues: dasselbe Thema.
        guard newWords.contains(where: { !$0.allSatisfy(\.isNumber) }) else {
            return FollowUp(kind: .followUp, newWords: newWords)
        }
        return FollowUp(kind: .maybeNewTopic, newWords: newWords)
    }

    /// Inhaltswörter: ohne Füll-, Frage- und Arbeitswörter, ab 3 Zeichen (Zahlen ab 2, z. B. Jahre).
    static func contentWords(_ words: [String]) -> [String] {
        var result: [String] = []
        for word in words {
            let isNumber = word.allSatisfy(\.isNumber)
            guard isNumber ? word.count >= 2 : word.count >= 3,
                  !KeywordQuery.stopwords.contains(word), !fillerWords.contains(word), !result.contains(word)
            else { continue }
            result.append(word)
        }
        return result
    }

    /// Gleicher Wortstamm, grob: gleich, oder das kürzere Wort (ab 4 Zeichen) ist Anfang des längeren
    /// („Kanban“ / „Kanbans“, „Versicherung“ / „Versicherungen“).
    static func sameStem(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        let (short, long) = lhs.count <= rhs.count ? (lhs, rhs) : (rhs, lhs)
        return short.count >= 4 && long.hasPrefix(short)
    }

    /// Verweise auf Vorheriges – hier auch Pronomen wie „sie“ und „er“: In einer Frage nach einer anderen
    /// meinen sie fast immer das Vorige („Wann habe ich sie abgegeben?“). „es“ bleibt außen vor („Gibt es …?“).
    static let referenceWords: Set<String> = ChatPrompt.referenceWords.union([
        "sie", "er", "ihn", "ihm", "ihnen", "ihre", "ihren", "ihrem", "ihrer", "seine", "seinen", "seinem", "seiner",
        "dafur", "daruber", "dagegen", "danach", "davor", "deren", "dessen", "jene", "jenen", "selben", "gleichen",
        "they", "their", "he", "him", "his", "she", "her", "there"
    ].map { KeywordQuery.words(in: $0).first ?? $0 })

    /// Wörter, die sagen, *was* mit dem Thema geschehen soll – kein eigenes Thema.
    static let fillerWords: Set<String> = Set([
        "bitte", "mal", "nochmal", "noch", "einmal", "gesondert", "separat", "einzeln", "genauer", "ausfuhrlich",
        "ausfuhrlicher", "kurz", "kurzer", "knapp", "knapper", "naher", "detail", "details", "detaillierter",
        "fasse", "fass", "fassen", "zusammen", "zusammenfassung", "erklare", "erklar", "erklaren", "erlautere",
        "beschreibe", "nenne", "nenn", "liste", "zeige", "zeig", "gib", "gibt", "schreib", "schreibe", "formuliere",
        "vergleiche", "vergleich", "unterschied", "unterschiede", "beispiel", "beispiele", "punkt", "punkte",
        "teil", "abschnitt", "stichpunkte", "tabelle", "uberblick", "ubersicht", "liste", "weiter", "weitere",
        "andere", "anderen", "sonst", "alles", "etwas", "also", "denn", "doch", "genau", "wirklich", "eigentlich",
        "warum", "wieso", "weshalb", "welcher", "welchen", "welchem", "wofur", "woher", "wohin", "wieviel",
        "viel", "viele", "hoch", "lange", "alt", "oft", "gut", "besser", "beste", "dokument", "dokumente",
        "dokumenten", "datei", "dateien", "quelle", "quellen", "steht", "stand", "drin", "darin",
        "summarize", "summary", "explain", "describe", "more", "again", "detail", "please", "list", "show", "give",
        "compare", "example", "examples", "point", "short", "shorter", "longer", "else", "other", "document",
        "documents", "file", "files", "source", "sources", "much", "many", "long", "old", "often",
        // Allgemeine Verben und Fragewörter – sie sagen nichts über das Thema („Wo liegt …“, „Worin unterscheiden …“).
        "liegt", "liegen", "lag", "finde", "finden", "findest", "findet", "befindet", "befinden", "stehen", "worin",
        "unterscheiden", "unterscheidet", "sich", "geht", "gehen", "handelt", "bedeutet", "heisst", "meint", "macht",
        "machen", "mache", "tun", "brauche", "brauchen", "wurdest", "wurde", "konnte", "konntest", "kannst", "sollte",
        "musste", "hilft", "helfen", "bekomme", "bekommen", "kriege", "suche", "suchen", "wissen", "weisst", "sagen",
        "sag", "thema", "themen", "frage", "fragen", "antwort", "located", "find", "need", "know", "tell", "means",
        "differ", "difference", "topic", "question"
    ].map { KeywordQuery.words(in: $0).first ?? $0 })

    // MARK: Zweite Stufe

    /// Inhaltswörter der Vorfragen, an denen sich das vorige Thema erkennen lässt.
    static func topicWords(of previousQuestions: [String]) -> [String] {
        contentWords(previousQuestions.flatMap { KeywordQuery.words(in: $0) })
            .filter { !$0.allSatisfy(\.isNumber) }
    }

    /// Ein Treffer der Suche: Datei und Text der Stelle.
    struct Hit: Sendable, Equatable {
        let path: String
        let text: String
    }

    /// Neues Thema, wenn die eigenständige Suche die neuen Wörter wirklich findet, aber keine Datei unter den
    /// Treffern mit Kontext die neuen Wörter **und** das vorige Thema enthält. „Kaution“ nach dem Mietvertrag
    /// steht im Mietvertrag – Folgefrage; „Sparrenburg“ steht in keinem Scrum-Dokument – neues Thema.
    static func isNewTopic(newWords: [String], topicWords: [String], standalone: [Hit], contextual: [Hit]) -> Bool {
        let words = newWords.filter { !$0.allSatisfy(\.isNumber) }
        guard !words.isEmpty else { return false }
        guard standalone.contains(where: { contains(folded($0), any: words) }) else { return false }
        guard !topicWords.isEmpty else { return true }
        var byFile: [String: String] = [:]
        for hit in contextual { byFile[hit.path, default: " " + folded(path: hit.path)] += folded(text: hit.text) }
        return !byFile.values.contains { contains($0, any: words) && contains($0, any: topicWords) }
    }

    private static func folded(_ hit: Hit) -> String { folded(path: hit.path) + folded(text: hit.text) }
    private static func folded(path: String) -> String { folded(text: URL(fileURLWithPath: path).lastPathComponent) }
    private static func folded(text: String) -> String { " " + KeywordQuery.words(in: text).joined(separator: " ") + " " }

    /// Kommt eines der Wörter als Wort oder Wortanfang vor?
    private static func contains(_ haystack: String, any words: [String]) -> Bool {
        words.contains { haystack.contains(" " + $0) }
    }
}
