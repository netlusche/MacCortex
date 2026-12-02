import Foundation

/// Liest mit dem lokalen Chat-Modell Angaben wie Anbieter, Nummern und Kontakt aus einem Dokument.
/// Die Antwort kommt in fester Form (JSON-Schema); was nicht wörtlich im Text steht, wird verworfen.
struct EmergencyExtractor: Sendable {
    let ollama: OllamaService
    let model: String
    var think: Bool?
    var numCtx: Int?
    var keepAlive: String? = "10m"

    /// - Returns: geprüfte Angaben – oder nil, wenn das Dokument nichts Brauchbares enthält.
    func extract(fileName: String, categoryTitle: String?, text: String) async throws -> EmergencyEntry.Fields? {
        let excerpt = String(text.prefix(EmergencyPrompt.leadingCharacters))
        guard !excerpt.isBlank else { return nil }
        var raw = ""
        for try await chunk in ollama.chatStream(
            model: model,
            messages: EmergencyPrompt.messages(fileName: fileName, categoryTitle: categoryTitle, text: excerpt),
            think: think, numCtx: numCtx, temperature: 0, keepAlive: keepAlive,
            format: EmergencyPrompt.schema
        ) {
            raw += chunk.content
        }
        try Task.checkCancellation()
        return EmergencyPrompt.fields(fromAnswer: raw, documentText: excerpt)
    }
}

/// Prompt, Schema und Auswertung – reine Funktionen, gut testbar.
enum EmergencyPrompt {
    static let leadingCharacters = 6_000

    /// Schlüssel der Antwort und das Feld, in das sie kommen.
    static let answerKeys: [(key: String, field: EmergencyField)] = [
        ("anbieter", .provider),
        ("bezeichnung", .title),
        ("nummer", .number),
        ("kundennummer", .customerNumber),
        ("telefon", .phone),
        ("email", .email),
        ("adresse", .address),
        ("website", .website),
        ("beitrag", .contribution),
        ("kuendigungsfrist", .noticePeriod),
    ]

    static let systemPrompt = """
        Du liest Angaben aus einem persönlichen Dokument aus (z. B. Versicherungsschein, Vertrag, Kontoauszug, Bescheid), \
        damit Angehörige im Notfall die wichtigsten Daten finden.

        Regeln:
        - Antworte nur mit JSON nach dem vorgegebenen Schema.
        - Übernimm Nummern, Telefonnummern, E-Mail-Adressen, Internetadressen und Beträge genau so, wie sie im Text stehen. Nichts ergänzen, nichts umformatieren.
        - Steht eine Angabe nicht im Text, gib einen leeren Text "" zurück. Erfinde nichts.
        - anbieter: die Firma, Bank, Versicherung oder Behörde, die den Vertrag oder das Konto führt bzw. das Dokument ausgestellt hat – nicht die Person, an die es gerichtet ist.
        - bezeichnung: kurze Art des Vertrags oder Dokuments, z. B. „Hausratversicherung“, „Girokonto“, „Einkommensteuerbescheid 2023“.
        - nummer: die wichtigste Nummer – Vertrags-, Policen-, Versicherungsschein-, Darlehens- oder Steuernummer bzw. IBAN.
        - kundennummer: Kunden- oder Mitgliedsnummer, falls zusätzlich vorhanden.
        - telefon, email, adresse, website: Kontakt des Anbieters, nicht der Person, an die das Dokument gerichtet ist.
        - beitrag: Beitrag oder Rate mit Zeitraum, z. B. „12,50 € monatlich“.
        - kuendigungsfrist: nur, wenn sie ausdrücklich genannt ist.
        - relevant: false, wenn das Dokument zu keinem Vertrag, Konto, keiner Versicherung, Behörde oder Institution gehört (z. B. Notiz, Artikel, Präsentation).
        """

    static func messages(fileName: String, categoryTitle: String?, text: String) -> [ChatMessage] {
        var content = ""
        if let categoryTitle, !categoryTitle.isEmpty { content += "Kategorie: \(categoryTitle)\n" }
        content += "Datei: \(fileName)\n\nText:\n\(text)"
        return [ChatMessage(role: .system, content: systemPrompt), ChatMessage(role: .user, content: content)]
    }

    /// JSON-Schema für Ollama `format`.
    static var schema: JSONValue {
        var properties: [String: JSONValue] = ["relevant": .object(["type": .string("boolean")])]
        for (key, _) in answerKeys { properties[key] = .object(["type": .string("string")]) }
        return .object([
            "type": .string("object"),
            "properties": .object(properties),
            "required": .array((["relevant"] + answerKeys.map(\.key)).map(JSONValue.string)),
        ])
    }

    /// Wertet die Antwort aus: tolerant gegenüber Denk-Blöcken und Text um das JSON herum.
    /// Nur Angaben, die im Dokumenttext belegt sind, bleiben. - Returns: nil, wenn nichts Brauchbares bleibt.
    static func fields(fromAnswer raw: String, documentText: String) -> EmergencyEntry.Fields? {
        let cleaned = raw.replacingOccurrences(of: "<think>[\\s\\S]*?</think>", with: "", options: .regularExpression)
        guard let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}"), start < end,
              let data = String(cleaned[start...end]).data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        if let relevant = object["relevant"] as? Bool, !relevant { return nil }

        var fields = EmergencyEntry.Fields()
        for (key, field) in answerKeys {
            let value: String = switch object[key] {
            case let text as String: text
            case let number as NSNumber where !(object[key] is Bool): number.stringValue
            default: ""
            }
            fields[keyPath: field.keyPath] = Self.withoutPlaceholder(value)
        }
        let verified = EmergencyEntries.verified(fields, against: documentText)
        return EmergencyEntries.isUseful(verified) ? verified : nil
    }

    /// Manche Modelle schreiben „-“, „k. A.“ oder „unbekannt“ statt eines leeren Texts.
    private static func withoutPlaceholder(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let placeholders: Set<String> = ["-", "–", "—", "k. a.", "k.a.", "keine angabe", "unbekannt", "nicht angegeben", "n/a", "null", "none"]
        return placeholders.contains(trimmed.lowercased()) ? "" : trimmed
    }
}
