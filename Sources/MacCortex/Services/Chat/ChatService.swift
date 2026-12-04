import Foundation

/// Eine nummerierte Quelle, die dem Sprachmodell als Kontext mitgegeben wird.
struct ChatSource: Sendable, Identifiable, Equatable, Codable {
    let number: Int
    let path: String
    let location: String?
    let text: String
    let score: Float

    var id: Int { number }
    var url: URL { URL(fileURLWithPath: path) }
    var fileName: String { url.lastPathComponent }

    var label: String {
        [fileName, location].compactMap { $0 }.joined(separator: " · ")
    }
}

extension [ChatSource] {
    /// Dieselben Quellen mit nachgezogenen Pfaden – nil, wenn keine betroffen ist.
    func remapped(_ remap: PathRemap) -> [ChatSource]? {
        guard contains(where: { remap.mapped($0.path) != nil }) else { return nil }
        return map { source in
            guard let path = remap.mapped(source.path) else { return source }
            return ChatSource(number: source.number, path: path, location: source.location, text: source.text, score: source.score)
        }
    }
}

/// RAG: passende Textstellen finden und daraus die Anfrage an das Chat-Modell bauen.
struct ChatService: Sendable {
    let store: IndexStore
    let embedder: TextEmbedder
    let ollama: OllamaService

    var minimumScore: Float = 0.40
    var relativeWindow: Float = 0.20
    var candidateChunks = 40
    var maxSources = 8
    var characterBudget = 8_000
    var historyLimit = 6

    /// Sucht die passenden Stellen zur Frage. Leeres Ergebnis = keine belastbare Grundlage.
    func retrieveSources(question: String, previousQuestions: [String], index: VectorIndex) async throws -> [ChatSource] {
        guard !index.isEmpty else { return [] }
        let query = ChatPrompt.retrievalQuery(question: question, previousQuestions: previousQuestions)

        // Bedeutung und Stichwörter: Frage, bei Folgefragen samt Vorfrage – sonst ziehen reine
        // Arbeitsanweisungen („Fasse … zusammen“) wörtlich passende, aber fremde Dokumente nach vorn.
        let retriever = HybridRetriever(
            store: store, embedder: embedder,
            minimumScore: minimumScore, relativeWindow: relativeWindow, candidatesPerList: candidateChunks
        )
        let ranked = try await retriever.retrieve(semanticQuery: query, keywordQuery: query, index: index)
        let matches = ranked.map { VectorIndex.Match(chunkID: $0.id, score: $0.similarity) }
        let details = try await store.chunkDetails(ids: matches.map(\.chunkID))
        return ChatPrompt.selectSources(matches: matches, details: details, maxSources: maxSources, characterBudget: characterBudget)
    }

    /// Streamt die Antwort des Chat-Modells.
    func answer(
        model: String,
        question: String,
        sources: [ChatSource],
        history: [ChatMessage],
        think: Bool?,
        numCtx: Int?,
        keepAlive: String? = nil
    ) -> AsyncThrowingStream<OllamaChatChunk, Error> {
        let messages = ChatPrompt.messages(history: Array(history.suffix(historyLimit)), question: question, sources: sources)
        return ollama.chatStream(model: model, messages: messages, think: think, numCtx: numCtx, temperature: 0.3, keepAlive: keepAlive)
    }
}

/// Prompt-Aufbau und Verarbeitung der Quellenverweise – reine Funktionen, gut testbar.
enum ChatPrompt {
    /// Antwort, wenn keine Quelle passt (ohne Modellaufruf) – in der Sprache der Oberfläche.
    static var noSourcesAnswer: String { String(localized: "I can’t find anything about this in your documents.") }
    /// Dieselbe Aussage für den (deutschen) System-Prompt; das Modell antwortet in der Sprache der Frage.
    static let promptNoSourcesAnswer = "Dazu finde ich nichts in deinen Dokumenten."
    static let sourceScheme = "maccortex-source"

    static let systemPrompt = """
        Du bist MacCortex, ein persönlicher Assistent, der Fragen ausschließlich anhand der Dokumente des Nutzers beantwortet.

        Regeln:
        - Nutze nur die Informationen aus den nummerierten Quellen in der letzten Nachricht. Ergänze kein Allgemeinwissen.
        - Belege jede Aussage mit der passenden Quellennummer in eckigen Klammern, z. B. [1] oder [2][3].
        - Wenn die Quellen die Frage nicht beantworten, sage klar: „\(promptNoSourcesAnswer)“ Erfinde nichts.
        - Antworte in der Sprache der Frage, knapp und gut strukturiert. Nutze Aufzählungen, wenn es hilft.
        """

    /// Folgefragen („Und 1900?“, „Fasse das zusammen.“) werden um die vorige Frage ergänzt,
    /// damit die Suche den Bezug behält.
    /// Folgt eine Folgefrage auf eine andere, geht es weiter zurück bis zur Frage, die das Thema
    /// setzt – höchstens zwei Vorfragen, gleiche Fragen nur einmal.
    static func retrievalQuery(question: String, previousQuestions: [String]) -> String {
        guard isFollowUp(question) else { return question }
        var context: [String] = []
        for previous in previousQuestions.reversed() where previous != question && !context.contains(previous) {
            context.insert(previous, at: 0)
            if context.count == 2 || !dependsOnPrevious(previous) { break }
        }
        return (context + [question]).joined(separator: " ")
    }

    /// Strenger als `isFollowUp`: sehr kurz oder mit Verweis. Eine kurze, eigenständige Frage
    /// („Was steht zu Scrum in meinen Dokumenten?“) setzt dagegen ein Thema.
    static func dependsOnPrevious(_ question: String) -> Bool {
        guard question.split(whereSeparator: \.isWhitespace).count >= 5 else { return true }
        let words = question.lowercased().split { !$0.isLetter }
        return words.contains { referenceWords.contains(String($0)) }
    }

    /// Kurz (unter 9 Wörtern) oder mit einem Wort, das auf Vorheriges verweist.
    static func isFollowUp(_ question: String) -> Bool {
        guard question.split(whereSeparator: \.isWhitespace).count >= 9 else { return true }
        let words = question.lowercased().split { !$0.isLetter }
        return words.contains { referenceWords.contains(String($0)) }
    }

    /// Verweise auf Vorheriges. Nicht dabei: „es“ und „sie“ – zu häufig in neuen Fragen („Gibt es …?“).
    static let referenceWords: Set<String> = [
        "das", "dies", "diese", "dieser", "dieses", "diesen", "diesem",
        "davon", "dazu", "darüber", "daraus", "darin", "dabei", "damit",
        "oben", "vorher", "zuvor",
        "that", "this", "it", "them", "those", "above"
    ]

    /// Beste Stellen nach Score, ohne doppelte Texte, innerhalb des Zeichenbudgets; nummeriert ab 1.
    static func selectSources(
        matches: [VectorIndex.Match],
        details: [Int64: ChunkDetail],
        maxSources: Int,
        characterBudget: Int
    ) -> [ChatSource] {
        var sources: [ChatSource] = []
        var seenTexts = Set<String>()
        var used = 0
        for match in matches {
            guard sources.count < maxSources, let detail = details[match.chunkID] else { continue }
            guard seenTexts.insert(detail.text).inserted else { continue }
            guard used + detail.text.count <= characterBudget || sources.isEmpty else { continue }
            used += detail.text.count
            sources.append(ChatSource(
                number: sources.count + 1, path: detail.path, location: detail.location,
                text: detail.text, score: match.score
            ))
        }
        return sources
    }

    static func contextMessage(question: String, sources: [ChatSource]) -> String {
        let blocks = sources.map { source in
            "[\(source.number)] Datei: \(source.fileName)" + (source.location.map { " · \($0)" } ?? "") + "\n" + source.text
        }
        return "Quellen:\n\n" + blocks.joined(separator: "\n\n") + "\n\nFrage: " + question
    }

    static func messages(history: [ChatMessage], question: String, sources: [ChatSource]) -> [ChatMessage] {
        [ChatMessage(role: .system, content: systemPrompt)]
            + history
            + [ChatMessage(role: .user, content: contextMessage(question: question, sources: sources))]
    }

    /// Block-Markdown für die einfache Inline-Darstellung aufbereiten:
    /// Aufzählungen (`*`, `-`) → „•“, Überschriften (`#`) → fett.
    static func displayMarkdown(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let indent = line.prefix { $0 == " " || $0 == "\t" }
            let body = line.dropFirst(indent.count)
            if body.hasPrefix("* ") || body.hasPrefix("- ") {
                return indent + "• " + body.dropFirst(2)
            }
            let hashes = body.prefix { $0 == "#" }.count
            if (1...6).contains(hashes), body.dropFirst(hashes).first == " " {
                let title = body.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                return title.isEmpty ? "" : "**\(title)**"
            }
            return String(line)
        }.joined(separator: "\n")
    }

    // MARK: Quellenverweise

    private static let citationPattern = try! NSRegularExpression(pattern: #"\[(\d{1,2}(?:\s*,\s*\d{1,2})*)\](?!\()"#)

    /// Alle zitierten Quellennummern, z. B. aus „[1]“, „[2][3]“ oder „[1, 4]“.
    static func citedNumbers(in text: String) -> Set<Int> {
        var numbers = Set<Int>()
        let range = NSRange(text.startIndex..., in: text)
        for match in citationPattern.matches(in: text, range: range) {
            guard let inner = Range(match.range(at: 1), in: text) else { continue }
            for part in text[inner].split(separator: ",") {
                if let number = Int(part.trimmingCharacters(in: .whitespaces)) { numbers.insert(number) }
            }
        }
        return numbers
    }

    /// Macht Verweise auf vorhandene Quellen zu Markdown-Links (`maccortex-source://n?turn=…`).
    ///
    /// Die Antwort-ID im Link sorgt dafür, dass die App den Verweis auch dann der richtigen Antwort
    /// zuordnet, wenn er nicht per Mausklick, sondern über macOS ankommt (VoiceOver, Tastatur).
    static func linkifiedMarkdown(_ text: String, validNumbers: Set<Int>, turnID: UUID? = nil) -> String {
        let nsText = text as NSString
        var result = ""
        var last = 0
        for match in citationPattern.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            result += nsText.substring(with: NSRange(location: last, length: match.range.location - last))
            let inner = nsText.substring(with: match.range(at: 1))
            let numbers = inner.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if numbers.allSatisfy(validNumbers.contains) {
                let query = turnID.map { "?turn=\($0.uuidString)" } ?? ""
                result += numbers.map { "[[\($0)]](\(sourceScheme)://\($0)\(query))" }.joined()
            } else {
                result += nsText.substring(with: match.range)
            }
            last = match.range.location + match.range.length
        }
        result += nsText.substring(from: last)
        return result
    }

    /// Liest einen Quellenverweis-Link: Nummer der Quelle und – falls vorhanden – die Antwort-ID.
    static func sourceLink(from url: URL) -> (number: Int, turnID: UUID?)? {
        guard url.scheme == sourceScheme, let number = Int(url.host() ?? "") else { return nil }
        let turn = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "turn" }?.value
        return (number, turn.flatMap(UUID.init(uuidString:)))
    }
}
