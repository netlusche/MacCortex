import Foundation

/// Musikfragen im Chat: Kandidaten aus der ganzen Sammlung statt der ähnlichsten Abschnitte.
extension ChatService {
    /// Quellen für eine Musikfrage: eine vielfältige Auswahl passender Alben (je eine nummerierte Zeile).
    /// - Parameters:
    ///   - excluded: schon empfohlene Alben (Folgefragen wie „Noch andere?“).
    ///   - question: für die Suche nach Bedeutung, wenn weder Genre noch Künstler noch Jahr passen.
    func musicSources(
        for request: MusicRequest, question: String, excluding excluded: Set<Int64>, index: VectorIndex
    ) async throws -> (sources: [ChatSource], matchCount: Int, overview: String?) {
        let albums = MusicCandidates.prepared(try await store.musicAlbums())
        guard !albums.isEmpty else { return ([], 0, nil) }

        var genreTerms = Set(request.genres)
        // Freier Wunsch („etwas Düsteres“) ohne Genre/Künstler: Genre-Begriffe nach Bedeutung.
        if genreTerms.isEmpty, request.artists.isEmpty, !request.wish.isEmpty {
            genreTerms = try await semanticGenreTerms(for: request.wish, vocabulary: Set(albums.flatMap(\.terms)))
        }
        var matches = MusicCandidates.matching(albums, request: request, genreTerms: genreTerms, excluding: excluded)

        // Passt so nichts: Alben, deren Steckbrief der Frage am nächsten kommt.
        if matches.isEmpty, !request.wish.isEmpty || genreTerms.isEmpty, request.artists.isEmpty {
            let similar = try await similarAlbums(to: request.wish.isEmpty ? question : request.wish, albums: albums, index: index)
            matches = MusicCandidates.matching(similar, request: request, genreTerms: [], excluding: excluded)
        }

        // Stimmung ohne Genre („etwas Ruhiges aus den 80ern“): Das Modell wählt selbst aus – also möglichst alle.
        var selection = request
        if genreTerms.isEmpty, request.artists.isEmpty, !request.wish.isEmpty { selection.wantsOverview = true }
        var generator = SystemRandomNumberGenerator()
        let chosen = MusicCandidates.diversified(matches, request: selection, using: &generator)
        let sources = chosen.enumerated().map { offset, album in
            ChatSource(number: offset + 1, path: album.path, location: nil, text: album.line, score: 0)
        }
        // Nur eine Auswahl: ausgezählte Übersicht über alle passenden Alben dazu.
        let overview = matches.count > chosen.count ? MusicCandidates.overview(of: matches, request: request) : nil
        return (sources, matches.count, overview)
    }

    /// Genre-Begriffe der Sammlung, die dem Wunsch nach Bedeutung nahekommen. Die Begriffe werden einmal je
    /// Modell eingebettet und zwischengespeichert.
    private func semanticGenreTerms(for wish: String, vocabulary: Set<String>) async throws -> Set<String> {
        guard !vocabulary.isEmpty else { return [] }
        var cached = try await store.genreTermEmbeddings(model: embedder.modelName)
        let missing = vocabulary.filter { cached[$0] == nil }.sorted()
        if !missing.isEmpty {
            var fresh: [String: [Float]] = [:]
            for start in stride(from: 0, to: missing.count, by: 64) {
                let batch = Array(missing[start..<min(start + 64, missing.count)])
                let vectors = try await embedder.embed(batch)
                for (term, vector) in zip(batch, vectors) { fresh[term] = vector }
            }
            try await store.saveGenreTermEmbeddings(fresh, model: embedder.modelName)
            cached.merge(fresh) { _, new in new }
        }
        guard let query = try await embedder.embed([wish]).first else { return [] }
        let similarities = vocabulary.reduce(into: [String: Float]()) { result, term in
            if let vector = cached[term] { result[term] = Self.cosine(query, vector) }
        }
        return MusicCandidates.semanticTerms(similarities: similarities)
    }

    /// Alben, deren Steckbrief dem Text am nächsten kommt (nur Alben, nicht Dokumente oder Filme).
    private func similarAlbums(to text: String, albums: [MusicAlbum], index: VectorIndex) async throws -> [MusicAlbum] {
        guard let query = try await embedder.embed([text]).first else { return [] }
        let albumChunks = try await store.chunkIDs(matching: ResolvedSearchFilter(mediaKinds: [MediaItemKind.album.rawValue]))
        let matches = index.restricted(to: albumChunks).search(query, limit: 120)
        let paths = try await store.chunkPaths(ids: matches.map(\.chunkID))
        let byPath = Dictionary(albums.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        return matches.compactMap { match in
            guard let path = paths[match.chunkID], seen.insert(path).inserted else { return nil }
            return byPath[path]
        }
    }

    static func cosine(_ lhs: [Float], _ rhs: [Float]) -> Float {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return 0 }
        var dot: Float = 0, left: Float = 0, right: Float = 0
        for index in lhs.indices {
            dot += lhs[index] * rhs[index]
            left += lhs[index] * lhs[index]
            right += rhs[index] * rhs[index]
        }
        return left > 0 && right > 0 ? dot / (left.squareRoot() * right.squareRoot()) : 0
    }

    /// Streamt die Antwort auf eine Musikfrage.
    func answerMusic(
        model: String, question: String, sources: [ChatSource], matchCount: Int, overview: String? = nil,
        request: MusicRequest, history: [ChatMessage], think: Bool?, numCtx: Int?
    ) -> AsyncThrowingStream<OllamaChatChunk, Error> {
        let messages = [ChatMessage(role: .system, content: MusicPrompt.systemPrompt)]
            + Array(history.suffix(historyLimit))
            + [ChatMessage(role: .user, content: MusicPrompt.contextMessage(
                question: question, sources: sources, matchCount: matchCount, request: request, overview: overview,
                languageInstruction: AnswerLanguage.instruction(
                    for: question, previousQuestions: AnswerLanguage.previousQuestions(in: history)
                )
            ))]
        return ollama.chatStream(model: model, messages: messages, think: think, numCtx: numCtx, temperature: 0.5)
    }
}

/// Prompt für Musikfragen – reine Funktionen, gut testbar.
enum MusicPrompt {
    static let systemPrompt = """
        Du bist MacCortex, ein Musikberater auf dem Mac des Nutzers. Du empfiehlst Alben ausschließlich aus seiner \
        eigenen Musiksammlung.

        Die letzte Nachricht enthält eine nummerierte Liste von Alben aus seiner Sammlung, die zur Frage passen – \
        eine Auswahl aus allen passenden Alben.

        Regeln:
        - Empfiehl nur Alben aus dieser Liste. Nenne kein Album, das nicht in der Liste steht – auch nicht als Vergleich, Ergänzung oder Tipp.
        - Nenne jede Empfehlung als „Künstler – Album (Jahr)“ und belege sie mit ihrer Nummer, z. B. [3].
        - Begründe jede Empfehlung in ein bis zwei Sätzen. Dafür darfst du dein Wissen über Künstler und Alben nutzen (Stil, Bedeutung, Ruf, bekannte Stücke). Erfinde keine Details, bei denen du unsicher bist.
        - Empfiehl drei bis fünf Alben, wenn keine andere Anzahl gewünscht ist. Fragt der Nutzer, was er von einem Künstler oder aus einer Zeit hat, zähle die passenden Alben aus der Liste auf.
        - Will der Nutzer alle sehen („alle auflisten“, „list all“), zähle alle Alben der Liste auf, auch die schon genannten. Ist die Liste nur eine Auswahl, sag das.
        - Bei „empfehlenswert“, „die besten“ oder „Klassiker“ wähle Alben mit gutem Ruf; sonst achte auf Abwechslung (verschiedene Künstler und Jahrzehnte).
        - Die Kopfzeile nennt, wie viele Alben der Sammlung insgesamt passen. Ist die Liste kürzer, ist sie nur eine Auswahl: Nenne dann die Gesamtzahl aus der Kopfzeile – nie die Länge der Liste als Gesamtzahl – und sage, dass du eine Auswahl zeigst. Zahlen je Jahr, Genre oder Künstler nimm nur aus der Übersicht, zähle nicht selbst.
        - Passt kein Album aus der Liste zur Frage, sage das klar.
        - Antworte in der Sprache der Frage, knapp, ohne Einleitungsfloskeln.
        - Keine Tabellen – nutze Aufzählungen.
        """

    static func contextMessage(
        question: String, sources: [ChatSource], matchCount: Int, request: MusicRequest, overview: String? = nil,
        languageInstruction: String? = nil
    ) -> String {
        var header = sources.count < matchCount
            ? "Insgesamt passen \(matchCount) Alben der Sammlung. Hier eine Auswahl von \(sources.count)"
            : "Insgesamt passen \(matchCount) Alben der Sammlung – hier alle"
        if let count = request.count { header += " (gewünscht: \(count) Vorschläge)" }
        var parts = [header + ":"] + sources.map { "[\($0.number)] \($0.text)" }
        if let overview, !overview.isEmpty {
            parts += ["", "Übersicht über alle \(matchCount) passenden Alben (von MacCortex ausgezählt):", overview]
        }
        parts += ["", "Frage: " + question]
        if let languageInstruction { parts.append(languageInstruction) }
        return parts.joined(separator: "\n")
    }

    /// Antwort, wenn kein Album passt (ohne Modellaufruf).
    static var noAlbumsAnswer: String { String(localized: "I can’t find any matching albums in your music collection.") }
}

/// Welche Alben die Liste mit Cover und ▶︎ unter einer Musik-Antwort zeigt – reine Logik, gut testbar.
struct MusicSourceSelection: Equatable {
    /// So viele Alben sind sofort sichtbar; der Rest kommt mit „Alle anzeigen“.
    static let visibleCount = 8

    /// Zitierte Alben in der Reihenfolge der Antwort – oder, wenn die fertige Antwort keines zitiert,
    /// alle passenden Alben, die dem Modell vorlagen.
    let albums: [ChatSource]
    /// true: die Antwort zitiert Alben; false: die passenden Alben ohne Zitat.
    let isCited: Bool

    /// - Parameter isFinal: Erst wenn die Antwort fertig ist, zeigt eine Antwort ohne Zitat die passenden Alben –
    ///   sonst stünden sie kurz da und würden dann von den zitierten ersetzt.
    init(sources: [ChatSource], cited: [Int], isFinal: Bool) {
        var seen = Set<Int>()
        let recommended = cited.filter { seen.insert($0).inserted }
            .compactMap { number in sources.first { $0.number == number } }
        if !recommended.isEmpty || !isFinal {
            albums = recommended
            isCited = true
        } else {
            albums = sources
            isCited = false
        }
    }

    /// Gibt es mehr Alben als die sofort sichtbaren?
    var hasMore: Bool { albums.count > Self.visibleCount }

    /// Die sichtbaren Alben: die ersten acht oder alle.
    func shown(expanded: Bool) -> [ChatSource] {
        expanded ? albums : Array(albums.prefix(Self.visibleCount))
    }
}
