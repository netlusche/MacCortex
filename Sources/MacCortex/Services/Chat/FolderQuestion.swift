import Foundation

/// Fragt der Nutzer nach Ordnern oder Ablageorten – und zu welchem Thema?
///
/// Drei Stufen:
/// - `.folders` – eindeutig („Welche Ordner …“, „Wo ist … abgelegt?“, „Wo finde ich alles zu …?“):
///   Ordnerübersicht, weniger Fundstellen.
/// - `.location` – Ortsfrage zu eigenen Dingen („Wo liegt meine Diplomarbeit?“): Ordnerübersicht zusätzlich,
///   alle Fundstellen; das Modell entscheidet, ob es Ordner nennt.
/// - `.none` – alles andere („Wo liegt die Sparrenburg?“, „Wie richte ich einen Freigabeordner ein?“).
struct FolderQuestion: Sendable, Equatable {
    enum Intent: Sendable, Equatable { case none, location, folders }

    let intent: Intent
    /// Suchthema: die inhaltlichen Wörter der Frage – ohne eigene, die der Vorfrage. Leer = kein Thema.
    let topic: String
    /// Es geht um eine Notfallmappe – Thema sind dann ihre Kategorien.
    let isEmergency: Bool
    /// Das Thema stammt aus einer Vorfrage („Ich möchte nur die relevanten Ordner wissen“).
    var isTopicInherited = false

    static let none = FolderQuestion(intent: .none, topic: "", isEmergency: false)

    /// Anfrage für die Fundstellen: bei geerbtem Thema samt Thema, damit auch die Dateisuche den Bezug behält.
    func retrievalQuestion(for question: String) -> String {
        isTopicInherited && !topic.isEmpty ? topic + " " + question : question
    }

    // MARK: Erkennen

    static func analyze(_ question: String, previousQuestions: [String] = []) -> FolderQuestion {
        let words = Self.words(question)
        let intent = intent(of: words)
        guard intent != .none else { return .none }

        var topicWords = contentWords(words)
        var isEmergency = mentionsEmergency(words)
        var isInherited = false
        // Ohne eigenes Thema („Welche Ordner sind relevant?“) zählt die letzte Frage, die eines hat.
        if topicWords.isEmpty {
            for previous in previousQuestions.reversed() {
                let previousWords = Self.words(previous)
                let content = contentWords(previousWords)
                guard !content.isEmpty else { continue }
                topicWords = content
                isEmergency = isEmergency || mentionsEmergency(previousWords)
                isInherited = true
                break
            }
        }
        return FolderQuestion(
            intent: intent, topic: topicWords.joined(separator: " "), isEmergency: isEmergency, isTopicInherited: isInherited
        )
    }

    static func intent(of words: [String]) -> Intent {
        let set = Set(words)
        if isHowTo(set) { return .none }
        if words.contains(where: isFolderWord) { return .folders }

        let asksWhere = set.contains("wo") || set.contains("where")
        guard asksWhere else { return .none }
        // „Wo ist … abgelegt / gespeichert?“, „Wo finde ich alles zu …?“
        if !set.isDisjoint(with: storageWords) || !set.isDisjoint(with: everythingWords) { return .folders }
        // „Wo liegt meine Diplomarbeit?“ – aber nicht „Wo liegt der Unterschied …?“ oder „Wo liegt die Sparrenburg?“
        let hasLocationVerb = !set.isDisjoint(with: locationVerbs)
        let ownsSomething = !set.isDisjoint(with: possessives) || words.contains(where: isDocumentWord)
        return hasLocationVerb && ownsSomething ? .location : .none
    }

    // MARK: Wörter

    /// Kleinbuchstaben in zusammengesetzter Form, getrennt an allem, was kein Buchstabe und keine Ziffer ist.
    static func words(_ text: String) -> [String] {
        EmergencyCategories.normalized(text)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// „Ordner“, „Unterordner“, „Versicherungsordner“, „Verzeichnis“, „folder“ … – nicht aber
    /// „Inhaltsverzeichnis“ oder „Literaturverzeichnis“.
    static func isFolderWord(_ word: String) -> Bool {
        if ["ordner", "ordnern", "ordnerstruktur", "verzeichnis", "verzeichnisse", "verzeichnissen",
            "unterverzeichnis", "unterverzeichnisse", "folder", "folders", "subfolder", "subfolders",
            "directory", "directories"].contains(word) { return true }
        return word.hasSuffix("ordner") || word.hasSuffix("ordnern")
    }

    static func isDocumentWord(_ word: String) -> Bool {
        documentStems.contains { word.hasSuffix($0) }
    }

    /// Inhaltliche Wörter: ohne Frage-, Füll- und Auslösewörter, ab 3 Zeichen (Zahlen ab 2, z. B. Jahre).
    static func contentWords(_ words: [String]) -> [String] {
        var result: [String] = []
        for word in words {
            let isNumber = word.allSatisfy(\.isNumber)
            guard isNumber ? word.count >= 2 : word.count >= 3 else { continue }
            guard !stopWords.contains(word), !storageWords.contains(word), !everythingWords.contains(word),
                  !locationVerbs.contains(word), !possessives.contains(word), !isFolderWord(word),
                  !result.contains(word) else { continue }
            result.append(word)
        }
        return result
    }

    static func mentionsEmergency(_ words: [String]) -> Bool {
        if words.contains(where: { $0.hasPrefix("notfall") }) { return true }
        return words.contains("emergency")
    }

    /// „Wie richte ich einen Ordner ein?“ – eine Anleitungsfrage, keine Ordnerfrage.
    static func isHowTo(_ words: Set<String>) -> Bool {
        (words.contains("wie") || words.contains("how")) && !words.isDisjoint(with: howToVerbs)
    }

    private static let storageWords: Set<String> = [
        "abgelegt", "ablage", "gespeichert", "abgespeichert", "aufbewahrt", "stored", "saved", "filed", "kept"
    ]
    private static let everythingWords: Set<String> = ["alles", "sämtliche", "everything"]
    private static let locationVerbs: Set<String> = [
        "liegt", "liegen", "finde", "finden", "findet", "ist", "sind", "steckt", "stecken", "befindet", "befinden",
        "habe", "hab", "hatte", "is", "are", "can", "do", "did", "find", "located", "keep"
    ]
    private static let possessives: Set<String> = [
        "mein", "meine", "meinen", "meinem", "meiner", "meines", "unser", "unsere", "unseren", "unserem", "unserer",
        "my", "our", "mine"
    ]
    private static let howToVerbs: Set<String> = [
        "einrichten", "richte", "anlegen", "lege", "erstelle", "freigeben", "gebe", "löschen", "lösche",
        "umbenennen", "benenne", "verschieben", "verschiebe", "teilen", "teile", "synchronisieren",
        "create", "delete", "rename", "share", "setup", "set", "move", "sync"
    ]
    /// Endungen von Dokumentwörtern – auch zusammengesetzt („Diplomarbeit“, „Steuererklärung“, „Versicherungspolice“).
    private static let documentStems: [String] = [
        "datei", "dateien", "dokument", "dokumente", "dokumenten", "unterlagen", "papiere", "vertrag", "verträge",
        "rechnung", "rechnungen", "bescheid", "bescheide", "präsentation", "pdf", "pdfs", "scan", "scans", "brief",
        "briefe", "zeugnis", "zeugnisse", "police", "policen", "urkunde", "urkunden", "arbeit", "erklärung",
        "bewerbung", "lebenslauf", "foto", "fotos", "notizen", "file", "files", "document", "documents",
        "paperwork", "contract", "contracts", "invoice", "invoices", "thesis", "certificate", "certificates"
    ]
    private static let stopWords: Set<String> = [
        // Deutsch
        "welche", "welcher", "welchen", "welchem", "welches", "wo", "wie", "was", "wer", "wann", "warum",
        "ich", "du", "mir", "mich", "dir", "dich", "wir", "uns", "ihr", "sie", "man", "es",
        "dein", "deine", "deinen", "die", "der", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer",
        "und", "oder", "aber", "auch", "noch", "nur", "hier", "dort", "da", "lokal", "bitte", "mal", "denn", "doch",
        "zu", "zur", "zum", "in", "im", "an", "am", "auf", "für", "von", "vom", "mit", "bei", "nach", "aus", "um",
        "über", "unter", "alle", "allen", "aller", "jeweils", "dazu", "dafür", "darin", "davon", "darüber",
        "kannst", "könntest", "würdest", "würde", "wäre", "soll", "sollte", "sollten", "möchte", "möchten",
        "will", "wollen", "muss", "müssen", "kann", "können", "sein", "haben", "hast", "hat", "gibt", "gab",
        "wissen", "weiß", "zeig", "zeige", "zeigen", "nenne", "nennen", "nenn", "liste", "auflisten",
        "heranziehen", "brauche", "brauchen", "benötige", "benötigen", "gehören", "gehört", "passen", "passt",
        "passende", "passenden", "relevant", "relevante", "relevanten", "wichtig", "wichtige", "wichtigen",
        "andere", "anderen", "weitere", "weiteren", "genau", "eigentlich", "lokalen", "lokale", "rechner", "mac",
        "erstellen", "erstellt", "zusammenstellen", "suchen", "suche", "korrekt", "richtig", "nicht", "kein",
        "keine", "etwas", "dinge", "sachen", "zugriff", "enthalten", "sollen", "können", "lassen", "infos", "information", "informationen",
        "wissensbasis", "wissensbases", "index", "dokumenten", "dokumente", "dateien", "unterlagen",
        // Englisch
        "which", "where", "what", "who", "how", "the", "a", "an", "and", "or", "of", "to", "for", "in", "on", "at",
        "with", "from", "about", "all", "any", "me", "you", "your", "we", "us", "i", "it", "they", "them",
        "please", "show", "list", "tell", "would", "should", "could", "need", "want", "know", "use",
        "relevant", "important", "other", "here", "local", "documents", "files", "stuff", "things"
    ]
}
