import Foundation

// MARK: Filmfragen im Chat

extension ChatService {
    /// Kandidaten zu einer Filmfrage: passende Filme der ganzen Sammlung, als nummerierte Quellen.
    /// `excluding`: schon empfohlene Filme (bei Folgefragen).
    func filmSources(
        for request: FilmRequest, question: String, films: [ChatFilm], excluding excluded: Set<Int64>, index: VectorIndex
    ) async throws -> (sources: [ChatSource], matchCount: Int, overview: String?) {
        guard !films.isEmpty else { return ([], 0, nil) }
        var matches = FilmCandidates.matching(films, request: request, excluding: excluded)
        var ranked = false
        // Nur ein Wunsch („etwas Spannendes“, „mit Zeitreisen“): Filme, deren Steckbrief (Handlung, Regie,
        // Besetzung) ihm am nächsten kommt – bei Jahren nur aus dieser Zeit. Bei Genre oder Person bleibt es
        // bei den festen Treffern; passt keiner, sagt die Antwort das.
        if request.genres.isEmpty, request.people.isEmpty, !request.wish.isEmpty {
            let similar = try await similarFilms(to: request.wish, films: films, index: index)
            matches = FilmCandidates.matching(similar, request: request, excluding: excluded)
            ranked = true
        }
        var generator = SystemRandomNumberGenerator()
        let chosen = FilmCandidates.lines(
            for: FilmCandidates.selection(matches, request: request, ranked: ranked, using: &generator)
        )
        let sources = chosen.enumerated().map { offset, entry in
            ChatSource(
                number: offset + 1, path: entry.film.path, location: nil, text: entry.line, score: 0,
                artwork: entry.film.artworkFile ?? ""
            )
        }
        // Bei der Suche nach Bedeutung ist „passend“ keine feste Zahl – dann zählt die Auswahl.
        let matchCount = ranked ? chosen.count : matches.count
        let overview = matchCount > chosen.count ? FilmCandidates.overview(of: matches) : nil
        return (sources, matchCount, overview)
    }

    /// Filme, deren Steckbrief dem Text am nächsten kommt (nur Filme, nicht Dokumente oder Alben).
    private func similarFilms(to text: String, films: [ChatFilm], index: VectorIndex) async throws -> [ChatFilm] {
        guard let query = try await embedder.embed([text]).first else { return [] }
        let filmChunks = try await store.chunkIDs(matching: ResolvedSearchFilter(mediaKinds: [MediaItemKind.film.rawValue]))
        let matches = index.restricted(to: filmChunks).search(query, limit: 160)
        let paths = try await store.chunkPaths(ids: matches.map(\.chunkID))
        let byPath = Dictionary(films.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        return matches.compactMap { match in
            guard let path = paths[match.chunkID], seen.insert(path).inserted else { return nil }
            return byPath[path]
        }
    }

    /// Streamt die Antwort auf eine Filmfrage.
    func answerFilm(
        model: String, question: String, sources: [ChatSource], matchCount: Int, overview: String? = nil,
        request: FilmRequest, history: [ChatMessage], think: Bool?, numCtx: Int?
    ) -> AsyncThrowingStream<OllamaChatChunk, Error> {
        let messages = [ChatMessage(role: .system, content: FilmPrompt.systemPrompt)]
            + Array(history.suffix(historyLimit))
            + [ChatMessage(role: .user, content: FilmPrompt.contextMessage(
                question: question, sources: sources, matchCount: matchCount, request: request, overview: overview,
                languageInstruction: AnswerLanguage.instruction(
                    for: question, previousQuestions: AnswerLanguage.previousQuestions(in: history)
                )
            ))]
        return ollama.chatStream(model: model, messages: messages, think: think, numCtx: numCtx, temperature: 0.5)
    }
}

/// „Als Filmsammlung speichern“ unter einer Film-Antwort – reine Logik, gut testbar.
enum FilmCollectionBuilder {
    /// Höchstens so viele Filme – so viele bekommt das Modell auch höchstens.
    static let maxFilms = FilmCandidates.maxCandidatesForAll

    /// Die Filme in der Reihenfolge der Liste (zitierte in der Reihenfolge der Antwort), ohne Doppelte und
    /// ohne Alben – höchstens `maxFilms`.
    static func candidates(
        _ sources: [ChatSource], byPath: [String: MediaCollectionCandidate]
    ) -> [MediaCollectionCandidate] {
        var seen = Set<String>()
        return Array(sources.compactMap { byPath[$0.path] }
            .filter { $0.kind == .films && seen.insert($0.membershipKey).inserted }
            .prefix(maxFilms))
    }
}

/// Prompt für Filmfragen – reine Funktionen, gut testbar.
enum FilmPrompt {
    static let systemPrompt = """
        Du bist MacCortex, ein Filmberater auf dem Mac des Nutzers. Du empfiehlst Filme ausschließlich aus seiner \
        eigenen Filmsammlung.

        Die letzte Nachricht enthält eine nummerierte Liste von Filmen aus seiner Sammlung, die zur Frage passen – \
        mit Genres, Regie, Besetzung, Laufzeit und Bewertung, soweit bekannt.

        Regeln:
        - Empfiehl nur Filme aus dieser Liste. Nenne keinen Film, der nicht in der Liste steht – auch nicht als Vergleich, Ergänzung oder Tipp.
        - Nenne jeden Film als „Titel (Jahr)“ und belege ihn mit seiner Nummer, z. B. [3]. Fragt der Nutzer auf Englisch, darfst du den englischen Titel nennen, wenn er in der Liste steht.
        - Begründe jede Empfehlung in ein bis zwei Sätzen. Dafür darfst du dein Wissen über den Film nutzen (Handlung, Stil, Bedeutung, Ruf). Erfinde keine Details, bei denen du unsicher bist. Regie, Besetzung, Laufzeit und Bewertung nimm aus der Liste.
        - Empfiehl drei bis fünf Filme, wenn keine andere Anzahl gewünscht ist. Fragt der Nutzer, welche Filme er hat (von einer Regie, mit einem Schauspieler, aus einer Zeit, eines Genres), zähle die passenden Filme der Liste auf.
        - Will der Nutzer alle sehen („alle auflisten“, „list all“), zähle alle Filme der Liste auf, auch die schon genannten. Ist die Liste nur eine Auswahl, sag das.
        - Bei „die besten“ oder „Klassiker“ wähle Filme mit gutem Ruf und hoher Bewertung; sonst achte auf Abwechslung (verschiedene Jahrzehnte und Genres).
        - Die Kopfzeile nennt, wie viele Filme der Sammlung insgesamt passen. Ist die Liste kürzer, ist sie nur eine Auswahl: Nenne dann die Gesamtzahl aus der Kopfzeile – nie die Länge der Liste als Gesamtzahl – und sage, dass du eine Auswahl zeigst. Zahlen je Jahrzehnt, Genre oder Regie nimm nur aus der Übersicht, zähle nicht selbst.
        - Passt kein Film aus der Liste zur Frage, sage das klar.
        - Antworte in der Sprache der Frage, knapp, ohne Einleitungsfloskeln.
        - Keine Tabellen – nutze Aufzählungen.
        """

    static func contextMessage(
        question: String, sources: [ChatSource], matchCount: Int, request: FilmRequest, overview: String? = nil,
        languageInstruction: String? = nil
    ) -> String {
        var header = sources.count < matchCount
            ? "Insgesamt passen \(matchCount) Filme der Sammlung. Hier eine Auswahl von \(sources.count)"
            : "Insgesamt passen \(matchCount) Filme der Sammlung – hier alle"
        if let count = request.count { header += " (gewünscht: \(count) Vorschläge)" }
        var parts = [header + ":"] + sources.map { "[\($0.number)] \($0.text)" }
        if let overview, !overview.isEmpty {
            parts += ["", "Übersicht über alle \(matchCount) passenden Filme (von MacCortex ausgezählt):", overview]
        }
        parts += ["", "Frage: " + question]
        if let languageInstruction { parts.append(languageInstruction) }
        return parts.joined(separator: "\n")
    }

    /// Antwort, wenn kein Film passt (ohne Modellaufruf).
    static var noFilmsAnswer: String { String(localized: "I can’t find any matching films in your film collection.") }

    /// Zeile in der Quellenliste: „Krieg der Sterne (1977)“ und die Genres („Science Fiction, Abenteuer“) –
    /// ohne die deutschen Beschriftungen der Modell-Liste (Regie, Bewertung).
    static func titleAndGenres(of source: ChatSource) -> (title: String, genres: String?) {
        let firstLine = source.text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        let parts = firstLine.components(separatedBy: " · ")
        let genres = parts.dropFirst().first { part in
            !part.hasPrefix("engl. ") && !part.hasPrefix("Regie: ") && !part.hasPrefix("mit ")
                && !part.hasPrefix("Bewertung ") && !part.contains(where: \.isNumber)
        }
        return (parts.first ?? firstLine, genres)
    }
}
