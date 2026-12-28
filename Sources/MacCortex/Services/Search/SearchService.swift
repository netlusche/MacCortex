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
    /// Steht oben, weil die Suche den Dateinamen klar trifft (siehe `FileNameMatch`).
    var isNameMatch = false
    /// Gesetzt, wenn der Inhalt nicht durchsucht wird (z. B. ein Bild oder eine Datei nur in der Cloud) –
    /// gefunden wurde sie über ihren Namen. Dann gibt es keine Fundstelle und keine Relevanz.
    var unsearchedContent: FileStatus? = nil
    /// Identische Kopien an anderen Orten (gleicher Prüfwert; ohne Inhalt: gleicher Name und gleiche Größe),
    /// in bevorzugter Reihenfolge (siehe `CopyPreference`).
    var otherLocations: [String] = []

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
            maxDocuments: .max, extraPassages: extraPassagesPerDocument,
            keywords: KeywordQuery(trimmed)
        )
        results = try await mergingFileNames(trimmed, into: results, ranked: ranked, details: details, index: index)
        // Identische Kopien als ein Eintrag, die lokale Kopie vorne – erst danach auf die Höchstzahl kürzen.
        let known = try await store.copies(of: results.map(\.path))
        results = Array(CopyPreference.collapse(results, hashes: known.hashes, copies: known.copies).prefix(maxDocuments))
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

    // MARK: Dateinamen

    /// Der Dateiname als dritte Rangliste: Jede Datei, deren Name passt, bekommt Pluspunkte wie ein Rang in der
    /// Fusion (pro Datei, nicht pro Abschnitt). Dateien ohne durchsuchten Inhalt kommen nur so in die Liste.
    /// Bei einer klaren Namenssuche rücken bis zu `FileNameMatch.maxPinned` Dateien ganz nach oben.
    private func mergingFileNames(
        _ query: String, into results: [DocumentResult], ranked: [RetrievedChunk],
        details: [Int64: ChunkDetail], index: VectorIndex
    ) async throws -> [DocumentResult] {
        let words = FileNameMatch.queryWords(query)
        let hits = FileNameMatch.ranked(try await store.fileNameHits(query: words, filter: filter))
        guard !hits.isEmpty else { return results }

        // Treffer im Namen, die noch nicht in der Liste stehen: Dokumente mit ihrem ersten Abschnitt,
        // alle anderen ohne Fundstelle.
        let listed = Set(results.map(\.path))
        var added: [DocumentResult] = []
        for hit in hits where !listed.contains(hit.path) {
            if hit.hasChunks, hit.status == .indexed {
                let ids = try await store.chunkIDs(forFiles: [hit.path]).sorted()
                guard let first = ids.first(where: { !index.isRestricted || index.allows($0) }),
                      let detail = try await store.chunkDetails(ids: [first])[first] else { continue }
                added.append(DocumentResult(
                    path: hit.path,
                    best: SearchPassage(id: first, location: detail.location, text: detail.text, score: 0),
                    more: []
                ))
            } else {
                added.append(DocumentResult(
                    path: hit.path, best: SearchPassage(id: -Int64(added.count + 1), location: nil, text: "", score: 0),
                    more: [], unsearchedContent: hit.status == .indexed ? .noText : hit.status
                ))
            }
        }

        var fused: [String: Double] = [:]
        for chunk in ranked {
            guard let path = details[chunk.id]?.path, fused[path] == nil else { continue }
            fused[path] = chunk.fusedScore
        }
        return Self.mergeFileNames(
            results: results + added, fusedScores: fused, hits: hits,
            fusionConstant: HybridRetriever(store: store, embedder: embedder).fusionConstant, maxDocuments: .max
        )
    }

    /// Reine Zusammenführung (testbar): Rangpunkte nach Dateinamen addieren, nach Punkten sortieren, klare
    /// Namenstreffer nach oben, identische Kopien ohne durchsuchten Inhalt zu einer Zeile zusammenfassen.
    static func mergeFileNames(
        results: [DocumentResult], fusedScores: [String: Double], hits: [FileNameMatch.Hit],
        fusionConstant: Double, maxDocuments: Int
    ) -> [DocumentResult] {
        var scores = fusedScores
        for (rank, hit) in hits.enumerated() {
            scores[hit.path, default: 0] += 1 / (fusionConstant + Double(rank + 1))
        }
        let position = Dictionary(results.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { first, _ in first })
        var ordered = results.sorted { a, b in
            let scoreA = scores[a.path] ?? 0, scoreB = scores[b.path] ?? 0
            if scoreA != scoreB { return scoreA > scoreB }
            return position[a.path, default: .max] < position[b.path, default: .max]
        }

        // Klare Namenstreffer (in der Reihenfolge der Namens-Rangliste) ganz nach oben.
        let pinnedPaths = hits.filter(\.score.isPinned).map(\.path)
        var pinned: [DocumentResult] = []
        for path in pinnedPaths where pinned.count < FileNameMatch.maxPinned {
            guard let index = ordered.firstIndex(where: { $0.path == path }) else { continue }
            var result = ordered.remove(at: index)
            // Eine identische Kopie eines schon oben stehenden Treffers zählt nicht doppelt.
            if pinned.contains(where: { Self.isCopy($0, of: result, sizes: hits) }) {
                ordered.insert(result, at: index)
                continue
            }
            result.isNameMatch = true
            pinned.append(result)
        }
        ordered = pinned + ordered

        // Kopien ohne durchsuchten Inhalt (gleicher Name und gleiche Größe) in die erste Zeile.
        var merged: [DocumentResult] = []
        for result in ordered {
            if result.unsearchedContent != nil,
               let index = merged.firstIndex(where: { $0.unsearchedContent != nil && Self.isCopy($0, of: result, sizes: hits) }) {
                merged[index].otherLocations.append(result.path)
            } else {
                merged.append(result)
            }
        }
        return Array(merged.prefix(maxDocuments))
    }

    private static func isCopy(_ a: DocumentResult, of b: DocumentResult, sizes hits: [FileNameMatch.Hit]) -> Bool {
        guard a.fileName.lowercased() == b.fileName.lowercased() else { return false }
        let sizeA = hits.first { $0.path == a.path }?.size, sizeB = hits.first { $0.path == b.path }?.size
        return sizeA != nil && sizeA == sizeB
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
