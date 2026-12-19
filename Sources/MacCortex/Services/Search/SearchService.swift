import Foundation

/// Eine gefundene Textstelle.
struct SearchPassage: Sendable, Identifiable, Equatable {
    let id: Int64
    let location: String?
    let text: String
    let score: Float
    /// Die Stelle enthält die Suchbegriffe wörtlich.
    var isKeywordMatch = false
}

/// Ein Dokument mit seiner besten Fundstelle und weiteren Stellen.
struct DocumentResult: Sendable, Identifiable, Equatable {
    let path: String
    let best: SearchPassage
    let more: [SearchPassage]
    /// Änderungsdatum der Datei (für die Trefferliste); nil, wenn unbekannt.
    var modified: Date? = nil
    /// Gesetzt bei Einträgen der Mediatheken (Album, Film).
    var media: MediaHit? = nil
    /// Steht oben, weil die Suche genau Titel, Künstler oder einen Liedtitel trifft.
    var isTitleMatch = false

    var id: String { path }
    var score: Float { best.score }

    var url: URL { URL(fileURLWithPath: path) }
    var fileName: String { url.lastPathComponent }
    var folderPath: String { (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
}

enum SearchError: LocalizedError, Equatable {
    case ollamaUnavailable
    case embeddingModelMissing(String)

    var errorDescription: String? {
        switch self {
        case .ollamaUnavailable:
            String(localized: "Ollama is not reachable – search needs the embedding model.")
        case .embeddingModelMissing(let model):
            String(localized: "The embedding model “\(OllamaModel.normalizedName(model))” is not installed.")
        }
    }
}

/// Hybride Suche: `HybridRetriever` (Bedeutung + Stichwörter) → Details laden → pro Dokument gruppieren.
struct SearchService: Sendable {
    let store: IndexStore
    let embedder: TextEmbedder

    /// Semantische Treffer darunter gelten als zufällig ähnlich (per Qualitätstest mit bge-m3 bestimmt:
    /// echte Treffer ≈ 0,41–0,67, themenfremde Anfragen ≈ 0,32–0,42). Wörtliche Treffer sind ausgenommen.
    var minimumScore: Float = 0.40
    /// Treffer, die mehr als diesen Abstand unter dem besten liegen, werden ebenfalls ausgeblendet.
    var relativeWindow: Float = 0.20
    var maxDocuments = 20
    var candidateChunks = 60
    var extraPassagesPerDocument = 2
    /// Suchfilter; `index` muss dann schon darauf eingeschränkt sein (siehe `SearchController`).
    var filter = ResolvedSearchFilter.none
    /// Einstellung „Bevorzugte Filmfassung“ – Reihenfolge der Fassungen in Medien-Treffern.
    var mediaPreference = FilmVersionPreference.original

    func search(_ query: String, in index: VectorIndex) async throws -> [DocumentResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !index.isEmpty else { return [] }

        var retriever = HybridRetriever(
            store: store, embedder: embedder,
            minimumScore: minimumScore, relativeWindow: relativeWindow, candidatesPerList: candidateChunks
        )
        retriever.filter = filter
        let ranked = try await retriever.retrieve(semanticQuery: trimmed, index: index)
        let details = try await store.chunkDetails(ids: ranked.map(\.id))
        var results = Self.group(
            ranked: ranked, details: details,
            maxDocuments: maxDocuments, extraPassages: extraPassagesPerDocument,
            keywords: KeywordQuery(trimmed)
        )
        // „Control deutsch“: Titel-Treffer über „Control“, deutsche Fassung zuerst – nur für diese Suche.
        let language = MediaQueryLanguage.extract(trimmed)
        results = try await pinningTitleMatches(language.remaining, language: language.preference, in: results, index: index)
        let dates = try await store.modificationDates(paths: results.map(\.path))
        for index in results.indices {
            results[index].modified = dates[results[index].path].map { Date(timeIntervalSince1970: $0) }
        }
        return try await Self.attachMedia(
            to: results, store: store, preference: language.preference ?? mediaPreference, query: language.remaining
        )
    }

    // MARK: Mediatheken

    /// Passt die Suche genau auf Titel, Künstler oder einen Liedtitel, stehen diese Einträge oben
    /// (höchstens `MediaTitleMatch.maxPinned`). Gilt nur, wenn der Filter sie zulässt.
    /// Mit Sprachwort („Alien deutsch“) nur Filme, die eine Fassung in dieser Sprache haben
    /// (bei „original“: eine Originalfassung) – Musik und andere Filme stehen dann nicht oben.
    private func pinningTitleMatches(
        _ query: String, language: FilmVersionPreference?, in results: [DocumentResult], index: VectorIndex
    ) async throws -> [DocumentResult] {
        guard let term = MediaTitleMatch.prefilterTerm(query) else { return results }
        let candidates = try await store.mediaTitleCandidates(containing: term)
        var matches = MediaTitleMatch.matches(query: query, candidates: candidates)
        if let language {
            var suitable: [(itemID: Int64, track: String?)] = []
            for match in matches where suitable.count < MediaTitleMatch.maxPinned {
                guard let details = try await store.mediaItemDetails(id: match.itemID), details.kind == .film,
                      MediaTitleMatch.hasVersion(details.locations, in: language) else { continue }
                suitable.append(match)
            }
            matches = suitable
        }
        guard !matches.isEmpty else { return results }

        let paths = try await store.mediaProfilePaths(itemIDs: matches.map(\.itemID))
        var pinned: [DocumentResult] = []
        for match in matches {
            guard pinned.count < MediaTitleMatch.maxPinned, let path = paths[match.itemID] else { continue }
            if let existing = results.first(where: { $0.path == path }) {
                pinned.append(existing)
                continue
            }
            // Nicht unter den Treffern: ersten Abschnitt des Steckbriefs nehmen – falls der Filter ihn zulässt.
            let ids = try await store.chunkIDs(forFiles: [path]).sorted()
            guard let first = ids.first, !index.isRestricted || index.allows(first),
                  let detail = try await store.chunkDetails(ids: [first])[first] else { continue }
            pinned.append(DocumentResult(
                path: path,
                best: SearchPassage(id: first, location: detail.location, text: detail.text, score: 0, isKeywordMatch: true),
                more: []
            ))
        }
        let pinnedPaths = Set(pinned.map(\.path))
        for index in pinned.indices { pinned[index].isTitleMatch = true }
        let rest = results.filter { !pinnedPaths.contains($0.path) }
        return Array((pinned + rest).prefix(maxDocuments))
    }

    /// Ergänzt Medien-Treffer um Eintrag, Fassungen, Erreichbarkeit und gefundenen Liedtitel.
    /// Auch für „Ähnliche Dokumente“ (ohne Suchtext).
    static func attachMedia(
        to results: [DocumentResult], store: IndexStore, preference: FilmVersionPreference, query: String?
    ) async throws -> [DocumentResult] {
        let itemIDs = try await store.mediaItemIDs(paths: results.map(\.path))
        guard !itemIDs.isEmpty else { return results }
        var enriched = results
        for index in enriched.indices {
            guard let itemID = itemIDs[enriched[index].path],
                  let hit = try await mediaHit(itemID: itemID, store: store, preference: preference, query: query)
            else { continue }
            var media = hit
            media.isTitleMatch = enriched[index].isTitleMatch
            enriched[index].media = media
        }
        return enriched
    }

    /// Ein Medien-Eintrag für Trefferzeile oder Vorschau.
    /// `checkAvailability: false` – ohne Zugriff aufs Laufwerk (z. B. für „Filme prüfen“); dann gilt nichts als erreichbar.
    static func mediaHit(
        itemID: Int64, store: IndexStore, preference: FilmVersionPreference, query: String?,
        checkAvailability: Bool = true
    ) async throws -> MediaHit? {
        guard let details = try await store.mediaItemDetails(id: itemID) else { return nil }
        let versions = MediaProfile.orderedVersions(details.locations, kind: details.kind, preference: preference)
        guard let summary = MediaProfile.summary(ofVersions: versions, film: details.film) else { return nil }
        // Nicht eingebundene Netzlaufwerke fehlen sofort; eingebundene kosten einen kurzen Zugriff je Ordner.
        let available = checkAvailability
            ? Set(details.locations.filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.id))
            : []
        let track = details.kind == .album
            ? query.flatMap { MediaTitleMatch.matchedTrack(query: $0, summary: summary, tracks: versions.first?.tracks ?? []) }
            : nil
        return MediaHit(
            details: details, versions: versions, summary: summary, matchedTrack: track, availableLocationIDs: available
        )
    }

    /// Gruppiert nach Datei; Reihenfolge = beste Stelle je Datei (laut Rang-Fusion).
    static func group(
        ranked: [RetrievedChunk],
        details: [Int64: ChunkDetail],
        maxDocuments: Int,
        extraPassages: Int,
        keywords: KeywordQuery? = nil
    ) -> [DocumentResult] {
        var order: [String] = []
        var passages: [String: [SearchPassage]] = [:]
        for chunk in ranked {
            guard let detail = details[chunk.id] else { continue }
            if passages[detail.path] == nil {
                guard order.count < maxDocuments else { continue }
                order.append(detail.path)
            }
            passages[detail.path, default: []].append(SearchPassage(
                id: chunk.id, location: detail.location, text: detail.text,
                score: chunk.similarity,
                // Auch semantisch gefundene Stellen bekommen die Plakette, wenn sie die Begriffe enthalten.
                isKeywordMatch: chunk.isKeywordMatch || (keywords?.isStrongMatch(detail.text) ?? false)
            ))
        }
        return order.compactMap { path in
            guard let list = passages[path], let best = list.first else { return nil }
            return DocumentResult(path: path, best: best, more: Array(list.dropFirst().prefix(extraPassages)))
        }
    }
}

/// Textauszug und Hervorhebung der Suchbegriffe.
enum SnippetBuilder {
    /// Wörter der Anfrage, die als Hervorhebung taugen (≥ 4 Zeichen, ohne Satzzeichen).
    static func terms(in query: String) -> [String] {
        let words = query.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 }
        var unique: [String] = []
        for word in words where !unique.contains(word) { unique.append(word) }
        return unique
    }

    /// Kurzer, einzeiliger Auszug; beginnt kurz vor dem ersten Suchbegriff, falls dieser weiter hinten steht.
    static func snippet(from text: String, terms: [String], maxLength: Int = 320) -> String {
        let flat = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let firstHit = terms.compactMap { flat.range(of: $0, options: options)?.lowerBound }.min()

        var start = flat.startIndex
        var prefix = ""
        if let firstHit, flat.distance(from: flat.startIndex, to: firstHit) > maxLength / 2 {
            start = flat.index(firstHit, offsetBy: -60, limitedBy: flat.startIndex) ?? flat.startIndex
            if let space = flat[start...].firstIndex(of: " "), space < firstHit {
                start = flat.index(after: space)
            }
            prefix = "… "
        }
        let rest = flat[start...]
        guard rest.count > maxLength else { return prefix + rest }
        let end = rest.index(rest.startIndex, offsetBy: maxLength)
        let cut = rest[..<end].lastIndex(of: " ") ?? end
        return prefix + rest[..<cut] + " …"
    }

    /// Fett gesetzte Suchbegriffe.
    static func highlighted(_ snippet: String, terms: [String]) -> AttributedString {
        var attributed = AttributedString(snippet)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        for term in terms {
            var searchStart = attributed.startIndex
            while searchStart < attributed.endIndex,
                  let range = attributed[searchStart...].range(of: term, options: options) {
                attributed[range].inlinePresentationIntent = .stronglyEmphasized
                searchStart = range.upperBound
            }
        }
        return attributed
    }
}
