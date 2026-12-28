import Foundation

/// Eine nummerierte Quelle, die dem Sprachmodell als Kontext mitgegeben wird.
struct ChatSource: Sendable, Identifiable, Equatable, Codable {
    let number: Int
    let path: String
    let location: String?
    let text: String
    let score: Float
    /// Ordnerquelle [O1], [O2] … (Ordnerfragen) – nil für Fundstellen in Dateien.
    var folder: ChatFolderInfo? = nil
    /// Musik: Cover-Datei des Albums (in MacCortex' Cover-Ordner) – damit der Chat das Cover ohne Index zeigt.
    /// "" = Album ohne Cover; nil = noch nicht bekannt (ältere Chats, Dokumente).
    var artwork: String? = nil
    /// Identische Kopien an anderen Orten (siehe `CopyPreference`); fehlt in älteren Chats.
    var otherLocations: [String]? = nil
    /// Gesetzt, wenn nur der Dateiname bekannt ist (z. B. ein Bild ohne Text, eine Datei nur in der Cloud) –
    /// die Quelle kam über ihren Namen dazu, `text` beschreibt das für das Modell.
    var unsearchedContent: FileStatus? = nil

    var id: String { reference }
    var isFolder: Bool { folder != nil }
    /// Verweis ohne Klammern: „3“ bzw. „O3“.
    var reference: String { isFolder ? "O\(number)" : String(number) }
    var url: URL { URL(fileURLWithPath: path, isDirectory: isFolder) }
    var fileName: String { url.lastPathComponent }

    var label: String {
        [fileName, location].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Was das Modell zu einem Ordner erfährt.
struct ChatFolderInfo: Sendable, Equatable, Codable {
    var matchCount: Int
    var fileCount: Int
    var examples: [String]
    var subfolders: [String]
    var categories: [String] = []
    /// Der Ordnername passt zur Frage (Stichwort oder sinngemäß). Fehlt in älteren Chats.
    var nameMatches: Bool? = nil
}

/// Ordnerquellen und – bei Ortsfragen – die Dateien, die am ehesten gemeint sind.
struct FolderRetrieval: Sendable {
    var folders: [ChatSource] = []
    var leadFiles: [String] = []
}

extension [ChatSource] {
    /// Dieselben Quellen mit nachgezogenen Pfaden – nil, wenn keine betroffen ist.
    func remapped(_ remap: PathRemap) -> [ChatSource]? {
        func affected(_ source: ChatSource) -> Bool {
            ([source.path] + (source.otherLocations ?? [])).contains { remap.mapped($0) != nil }
        }
        guard contains(where: affected) else { return nil }
        return map { source in
            guard affected(source) else { return source }
            let path = remap.mapped(source.path) ?? source.path
            return ChatSource(
                number: source.number, path: path, location: source.location, text: source.text, score: source.score,
                folder: source.folder, otherLocations: source.otherLocations.map { $0.map { remap.mapped($0) ?? $0 } },
                unsearchedContent: source.unsearchedContent
            )
        }
    }
}

/// RAG: passende Textstellen finden und daraus die Anfrage an das Chat-Modell bauen.
struct ChatService: Sendable {
    let store: IndexStore
    let embedder: TextEmbedder
    let ollama: OllamaService
    /// Eingelesene Wurzelordner – für den Speicherort je Quelle und den System-Prompt.
    var roots = IndexRoots([])
    /// Bereich des Chats (Ordner oder Mappe); der Index für die Suche muss dazu passend eingeschränkt sein
    /// (`scopedIndex`).
    var scope = ResolvedChatScope.all

    var minimumScore: Float = 0.40
    var relativeWindow: Float = 0.20
    var candidateChunks = 40
    var maxSources = 8
    var characterBudget = 8_000
    /// Höchstens so viele Dateien, die nur über ihren Namen zur Frage passen (siehe `nameSources`).
    var maxNameSources = 3
    var historyLimit = 6

    /// Fundstellen zu einer Frage – und ob sie als Folgefrage behandelt wurde.
    struct SourceRetrieval: Sendable, Equatable {
        var sources: [ChatSource] = []
        /// Mit Bezug auf die vorige Frage gesucht (und deren Quellen übernommen).
        var isFollowUp = false
    }

    /// Sucht die passenden Stellen zur Frage. Leeres Ergebnis = keine belastbare Grundlage.
    /// `limit`: weniger Stellen (bei eindeutigen Ordnerfragen), sonst `maxSources`.
    ///
    /// Folgefragen (`FollowUp`) suchen mit den Vorfragen und übernehmen zuerst die Quellen der vorigen Antwort
    /// (`previousSources`, zitierte zuerst). Bringt eine Frage neue Inhaltswörter mit, wird zusätzlich eigenständig
    /// gesucht – ist es ein neues Thema, zählt nur diese Suche.
    func retrieveSources(
        question: String, previousQuestions: [String], previousSources: PreviousSources = PreviousSources(), index: VectorIndex,
        limit: Int? = nil
    ) async throws -> SourceRetrieval {
        guard !index.isEmpty else { return SourceRetrieval() }
        let count = limit.map { min($0, maxSources) } ?? maxSources
        let budget = characterBudget * count / maxSources
        let analysis = FollowUp.analyze(question, previousQuestions: previousQuestions)
        let context = ChatPrompt.contextQuestions(for: question, previousQuestions: previousQuestions)

        switch analysis.kind {
        case .first:
            let found = try await search(question, index: index)
            return SourceRetrieval(sources: try await select(found, count: count, budget: budget))
        case .followUp:
            break
        case .maybeNewTopic:
            // Beide Suchen; die Entscheidung stützt sich auf die besten Treffer.
            let standalone = try await search(question, index: index)
            let contextual = try await search((context + [question]).joined(separator: " "), index: index)
            let probe = 8
            let details = try await store.chunkDetails(ids: Array(standalone.prefix(probe).map(\.id) + contextual.prefix(probe).map(\.id)))
            func hits(_ chunks: [RetrievedChunk]) -> [FollowUp.Hit] {
                chunks.prefix(probe).compactMap { chunk in details[chunk.id].map { FollowUp.Hit(path: $0.path, text: $0.text) } }
            }
            if FollowUp.isNewTopic(
                newWords: analysis.newWords, topicWords: FollowUp.topicWords(of: context),
                standalone: hits(standalone), contextual: hits(contextual)
            ) {
                return SourceRetrieval(sources: try await select(standalone, count: count, budget: budget))
            }
            let found = try await select(contextual, count: count, budget: budget)
            return SourceRetrieval(sources: ChatPrompt.merged(previous: reusable(previousSources), found: found,
                                                              maxSources: count, characterBudget: budget), isFollowUp: true)
        }
        let found = try await select(
            try await search((context + [question]).joined(separator: " "), index: index), count: count, budget: budget
        )
        return SourceRetrieval(sources: ChatPrompt.merged(previous: reusable(previousSources), found: found,
                                                          maxSources: count, characterBudget: budget), isFollowUp: true)
    }

    /// Bedeutung und Stichwörter zur selben Anfrage.
    private func search(_ query: String, index: VectorIndex) async throws -> [RetrievedChunk] {
        var retriever = HybridRetriever(
            store: store, embedder: embedder,
            minimumScore: minimumScore, relativeWindow: relativeWindow, candidatesPerList: candidateChunks
        )
        retriever.folders = scope.folders
        retriever.files = scope.files
        return try await retriever.retrieve(semanticQuery: query, keywordQuery: query, index: index)
    }

    private func select(_ ranked: [RetrievedChunk], count: Int, budget: Int) async throws -> [ChatSource] {
        let matches = ranked.map { VectorIndex.Match(chunkID: $0.id, score: $0.similarity) }
        let details = try await store.chunkDetails(ids: matches.map(\.chunkID))
        let sources = ChatPrompt.selectSources(matches: matches, details: details, maxSources: count, characterBudget: budget)
        return try await preferringLocalCopies(sources)
    }

    /// Dateien ohne gelesenen Inhalt (Bilder ohne Text, Dateien nur in der Cloud, Archive, E-Books …), deren Name
    /// klar zur Frage passt (`FileNameMatch.isChatMatch`) – sonst sähe der Chat sie nie. Kopien mit gleichem Namen und
    /// gleicher Größe werden eine Quelle, die lokale vorne. Heißt eine der Quellen in `existing` genauso (meist dieselbe
    /// Datei, z. B. eine Kopie nur in der Cloud), kommt die Datei dort zu den weiteren Orten statt als eigene Quelle.
    func nameSources(question: String, existing: [ChatSource]) async throws -> (new: [ChatSource], existing: [ChatSource]) {
        let found = try await nameSources(question: question, excluding: existing)
        var updated = existing
        var new: [ChatSource] = []
        for source in found {
            guard let index = updated.firstIndex(where: { !$0.isFolder && $0.fileName.lowercased() == source.fileName.lowercased() })
            else {
                new.append(source)
                continue
            }
            let target = updated[index]
            let others = (target.otherLocations ?? []) + [source.path] + (source.otherLocations ?? [])
            for position in updated.indices where updated[position].path == target.path {
                let current = updated[position]
                updated[position] = ChatSource(
                    number: current.number, path: current.path, location: current.location, text: current.text,
                    score: current.score, folder: current.folder, artwork: current.artwork,
                    otherLocations: CopyPreference.ordered(others.filter { $0 != current.path }),
                    unsearchedContent: current.unsearchedContent
                )
            }
        }
        return (new, updated)
    }

    func nameSources(question: String, excluding existing: [ChatSource]) async throws -> [ChatSource] {
        let words = FileNameMatch.chatQueryWords(question)
        guard words.count >= 2 else { return [] }
        var filter = ResolvedSearchFilter()
        filter.folders = scope.folders
        let hits = try await store.fileNameHits(query: words, filter: filter, requiringHalf: false)
            .filter { $0.status != .indexed && FileNameMatch.isChatMatch($0.score) && scope.contains($0.path) }
        let known = Set(existing.flatMap { [$0.path] + ($0.otherLocations ?? []) })

        var groups: [(key: String, hits: [FileNameMatch.Hit])] = []
        for hit in FileNameMatch.ranked(hits) {
            let key = (hit.path as NSString).lastPathComponent.lowercased() + "|\(hit.size)"
            if let index = groups.firstIndex(where: { $0.key == key }) {
                groups[index].hits.append(hit)
            } else {
                groups.append((key, [hit]))
            }
        }
        // Steht eine der Kopien schon unter den Quellen, entfällt die ganze Gruppe.
        groups = Array(groups.filter { !$0.hits.contains { known.contains($0.path) } }.prefix(maxNameSources))
        return groups.map { group in
            let order = CopyPreference.ordered(group.hits.map(\.path))
            let status = group.hits.first { $0.path == order[0] }?.status ?? group.hits[0].status
            return ChatSource(
                number: 0, path: order[0], location: nil, text: ChatPrompt.nameOnlyNote(for: status, path: order[0]),
                score: 0, otherLocations: order.count > 1 ? Array(order.dropFirst()) : nil, unsearchedContent: status
            )
        }
    }

    /// Jede Quelle zeigt auf die bevorzugte Kopie (lokal statt Cloud) und kennt ihre weiteren Orte.
    /// Der Text bleibt derselbe – identische Kopien haben identische Abschnitte.
    func preferringLocalCopies(_ sources: [ChatSource]) async throws -> [ChatSource] {
        let files = sources.filter { !$0.isFolder }
        guard !files.isEmpty else { return sources }
        let known = try await store.copies(of: files.map(\.path))
        return sources.map { source in
            guard !source.isFolder, let hash = known.hashes[source.path], let group = known.copies[hash], group.count > 1
            else { return source }
            let order = CopyPreference.ordered([source.path] + group)
            return ChatSource(
                number: source.number, path: order[0], location: source.location, text: source.text, score: source.score,
                folder: source.folder, artwork: source.artwork, otherLocations: Array(order.dropFirst()),
                unsearchedContent: source.unsearchedContent
            )
        }
    }

    /// Quellen der vorigen Antwort, die noch taugen: Dateien, die es noch gibt – und die im Bereich liegen.
    private func reusable(_ previous: PreviousSources) -> PreviousSources {
        func usable(_ source: ChatSource) -> Bool {
            guard !source.isFolder, FileManager.default.fileExists(atPath: source.path) else { return false }
            guard !scope.isAll else { return true }
            return scope.files.contains(source.path) || CollectionFolders.isInside(source.path, scope.folders)
        }
        return PreviousSources(cited: previous.cited.filter(usable), other: previous.other.filter(usable))
    }

    /// Der Index, eingeschränkt auf den Bereich des Chats (unverändert bei „Alle Dokumente“).
    func scopedIndex(_ index: VectorIndex) async throws -> VectorIndex {
        if !scope.files.isEmpty || !scope.folders.isEmpty {
            var allowed = try await store.chunkIDs(forFiles: scope.files)
            allowed.formUnion(try await store.chunkIDs(inFolders: scope.folders))
            return index.restricted(to: allowed)
        }
        // Bereich ohne Ordner und Dateien (leere Mappe): nichts durchsuchen.
        return scope.isAll ? index : index.restricted(to: [])
    }

    /// Ordnerquellen [O1] … für Ordner- und Ortsfragen; sonst leer. Bei Ortsfragen („Wo ist meine Diplomarbeit?“)
    /// dazu die Dateien aus den besten Ordnern, deren Name passt – ihr Text nennt das Gesuchte oft gar nicht.
    func retrieveFolders(for question: FolderQuestion, index: VectorIndex) async throws -> FolderRetrieval {
        guard question.intent != .none else { return FolderRetrieval() }
        var suggester = FolderSuggester(store: store, embedder: embedder, roots: roots)
        suggester.scope = scope
        let suggestions = try await suggester.suggest(for: question, index: index)
        // Nur aus dem obersten Ordner, dessen Name passt – dem wahrscheinlichsten Ort. Weitere Ordner mit nur
        // sinngemäß ähnlichem Namen („Vertrag“ zu „Darlehensvertrag“) brächten eher Rauschen.
        let leadFiles = question.intent == .location
            ? suggestions.first(where: \.nameMatches).flatMap(\.leadFile).map { [$0] } ?? []
            : []
        let folders = suggestions.enumerated().map { offset, suggestion in
            ChatSource(
                number: offset + 1, path: suggestion.path, location: nil, text: "", score: Float(suggestion.score),
                folder: ChatFolderInfo(
                    matchCount: suggestion.matchCount, fileCount: suggestion.fileCount, examples: suggestion.examples,
                    subfolders: suggestion.subfolders, categories: suggestion.categories,
                    nameMatches: suggestion.nameMatches
                )
            )
        }
        return FolderRetrieval(folders: folders, leadFiles: leadFiles)
    }

    /// Fundstellen für Dateien, die noch nicht dabei sind – mit dem Anfang ihres Textes.
    func leadSources(paths: [String], excluding existing: [ChatSource]) async -> [ChatSource] {
        let known = Set(existing.map(\.path))
        var result: [ChatSource] = []
        for path in paths where !known.contains(path) && !result.contains(where: { $0.path == path }) {
            let text = (try? await store.leadingText(path: path, maxCharacters: 600)) ?? ""
            result.append(ChatSource(
                number: 0, path: path, location: nil,
                text: text.isEmpty ? "(Kein Text erkannt, z. B. ein Scan.)" : text, score: 0
            ))
        }
        return result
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
        let messages = ChatPrompt.messages(
            history: Array(history.suffix(historyLimit)), question: question, sources: sources, roots: roots,
            scope: scope.scope
        )
        return ollama.chatStream(model: model, messages: messages, think: think, numCtx: numCtx, temperature: 0.3, keepAlive: keepAlive)
    }
}

/// Quellen der vorigen Antwort für eine Folgefrage.
struct PreviousSources: Sendable, Equatable {
    /// In der Antwort zitiert – kommen zuerst.
    var cited: [ChatSource] = []
    /// Nicht zitiert – nur, wenn Platz bleibt.
    var other: [ChatSource] = []
}

/// Prompt-Aufbau und Verarbeitung der Quellenverweise – reine Funktionen, gut testbar.
enum ChatPrompt {
    /// Antwort, wenn keine Quelle passt (ohne Modellaufruf) – in der Sprache der Oberfläche.
    static var noSourcesAnswer: String { String(localized: "I can’t find anything about this in your documents.") }
    /// Dasselbe für einen Chat, der auf Ordner oder eine Mappe beschränkt ist.
    static func noSourcesAnswer(in scope: ChatScope?) -> String {
        guard let scope, !scope.isAll else { return noSourcesAnswer }
        return String(localized: "I can’t find anything about this in “\(scope.title)”.")
    }
    /// Dieselbe Aussage für den (deutschen) System-Prompt; das Modell antwortet in der Sprache der Frage.
    static let promptNoSourcesAnswer = "Dazu finde ich nichts in deinen Dokumenten."
    static let sourceScheme = "maccortex-source"

    /// System-Prompt; mit den Namen der eingelesenen Ordner, damit das Modell weiß, woher die Quellen stammen.
    static func systemPrompt(roots: IndexRoots = IndexRoots([]), scope: ChatScope = .all) -> String {
        var folders = roots.names.isEmpty ? "" : " MacCortex hat diese Ordner des Nutzers eingelesen: \(roots.names.joined(separator: ", "))."
        if let description = scope.promptDescription {
            folders += " Der Nutzer hat die Suche auf \(description) beschränkt – alle Quellen stammen nur daraus."
        }
        let noSources = scope.promptLocation.map { "Dazu finde ich \($0) nichts." } ?? promptNoSourcesAnswer
        return """
            Du bist MacCortex, ein persönlicher Assistent auf dem Mac des Nutzers, der Fragen ausschließlich anhand seiner Dokumente beantwortet.

            Die Quellen sind die zur Frage passenden Ausschnitte aus den Dokumenten in den eingelesenen Ordnern.\(folders) \
            Zu jeder Quelle steht ihr Speicherort: der Ordner, in dem die Datei liegt, ab dem eingelesenen Ordner. \
            Der Speicherort sagt nur, wo die Datei auf dem Mac liegt – nichts über ihren Inhalt.

            Regeln:
            - Nutze nur die Informationen aus den nummerierten Quellen in der letzten Nachricht. Ergänze kein Allgemeinwissen.
            - Belege jede Aussage mit der passenden Quellennummer in eckigen Klammern, z. B. [1] oder [2][3].
            - Nenne einen Speicherort nur, wenn nach dem Ablageort gefragt ist oder ein Dateiname genau zur Frage passt. Nenne nur Ordner, die bei den Quellen stehen – erfinde keine. Behaupte nicht, du hättest keinen Zugriff auf die Ordner: Du siehst die passenden Ausschnitte daraus.
            - „Auch gespeichert in“ nennt identische Kopien derselben Datei an anderen Orten. Zähle diese Orte nur auf, wenn nach dem Ablageort gefragt ist.
            - Steht bei einer Quelle „Nur der Dateiname ist bekannt“, gibt es diese Datei, aber ihr Inhalt ist dir unbekannt. Nenne sie, wenn ihr Name zur Frage passt, und sage dazu, dass du ihren Inhalt nicht kennst. Erfinde nichts über ihren Inhalt.
            - Stehen zusätzlich Ordner mit [O1], [O2] … dabei und fragt der Nutzer nach Ordnern oder Ablageorten, antworte mit diesen Ordnern: Schreibe den Ordnerpfad aus und belege ihn mit seinem Verweis, als normalen Text ohne Code-Formatierung, z. B. „Documents/Finanzen/Versicherungen“ [O1]. Nenne keine anderen Ordner. „Dateien im Index“ zählt alle Dateien im Ordner, „davon zum Thema gefunden“ nur die passenden.
            - Fragt der Nutzer, wo etwas Eigenes liegt (z. B. „Wo ist meine Diplomarbeit?“), nenne zuerst den wahrscheinlichsten Ort – die passende Datei oder einen Ordner, dessen Name zur Frage passt – und erst danach kurz andere Funde. Ein passender Ordnername ist ein guter Hinweis, auch wenn darin keine Textstellen zum Thema gefunden wurden (z. B. bei Scans).
            - Wenn weder Quellen noch Ordner die Frage beantworten, sage klar: „\(noSources)“ Erfinde nichts und vermute keine Gründe, warum etwas fehlt (etwa nicht eingelesene Ordner). Beginne nicht mit diesem Satz, wenn Quellen oder Ordner die Frage zumindest teilweise beantworten.
            - Antworte in der Sprache der Frage, knapp und gut strukturiert. Nutze Aufzählungen, wenn es hilft, aber keine Tabellen.
            """
    }

    /// Vorfragen, die eine Folgefrage zum Suchen braucht: die letzte – und folgt sie selbst auf eine andere, weiter
    /// zurück bis zur Frage, die das Thema setzt. Höchstens zwei, gleiche Fragen nur einmal.
    static func contextQuestions(for question: String, previousQuestions: [String]) -> [String] {
        var context: [String] = []
        for previous in previousQuestions.reversed() where previous != question && !context.contains(previous) {
            context.insert(previous, at: 0)
            if context.count == 2 || !dependsOnPrevious(previous) { break }
        }
        return context
    }

    /// Suchanfrage einer Folgefrage („Und 1900?“, „Fasse das zusammen.“): mit den Vorfragen, damit die Suche
    /// den Bezug behält.
    static func followUpQuery(question: String, previousQuestions: [String]) -> String {
        (contextQuestions(for: question, previousQuestions: previousQuestions) + [question]).joined(separator: " ")
    }

    /// Sehr kurz oder mit Verweis. Eine kurze, eigenständige Frage („Was steht zu Scrum in meinen Dokumenten?“)
    /// setzt dagegen ein Thema.
    static func dependsOnPrevious(_ question: String) -> Bool {
        guard question.split(whereSeparator: \.isWhitespace).count >= 5 else { return true }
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

    /// Quellen der vorigen Antwort zum Wiederverwenden (ohne Ordner): zitierte und übrige.
    static func reusableSources(of answer: ChatTurn) -> PreviousSources {
        guard answer.role == .assistant, answer.state == .done else { return PreviousSources() }
        let cited = citedNumbers(in: answer.text)
        let files = answer.sources.filter { !$0.isFolder }
        return PreviousSources(cited: files.filter { cited.contains($0.number) }, other: files.filter { !cited.contains($0.number) })
    }

    /// Zitierte vorige Quellen zuerst, dann neue Funde, dann – falls Platz bleibt – die übrigen vorigen Quellen;
    /// ohne doppelte Texte, innerhalb von Anzahl und Zeichenbudget, neu nummeriert.
    static func merged(previous: PreviousSources, found: [ChatSource], maxSources: Int, characterBudget: Int) -> [ChatSource] {
        var result: [ChatSource] = []
        var seen = Set<String>()
        var used = 0
        func take(_ source: ChatSource) {
            guard result.count < maxSources, seen.insert(source.text).inserted else { return }
            guard used + source.text.count <= characterBudget || result.isEmpty else { return }
            used += source.text.count
            result.append(source)
        }
        previous.cited.forEach(take)
        found.forEach(take)
        previous.other.forEach(take)
        return renumbered(result)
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

    static func contextMessage(
        question: String, sources: [ChatSource], roots: IndexRoots = IndexRoots([]), languageInstruction: String? = nil
    ) -> String {
        let files = sources.filter { !$0.isFolder }.map { source in
            "[\(source.number)] Datei: \(source.fileName)" + (source.location.map { " · \($0)" } ?? "")
                + "\nSpeicherort der Datei: \(roots.displayFolder(ofFile: source.path))"
                + copiesLine(source, roots: roots)
                + "\n" + source.text
        }
        let folders = sources.compactMap { source in source.folder.map { folderBlock(source, $0, roots: roots) } }
        var parts: [String] = []
        if !files.isEmpty { parts.append("Quellen:\n\n" + files.joined(separator: "\n\n")) }
        if !folders.isEmpty {
            parts.append("Ordner (aus den eingelesenen Ordnern, passend zur Frage):\n\n" + folders.joined(separator: "\n\n"))
        }
        let question = ["Frage: " + question, languageInstruction].compactMap { $0 }.joined(separator: "\n")
        return (parts + [question]).joined(separator: "\n\n")
    }

    /// Identische Kopien als eine Zeile: höchstens drei Orte, dann „und N weitere“.
    static func copiesLine(_ source: ChatSource, roots: IndexRoots) -> String {
        guard let others = source.otherLocations, !others.isEmpty else { return "" }
        let shown = others.prefix(3).map { roots.displayFolder(ofFile: $0) }
        let more = others.count > 3 ? " und \(others.count - 3) weitere" : ""
        return "\nAuch gespeichert in: " + shown.joined(separator: "; ") + more
    }

    /// Was das Modell zu einer Datei erfährt, von der nur der Name bekannt ist (Daten des Prompts, deshalb deutsch).
    static func nameOnlyNote(for status: FileStatus, path: String) -> String {
        let reason: String
        switch status {
        case .cloudOnly: reason = "sie liegt nur in der Cloud und ist nicht heruntergeladen"
        case .tooLarge: reason = "sie ist größer als die eingestellte Grenze"
        case .noText: reason = "sie enthält keinen lesbaren Text"
        case .failed: reason = "sie konnte nicht gelesen werden"
        case .nameOnly, .indexed:
            let fileExtension = (path as NSString).pathExtension
            reason = DocumentKind(fileExtension: fileExtension) == .image
                ? "es ist ein Bild ohne erkannten Text"
                : "das Format .\(fileExtension.lowercased()) wird nicht gelesen"
        }
        return "Nur der Dateiname ist bekannt – der Inhalt wurde nicht gelesen (\(reason))."
    }

    /// Dateiquellen neu durchnummerieren (1, 2, …) – z. B. nachdem Dateien vorangestellt wurden.
    static func renumbered(_ sources: [ChatSource]) -> [ChatSource] {
        sources.enumerated().map { offset, source in
            ChatSource(
                number: offset + 1, path: source.path, location: source.location, text: source.text,
                score: source.score, folder: source.folder, otherLocations: source.otherLocations,
                unsearchedContent: source.unsearchedContent
            )
        }
    }

    static func folderBlock(_ source: ChatSource, _ info: ChatFolderInfo, roots: IndexRoots) -> String {
        var lines = ["[O\(source.number)] Ordner: \(roots.displayPath(ofFolder: source.path))"]
        if !info.categories.isEmpty { lines.append("Kategorie: " + info.categories.joined(separator: ", ")) }
        // Ohne Treffer keine „0 gefunden“ – das liest das Modell sonst als Beleg gegen den Ordner.
        var counts = ["Dateien im Index: \(info.fileCount)"]
        if info.matchCount > 0 { counts.append("davon zum Thema gefunden: \(info.matchCount)") }
        if info.nameMatches == true { counts.append("Ordnername passt zur Frage") }
        lines.append(counts.joined(separator: " · "))
        if !info.subfolders.isEmpty { lines.append("Unterordner u. a.: " + info.subfolders.joined(separator: ", ")) }
        if !info.examples.isEmpty { lines.append("Beispiele: " + info.examples.joined(separator: ", ")) }
        return lines.joined(separator: "\n")
    }

    static func messages(
        history: [ChatMessage], question: String, sources: [ChatSource], roots: IndexRoots = IndexRoots([]),
        scope: ChatScope = .all
    ) -> [ChatMessage] {
        [ChatMessage(role: .system, content: systemPrompt(roots: roots, scope: scope))]
            + history
            + [ChatMessage(role: .user, content: contextMessage(
                question: question, sources: sources, roots: roots,
                languageInstruction: AnswerLanguage.instruction(
                    for: question, previousQuestions: AnswerLanguage.previousQuestions(in: history)
                )
            ))]
    }

    /// Block-Markdown für die einfache Inline-Darstellung aufbereiten:
    /// Aufzählungen (`*`, `-`) → „•“, Überschriften (`#`) → fett, Tabellen → Zeilen (siehe `flattenedTables`).
    static func displayMarkdown(_ text: String) -> String {
        flattenedTables(text.components(separatedBy: "\n")).map { line -> String in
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

    /// Tabellen kann die Inline-Darstellung nicht zeigen (die Striche stünden roh da). Darum: Kopfzeile fett,
    /// Trennzeile weg, jede Zeile ein Punkt – Zellen mit „ · “ verbunden. Nur mit Kopf- und Trennzeile, wie im Export.
    static func flattenedTables(_ lines: [String]) -> [String] {
        var result: [String] = []
        var index = 0
        func row(_ line: String) -> String {
            MarkdownHTML.cells(line).filter { !$0.isEmpty }.joined(separator: " · ")
        }
        while index < lines.count {
            let line = lines[index]
            guard line.trimmingCharacters(in: .whitespaces).hasPrefix("|"), index + 1 < lines.count,
                  MarkdownHTML.isTableSeparator(lines[index + 1]) else {
                result.append(line)
                index += 1
                continue
            }
            let header = row(line).replacingOccurrences(of: "**", with: "") // schon fett
            if !header.isEmpty { result.append("**\(header)**") }
            index += 2
            while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                let cells = row(lines[index])
                if !cells.isEmpty { result.append("• " + cells) }
                index += 1
            }
        }
        return result
    }

    // MARK: Quellenverweise

    /// Verweise wie [1], [2, 3], [O1], [o 2] oder [1, O2] – nicht aber Markdown-Links [x](y).
    static let citationPattern = try! NSRegularExpression(
        // Bis drei Stellen: Musikfragen legen bis zu 250 Alben vor.
        pattern: #"\[((?:[Oo]\s?)?\d{1,3}(?:\s*,\s*(?:[Oo]\s?)?\d{1,3})*)\](?!\()"#
    )

    /// Ein Verweis aus dem Antworttext: Nummer und ob es ein Ordner [O…] ist.
    struct Citation: Hashable {
        let number: Int
        let isFolder: Bool
    }

    static func citations(in text: String) -> [[Citation]] {
        let nsText = text as NSString
        return citationPattern.matches(in: text, range: NSRange(location: 0, length: nsText.length)).map { match in
            citations(inGroup: nsText.substring(with: match.range(at: 1)))
        }
    }

    static func citations(inGroup inner: String) -> [Citation] {
        inner.split(separator: ",").compactMap { part in
            let token = part.trimmingCharacters(in: .whitespaces)
            let isFolder = token.first == "O" || token.first == "o"
            let digits = isFolder ? token.dropFirst().trimmingCharacters(in: .whitespaces) : token
            return Int(digits).map { Citation(number: $0, isFolder: isFolder) }
        }
    }

    /// Zitierte Quellennummern (Dateien) in der Reihenfolge ihrer ersten Nennung.
    static func citedNumbersInOrder(in text: String) -> [Int] {
        var seen = Set<Int>()
        return citations(in: text).joined().filter { !$0.isFolder }.map(\.number).filter { seen.insert($0).inserted }
    }

    /// Alle zitierten Quellennummern (Dateien), z. B. aus „[1]“, „[2][3]“ oder „[1, 4]“.
    static func citedNumbers(in text: String) -> Set<Int> {
        Set(citations(in: text).joined().filter { !$0.isFolder }.map(\.number))
    }

    /// Alle zitierten Ordnernummern, z. B. aus „[O1]“ oder „[1, O2]“.
    static func citedFolders(in text: String) -> Set<Int> {
        Set(citations(in: text).joined().filter(\.isFolder).map(\.number))
    }

    /// Macht Verweise auf vorhandene Quellen zu Markdown-Links (`maccortex-source://n?turn=…`, Ordner `…://o1?turn=…`).
    ///
    /// Die Antwort-ID im Link sorgt dafür, dass die App den Verweis auch dann der richtigen Antwort
    /// zuordnet, wenn er nicht per Mausklick, sondern über macOS ankommt (VoiceOver, Tastatur).
    static func linkifiedMarkdown(
        _ text: String, validNumbers: Set<Int>, validFolders: Set<Int> = [], turnID: UUID? = nil
    ) -> String {
        let nsText = text as NSString
        var result = ""
        var last = 0
        for match in citationPattern.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            result += nsText.substring(with: NSRange(location: last, length: match.range.location - last))
            let group = citations(inGroup: nsText.substring(with: match.range(at: 1)))
            if group.allSatisfy({ $0.isFolder ? validFolders.contains($0.number) : validNumbers.contains($0.number) }) {
                let query = turnID.map { "?turn=\($0.uuidString)" } ?? ""
                result += group.map { citation in
                    citation.isFolder
                        ? "[[O\(citation.number)]](\(sourceScheme)://o\(citation.number)\(query))"
                        : "[[\(citation.number)]](\(sourceScheme)://\(citation.number)\(query))"
                }.joined()
            } else {
                result += nsText.substring(with: match.range)
            }
            last = match.range.location + match.range.length
        }
        result += nsText.substring(from: last)
        return result
    }

    /// Liest einen Quellenverweis-Link: Nummer der Quelle und – falls vorhanden – die Antwort-ID.
    static func sourceLink(from url: URL) -> (number: Int, isFolder: Bool, turnID: UUID?)? {
        guard url.scheme == sourceScheme, let host = url.host()?.lowercased() else { return nil }
        let isFolder = host.hasPrefix("o")
        guard let number = Int(isFolder ? String(host.dropFirst()) : host) else { return nil }
        let turn = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "turn" }?.value
        return (number, isFolder, turn.flatMap(UUID.init(uuidString:)))
    }
}
