import Foundation

/// Ein Dokument als Quelle für die Themen-Zusammenfassung.
struct SummarySource: Sendable, Equatable {
    let fileName: String
    let description: String?
    let passage: String
}

/// Schreibt Kurzbeschreibungen und Themen-Zusammenfassungen mit dem lokalen Chat-Modell.
struct CollectionDescriber: Sendable {
    let ollama: OllamaService
    let model: String
    var think: Bool?
    var numCtx: Int?
    var keepAlive: String? = "10m"

    func describe(topic: String, fileName: String, leadingText: String, passage: String) async throws -> String {
        let messages = CollectionPrompt.descriptionMessages(
            topic: topic, fileName: fileName, leadingText: leadingText, passage: passage
        )
        return CollectionPrompt.cleanedDescription(try await complete(messages))
    }

    /// - Returns: Text mit Verweisen [n] auf `sources` (1-basiert); ungültige Verweise sind entfernt.
    func summarize(topic: String, sources: [SummarySource]) async throws -> String {
        let messages = CollectionPrompt.summaryMessages(topic: topic, sources: sources)
        return CollectionPrompt.cleanedSummary(try await complete(messages), sourceCount: sources.count)
    }

    private func complete(_ messages: [ChatMessage]) async throws -> String {
        var text = ""
        for try await chunk in ollama.chatStream(
            model: model, messages: messages, think: think, numCtx: numCtx, temperature: 0.2, keepAlive: keepAlive
        ) {
            text += chunk.content
        }
        try Task.checkCancellation()
        return text
    }
}

/// Prompts und Nachbearbeitung – reine Funktionen, gut testbar.
enum CollectionPrompt {
    static let leadingCharacters = 3_000
    static let summaryBudget = 12_000
    static let passagePerSource = 600

    /// Sprache der erzeugten Texte = Sprache der Oberfläche (die Prompts selbst bleiben deutsch).
    static var outputLanguage: String { AppLanguage.running == "de" ? "Deutsch" : "Englisch" }

    // MARK: Kurzbeschreibung

    static var descriptionSystemPrompt: String { """
        Du beschreibst Dokumente für die Übersicht einer Dokumentenmappe.

        Regeln:
        - Antworte mit ein oder zwei kurzen Sätzen auf \(outputLanguage), höchstens 40 Wörter.
        - Sag, worum es im Dokument geht und welche Art Dokument es ist (z. B. Vertrag, Angebot, Rechnung, Präsentation, Leitfaden, Protokoll).
        - Nutze nur den gegebenen Text. Erfinde nichts.
        - Kein Markdown, keine Aufzählung, keine Anführungszeichen, keine Einleitung wie „Hier ist …“.
        """
    }

    static func descriptionMessages(topic: String, fileName: String, leadingText: String, passage: String) -> [ChatMessage] {
        var content = "Thema der Mappe: \(topic)\nDatei: \(fileName)\n\nAnfang des Dokuments:\n\(leadingText.prefix(leadingCharacters))"
        let trimmedPassage = passage.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPassage.isEmpty, !leadingText.contains(trimmedPassage.prefix(200)) {
            content += "\n\nStelle zum Thema:\n\(trimmedPassage.prefix(passagePerSource))"
        }
        content += "\n\nBeschreibe dieses Dokument."
        return [ChatMessage(role: .system, content: descriptionSystemPrompt), ChatMessage(role: .user, content: content)]
    }

    /// Eine Zeile, ohne Denk-Blöcke, Markdown, Anführungszeichen und Vorspann.
    static func cleanedDescription(_ raw: String, maxLength: Int = 400) -> String {
        var text = withoutThinking(raw)
        text = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Beschreibung:", "Kurzbeschreibung:", "Description:", "Short description:"] where text.lowercased().hasPrefix(prefix.lowercased()) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        let quotes: Set<Character> = ["\"", "„", "“", "”", "»", "«", "'"]
        while let first = text.first, quotes.contains(first) { text.removeFirst() }
        while let last = text.last, quotes.contains(last) { text.removeLast() }
        guard text.count > maxLength else { return text }
        let cut = text.prefix(maxLength)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + " …"
    }

    // MARK: Zusammenfassung

    static var summarySystemPrompt: String { """
        Du schreibst die Zusammenfassung einer Dokumentenmappe – ausschließlich anhand der nummerierten Dokumente.

        Regeln:
        - 5 bis 10 Sätze auf \(outputLanguage), sachlich, in einem oder zwei Absätzen.
        - Belege jede Aussage mit der passenden Dokumentnummer in eckigen Klammern, z. B. [1] oder [2][3].
        - Nutze nur die Informationen aus den Dokumenten. Kein Allgemeinwissen, nichts erfinden.
        - Keine Überschrift, keine Aufzählung, kein Markdown.
        """
    }

    /// Je Dokument Dateiname, Beschreibung und ein Auszug – innerhalb des Zeichenbudgets.
    /// Reicht das Budget nicht, bekommen spätere Dokumente nur noch Dateiname und Beschreibung.
    static func summaryMessages(topic: String, sources: [SummarySource], budget: Int = summaryBudget) -> [ChatMessage] {
        var used = 0
        let blocks = sources.enumerated().map { offset, source -> String in
            var block = "[\(offset + 1)] Datei: \(source.fileName)"
            if let description = source.description, !description.isEmpty {
                block += "\nBeschreibung: \(description)"
            }
            let passage = source.passage.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .prefix(passagePerSource)
            if used + block.count + passage.count <= budget {
                block += "\nAuszug: \(passage)"
            }
            used += block.count
            return block
        }
        let content = "Thema: \(topic)\n\nDokumente:\n\n" + blocks.joined(separator: "\n\n")
            + "\n\nSchreibe die Zusammenfassung zum Thema."
        return [ChatMessage(role: .system, content: summarySystemPrompt), ChatMessage(role: .user, content: content)]
    }

    /// Ohne Denk-Blöcke und Markdown-Hervorhebung; Verweise auf nicht vorhandene Dokumente werden entfernt.
    static func cleanedSummary(_ raw: String, sourceCount: Int) -> String {
        var text = withoutThinking(raw)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        text = rewriteCitations(in: text) { numbers in
            let valid = numbers.filter { (1...max(sourceCount, 1)).contains($0) && sourceCount > 0 }
            return valid.isEmpty ? nil : valid
        }
        return text.replacingOccurrences(of: " +([.,;:])", with: "$1", options: .regularExpression)
    }

    /// Vergibt die Verweise neu, passend zur aktuellen Reihenfolge der Dokumente in der Mappe.
    /// - Returns: Text mit neuen Nummern; `missing` = Verweise auf Dokumente, die nicht mehr in der Mappe sind (als „[?]“).
    static func renumbered(_ summary: TopicSummary, order: [String]) -> (text: String, missing: Int) {
        var missing = 0
        let position = Dictionary(order.enumerated().map { ($1, $0 + 1) }, uniquingKeysWith: { first, _ in first })
        let text = rewriteCitations(in: summary.text) { numbers in
            numbers.map { number in
                guard summary.sources.indices.contains(number - 1),
                      let current = position[summary.sources[number - 1]]
                else {
                    missing += 1
                    return 0
                }
                return current
            }
        }
        return (text.replacingOccurrences(of: "[0]", with: "[?]"), missing)
    }

    /// Verweise als Markdown-Links (`maccortex-doc://n`) für die Anzeige in der App.
    static func linkified(_ text: String, documentCount: Int) -> String {
        rewriteCitations(in: text, render: { numbers in
            numbers.map { (1...max(documentCount, 1)).contains($0) && documentCount > 0
                ? "[[\($0)]](\(documentScheme)://\($0))" : "[\($0)]" }.joined()
        })
    }

    static let documentScheme = "maccortex-doc"

    /// Zerlegt den Text in normale Abschnitte und Verweise – für Ausgabeformate, die beides
    /// unterschiedlich behandeln (z. B. maskieren und verlinken).
    static func mapCitations(in text: String, plain: (String) -> String, citation: ([Int]) -> String) -> String {
        let nsText = text as NSString
        var result = ""
        var last = 0
        for match in citationPattern.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            result += plain(nsText.substring(with: NSRange(location: last, length: match.range.location - last)))
            let inner = nsText.substring(with: match.range(at: 1))
            result += citation(inner.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) })
            last = match.range.location + match.range.length
        }
        return result + plain(nsText.substring(from: last))
    }

    // MARK: Hilfsfunktionen

    private static let citationPattern = try! NSRegularExpression(pattern: #"\[(\d{1,3}(?:\s*,\s*\d{1,3})*)\](?!\()"#)

    /// Ersetzt jeden Verweis „[1]“, „[1, 2]“ durch `transform`; `nil` entfernt ihn samt Leerzeichen davor.
    /// Ergebnis wird als „[1][2]“ geschrieben.
    private static func rewriteCitations(
        in text: String,
        transform: ([Int]) -> [Int]? = { $0 },
        render: (([Int]) -> String)? = nil
    ) -> String {
        let nsText = text as NSString
        var result = ""
        var last = 0
        for match in citationPattern.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            var before = nsText.substring(with: NSRange(location: last, length: match.range.location - last))
            let inner = nsText.substring(with: match.range(at: 1))
            let numbers = inner.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if let mapped = transform(numbers) {
                result += before + (render?(mapped) ?? mapped.map { "[\($0)]" }.joined())
            } else {
                while before.last == " " { before.removeLast() }
                result += before
            }
            last = match.range.location + match.range.length
        }
        return result + nsText.substring(from: last)
    }

    private static func withoutThinking(_ text: String) -> String {
        text.replacingOccurrences(of: "<think>[\\s\\S]*?</think>", with: "", options: .regularExpression)
    }
}
