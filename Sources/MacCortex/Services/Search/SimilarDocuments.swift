import Foundation

/// „Ähnliche Dokumente“: Dokumente, die einem Ausgangsdokument inhaltlich nahekommen – ohne Ollama,
/// nur mit den gespeicherten Vektoren.
///
/// Zwei Sichten, gemittelt (per Messlauf an einem echten Index gewählt, siehe `RealIndexSimilarTests`):
/// - **Thema:** Mittelwert aller Abschnitte des Dokuments als Anfrage; je Datei zählt der beste Abschnitt.
/// - **Abdeckung:** bis zu 16 gleichmäßig verteilte Abschnitte als einzelne Anfragen; je Datei zählt,
///   wie gut sie diese Abschnitte im Schnitt trifft – findet eher die gleiche Dokumentart (Erklärung 2024 zu 2025).
struct SimilarDocumentFinder: Sendable {
    let store: IndexStore

    /// Darunter gilt ein Dokument nicht mehr als ähnlich (gemittelter Wert). Kalibriert an 7 echten Fällen:
    /// Rauschen lag bei ≤ 0,51 (Heizungsanleitung zu einem Versicherungsschaden), passende Dokumente ab ≈ 0,54.
    var minimumScore: Float = 0.52
    /// … und höchstens so weit unter dem ähnlichsten – 0,20 schnitt passende Steuerbescheide (0,62–0,66) ab.
    var relativeWindow: Float = 0.30
    var maxDocuments = 20
    var themeCandidates = 400
    var sampleQueries = 16
    var candidatesPerSample = 150
    var extraPassages = 2

    /// Ein Kandidat nach der Bewertung.
    struct Ranked: Sendable, Equatable {
        let path: String
        let score: Float
        /// Abschnitte der Datei, bester zuerst (nach Nähe zum Thema, sonst zur Abdeckung).
        let chunkIDs: [Int64]
    }

    /// - Parameters:
    ///   - full: der ganze Index – daraus kommen die Vektoren des Ausgangsdokuments, auch wenn ein Filter es ausschließt.
    ///   - index: der (ggf. gefilterte) Index, in dem gesucht wird.
    func find(similarTo path: String, full: VectorIndex, in index: VectorIndex) async throws -> [DocumentResult] {
        let sourceIDs = try await store.chunkIDs(forFiles: [path]).sorted()
        let vectors = sourceIDs.compactMap(full.vector(of:))
        guard let theme = VectorIndex.mean(vectors), !index.isEmpty else { return [] }
        try Task.checkCancellation()

        let themeHits = index.search(theme, limit: themeCandidates)
        let samples = Self.evenlySpaced(vectors, count: sampleQueries)
        let sampleHits = samples.map { index.search($0, limit: candidatesPerSample) }
        try Task.checkCancellation()

        let allIDs = Array(Set(themeHits.map(\.chunkID) + sampleHits.flatMap { $0.map(\.chunkID) }))
        let paths = try await store.chunkPaths(ids: allIDs)
        let hashes = try await store.contentHashes(paths: Array(Set(paths.values)) + [path])

        let ranked = Self.rank(
            source: path, theme: themeHits, samples: sampleHits, paths: paths, hashes: hashes,
            minimumScore: minimumScore, relativeWindow: relativeWindow, limit: maxDocuments
        )
        let shownIDs = ranked.flatMap { $0.chunkIDs.prefix(1 + extraPassages) }
        let details = try await store.chunkDetails(ids: shownIDs)
        let themeScore = Dictionary(themeHits.map { ($0.chunkID, $0.score) }, uniquingKeysWith: { first, _ in first })

        let results: [DocumentResult] = ranked.compactMap { candidate in
            let passages = candidate.chunkIDs.prefix(1 + extraPassages).compactMap { id -> SearchPassage? in
                guard let detail = details[id] else { return nil }
                return SearchPassage(id: id, location: detail.location, text: detail.text, score: themeScore[id] ?? candidate.score)
            }
            guard let first = passages.first else { return nil }
            // Die Relevanz der Zeile ist die Ähnlichkeit des Dokuments, nicht die des einzelnen Abschnitts.
            let best = SearchPassage(id: first.id, location: first.location, text: first.text, score: candidate.score)
            return DocumentResult(path: candidate.path, best: best, more: Array(passages.dropFirst()))
        }
        // Identische Kopien als ein Eintrag mit weiteren Orten, die lokale Kopie vorne.
        let known = try await store.copies(of: results.map(\.path))
        var collapsed = CopyPreference.collapse(results, hashes: known.hashes, copies: known.copies)
        let dates = try await store.modificationDates(paths: collapsed.map(\.path))
        for index in collapsed.indices {
            collapsed[index].modified = dates[collapsed[index].path].map { Date(timeIntervalSince1970: $0) }
        }
        return collapsed
    }

    /// Das Ausgangsdokument als Zeile über den ähnlichen – mit dem Anfang des Dokuments als Stelle.
    func sourceResult(for path: String) async throws -> DocumentResult? {
        guard let first = try await store.chunkIDs(forFiles: [path]).min(),
              let detail = try await store.chunkDetails(ids: [first])[first] else { return nil }
        var result = DocumentResult(
            path: path, best: SearchPassage(id: first, location: detail.location, text: detail.text, score: 1), more: []
        )
        result.modified = try await store.modificationDates(paths: [path])[path].map { Date(timeIntervalSince1970: $0) }
        return result
    }

    /// Bewertung je Datei: Mittel aus Thema (bester Abschnitt) und Abdeckung (Schnitt der besten Treffer je Anfrage).
    /// Ohne Ausgangsdokument und dessen identische Kopien; gleiche Inhalte nur einmal (der bessere Pfad).
    static func rank(
        source: String,
        theme: [VectorIndex.Match],
        samples: [[VectorIndex.Match]],
        paths: [Int64: String],
        hashes: [String: String],
        minimumScore: Float,
        relativeWindow: Float,
        limit: Int
    ) -> [Ranked] {
        let sourceHash = hashes[source]
        func excluded(_ path: String) -> Bool {
            path == source || (sourceHash != nil && hashes[path] == sourceHash)
        }

        var themeBest: [String: Float] = [:]
        var chunks: [String: [Int64]] = [:]
        for hit in theme {  // absteigend sortiert
            guard let path = paths[hit.chunkID], !excluded(path) else { continue }
            themeBest[path] = max(themeBest[path] ?? -1, hit.score)
            chunks[path, default: []].append(hit.chunkID)
        }

        var coverage: [String: Float] = [:]
        var coverageChunk: [String: (id: Int64, score: Float)] = [:]
        for hits in samples {
            var perFile: [String: Float] = [:]
            for hit in hits {
                guard let path = paths[hit.chunkID], !excluded(path) else { continue }
                if hit.score > (perFile[path] ?? -1) { perFile[path] = hit.score }
                if hit.score > (coverageChunk[path]?.score ?? -1) { coverageChunk[path] = (hit.chunkID, hit.score) }
            }
            for (path, score) in perFile { coverage[path, default: 0] += score }
        }
        let sampleCount = Float(max(samples.count, 1))

        let candidates = Set(themeBest.keys).union(coverage.keys).map { path -> Ranked in
            let score = ((themeBest[path] ?? 0) + (coverage[path] ?? 0) / sampleCount) / 2
            let ids = chunks[path] ?? coverageChunk[path].map { [$0.id] } ?? []
            return Ranked(path: path, score: score, chunkIDs: ids)
        }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.path < $1.path }

        guard let top = candidates.first?.score else { return [] }
        let floor = max(minimumScore, top - relativeWindow)
        var seenHashes = Set<String>()
        var result: [Ranked] = []
        for candidate in candidates where candidate.score >= floor && !candidate.chunkIDs.isEmpty {
            if let hash = hashes[candidate.path], !seenHashes.insert(hash).inserted { continue }
            result.append(candidate)
            if result.count == limit { break }
        }
        return result
    }

    /// Bis zu `count` Elemente, gleichmäßig über die Liste verteilt (Anfang, Mitte, Ende).
    static func evenlySpaced<T>(_ items: [T], count: Int) -> [T] {
        guard items.count > count, count > 0 else { return items }
        return (0..<count).map { items[$0 * items.count / count] }
    }
}
