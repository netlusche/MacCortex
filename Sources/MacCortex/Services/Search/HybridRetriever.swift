import Foundation

/// Ein gefundener Chunk nach Zusammenführung von Vektor- und Stichwortsuche.
struct RetrievedChunk: Sendable, Equatable {
    let id: Int64
    /// Bedeutungs-Ähnlichkeit (Cosine) – wird als Relevanz angezeigt.
    let similarity: Float
    /// Der Text enthält die Suchbegriffe (fast) vollständig.
    let isKeywordMatch: Bool
    /// Rang-Fusions-Score, bestimmt die Reihenfolge.
    let fusedScore: Double
}

/// Hybride Suche: semantische Vektorsuche + Volltextsuche (FTS5), zusammengeführt per
/// Reciprocal Rank Fusion. Gemeinsame Grundlage für Suche und Chat.
struct HybridRetriever: Sendable {
    let store: IndexStore
    let embedder: TextEmbedder

    /// Mindestrelevanz für Treffer, die nur über die Bedeutung gefunden wurden.
    var minimumScore: Float = 0.40
    /// … und höchstens so weit unter dem besten semantischen Treffer.
    var relativeWindow: Float = 0.20
    var candidatesPerList = 60
    /// Übliche Konstante der Reciprocal Rank Fusion.
    var fusionConstant = 60.0
    /// Suchbereich: Stichworttreffer nur aus diesen Ordnern (leer = alle). Für die Bedeutungssuche wird der
    /// Index selbst eingeschränkt (`VectorIndex.restricted`).
    var folders: [String] = []
    /// Suchbereich aus einzelnen Dateien (Chat auf eine Mappe beschränkt); leer = keine Einschränkung.
    var files: [String] = []
    /// Suchfilter der Suche (Ordner, Dateityp, Zeitraum) für die Stichwortsuche; der Index ist dann ebenfalls
    /// eingeschränkt (`IndexStore.chunkIDs(matching:)`).
    var filter = ResolvedSearchFilter.none

    /// - Parameters:
    ///   - semanticQuery: Text, der eingebettet wird (im Chat ggf. um die vorige Frage ergänzt).
    ///   - keywordQuery: Text für die Stichwortsuche; standardmäßig derselbe.
    func retrieve(semanticQuery: String, keywordQuery: String? = nil, index: VectorIndex) async throws -> [RetrievedChunk] {
        guard !index.isEmpty else { return [] }

        let vector: [Float]
        do {
            guard let first = try await embedder.embed([semanticQuery]).first else { return [] }
            vector = first
        } catch OllamaError.notReachable {
            throw SearchError.ollamaUnavailable
        } catch OllamaError.modelNotFound {
            throw SearchError.embeddingModelMissing(embedder.modelName)
        }
        try Task.checkCancellation()

        // 1. Beide Ranglisten
        let semantic = index.search(vector, limit: candidatesPerList)
        let keywords = KeywordQuery(keywordQuery ?? semanticQuery)
        let keywordIDs: [Int64]
        if let expression = keywords.matchExpression {
            let found = try await store.keywordSearch(expression, limit: candidatesPerList, folders: folders, files: files, filter: filter)
            // Im eingeschränkten Index nur Stichworttreffer aus dem Bereich – sonst kämen starke Treffer von außen dazu.
            keywordIDs = index.isRestricted ? found.filter(index.allows) : found
        } else {
            keywordIDs = []
        }

        // 2. Ähnlichkeit auch für reine Stichworttreffer, „wörtlich“ nur bei guter Abdeckung
        var similarity = Dictionary(semantic.map { ($0.chunkID, $0.score) }, uniquingKeysWith: { first, _ in first })
        let missing = keywordIDs.filter { similarity[$0] == nil }
        similarity.merge(index.similarity(of: missing, to: vector)) { current, _ in current }

        var strongKeywordIDs = Set<Int64>()
        if !keywordIDs.isEmpty {
            let texts = try await store.chunkDetails(ids: keywordIDs)
            strongKeywordIDs = Set(keywordIDs.filter { id in
                texts[id].map { keywords.isStrongMatch($0.text) } ?? false
            })
        }

        // 3. Zusammenführen und filtern
        return Self.fuse(
            semantic: semantic.map(\.chunkID),
            keyword: keywordIDs,
            similarity: similarity,
            strongKeywordIDs: strongKeywordIDs,
            floor: max(minimumScore, (semantic.first?.score ?? 0) - relativeWindow),
            fusionConstant: fusionConstant
        )
    }

    /// Reciprocal Rank Fusion: Σ 1 / (k + Rang). Semantische Treffer müssen `floor` erreichen,
    /// starke Stichworttreffer dürfen darunter liegen.
    static func fuse(
        semantic: [Int64],
        keyword: [Int64],
        similarity: [Int64: Float],
        strongKeywordIDs: Set<Int64>,
        floor: Float,
        fusionConstant: Double
    ) -> [RetrievedChunk] {
        var fused: [Int64: Double] = [:]
        for (rank, id) in semantic.enumerated() { fused[id, default: 0] += 1 / (fusionConstant + Double(rank + 1)) }
        for (rank, id) in keyword.enumerated() { fused[id, default: 0] += 1 / (fusionConstant + Double(rank + 1)) }

        return fused.compactMap { id, score -> RetrievedChunk? in
            let cosine = similarity[id] ?? 0
            let isStrong = strongKeywordIDs.contains(id)
            guard cosine >= floor || isStrong else { return nil }
            return RetrievedChunk(id: id, similarity: cosine, isKeywordMatch: isStrong, fusedScore: score)
        }
        .sorted { $0.fusedScore != $1.fusedScore ? $0.fusedScore > $1.fusedScore : $0.similarity > $1.similarity }
    }
}
