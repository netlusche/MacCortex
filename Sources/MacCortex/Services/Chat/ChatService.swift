import Foundation

/// Eine nummerierte Quelle, die dem Sprachmodell als Kontext mitgegeben wird.
struct ChatSource: Sendable, Identifiable, Equatable {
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

        let vector: [Float]
        do {
            guard let first = try await embedder.embed([query]).first else { return [] }
            vector = first
        } catch OllamaError.notReachable {
            throw SearchError.ollamaUnavailable
        } catch OllamaError.modelNotFound {
            throw SearchError.embeddingModelMissing(embedder.modelName)
        }
        try Task.checkCancellation()

        let candidates = index.search(vector, limit: candidateChunks)
        let floor = max(minimumScore, (candidates.first?.score ?? 0) - relativeWindow)
        let matches = candidates.filter { $0.score >= floor }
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
    static let noSourcesAnswer = "Dazu finde ich nichts in deinen Dokumenten."
    static let sourceScheme = "maccortex-source"

    static let systemPrompt = """
        Du bist MacCortex, ein persönlicher Assistent, der Fragen ausschließlich anhand der Dokumente des Nutzers beantwortet.

        Regeln:
        - Nutze nur die Informationen aus den nummerierten Quellen in der letzten Nachricht. Ergänze kein Allgemeinwissen.
        - Belege jede Aussage mit der passenden Quellennummer in eckigen Klammern, z. B. [1] oder [2][3].
        - Wenn die Quellen die Frage nicht beantworten, sage klar: „\(noSourcesAnswer)“ Erfinde nichts.
        - Antworte in der Sprache der Frage, knapp und gut strukturiert. Nutze Aufzählungen, wenn es hilft.
        """

    /// Kurze Nachfragen („Und 1900?“) werden um die vorige Frage ergänzt, damit die Suche den Bezug behält.
    static func retrievalQuery(question: String, previousQuestions: [String]) -> String {
        let words = question.split(whereSeparator: \.isWhitespace).count
        guard words < 6, let previous = previousQuestions.last else { return question }
        return previous + " " + question
    }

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

    /// Macht Verweise auf vorhandene Quellen zu Markdown-Links (`maccortex-source://n`).
    static func linkifiedMarkdown(_ text: String, validNumbers: Set<Int>) -> String {
        let nsText = text as NSString
        var result = ""
        var last = 0
        for match in citationPattern.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            result += nsText.substring(with: NSRange(location: last, length: match.range.location - last))
            let inner = nsText.substring(with: match.range(at: 1))
            let numbers = inner.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if numbers.allSatisfy(validNumbers.contains) {
                result += numbers.map { "[[\($0)]](\(sourceScheme)://\($0))" }.joined()
            } else {
                result += nsText.substring(with: match.range)
            }
            last = match.range.location + match.range.length
        }
        result += nsText.substring(from: last)
        return result
    }
}
