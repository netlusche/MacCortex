import Foundation

/// Findet Dokumente zu einem Thema – mit derselben hybriden Suche wie Suche und Chat, aber mit viel mehr Treffern.
///
/// Enthält das Thema mehrere Begriffe („Agiles Projektmanagement, Scrum, Kanban“), wird nach dem ganzen
/// Thema **und** nach jedem Teil einzeln gesucht; die Dokument-Ranglisten werden per Rang-Fusion zusammengeführt.
struct CollectionFinder: Sendable {
    let store: IndexStore
    let embedder: TextEmbedder

    var minimumScore: Float = 0.40
    var relativeWindow: Float = 0.20
    var candidatesPerQuery = 200
    var maxDocuments = 150
    var maxPartQueries = 8
    var fusionConstant = 60.0
    /// Suchbereich der Mappe: nur Dokumente in diesen Ordnern (samt Unterordnern); leer = ganzer Index.
    var folders: [String] = []
    /// Chat auf eine Mappe beschränkt: nur diese Dateien (der Index ist dann schon eingeschränkt).
    var files: [String] = []

    func find(topic: String, in fullIndex: VectorIndex) async throws -> [CollectionCandidate] {
        let queries = Self.queries(for: topic, maxParts: maxPartQueries)
        guard !queries.isEmpty, !fullIndex.isEmpty else { return [] }
        let index = try await scoped(fullIndex)
        guard !index.isEmpty else { return [] }

        var retriever = HybridRetriever(
            store: store, embedder: embedder,
            minimumScore: minimumScore, relativeWindow: relativeWindow, candidatesPerList: candidatesPerQuery
        )
        retriever.folders = folders
        retriever.files = files
        var rankings: [[RetrievedChunk]] = []
        for query in queries {
            try Task.checkCancellation()
            rankings.append(try await retriever.retrieve(semanticQuery: query, index: index))
        }
        let ids = Array(Set(rankings.flatMap { $0.map(\.id) }))
        var details = try await store.chunkDetails(ids: ids)
        // Mappen sammeln Dokumente – Alben und Filme der Mediatheken werden nicht vorgeschlagen.
        let mediaPaths = try await store.mediaItemIDs(paths: Array(Set(details.values.map(\.path))))
        if !mediaPaths.isEmpty { details = details.filter { mediaPaths[$0.value.path] == nil } }
        let hashes = try await store.fileHashes(paths: Array(Set(details.values.map(\.path))))
        return Self.merge(
            rankings: rankings, details: details, hashes: hashes,
            maxDocuments: maxDocuments, fusionConstant: fusionConstant
        )
    }

    /// Der Index, eingeschränkt auf den Suchbereich (einmal je Suche; ein schon eingeschränkter bleibt, wie er ist).
    func scoped(_ index: VectorIndex) async throws -> VectorIndex {
        guard !folders.isEmpty, !index.isRestricted else { return index }
        return index.restricted(to: try await store.chunkIDs(inFolders: folders))
    }

    /// Das ganze Thema plus – bei mehreren Begriffen – jeder Teil einzeln (getrennt durch Komma, Semikolon oder Zeilenumbruch).
    static func queries(for topic: String, maxParts: Int = 8) -> [String] {
        let whole = topic.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        guard !whole.isEmpty else { return [] }

        var parts: [String] = []
        for part in topic.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline }) {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            guard trimmed.count >= 3, !parts.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { continue }
            parts.append(trimmed)
        }
        guard parts.count > 1 else { return [whole] }
        return [whole] + parts.prefix(maxParts)
    }

    /// Je Anfrage eine Dokument-Rangliste (beste Stelle je Datei), dann Rang-Fusion über alle Anfragen.
    /// Angezeigt wird je Dokument die Stelle mit der höchsten Bedeutungs-Ähnlichkeit.
    /// Dateien mit gleichem Hash (`hashes`) werden zu einem Eintrag zusammengefasst; der bestplatzierte Pfad
    /// steht vorn, die übrigen werden zu `copies`. `maxDocuments` zählt verschiedene Inhalte.
    static func merge(
        rankings: [[RetrievedChunk]],
        details: [Int64: ChunkDetail],
        hashes: [String: String] = [:],
        maxDocuments: Int,
        fusionConstant: Double = 60
    ) -> [CollectionCandidate] {
        var fused: [String: Double] = [:]
        var best: [String: (chunk: RetrievedChunk, detail: ChunkDetail)] = [:]
        var keywordMatch = Set<String>()

        for ranking in rankings {
            var seen = Set<String>()
            for chunk in ranking {
                guard let detail = details[chunk.id] else { continue }
                let path = detail.path
                if chunk.isKeywordMatch { keywordMatch.insert(path) }
                if let current = best[path] {
                    if chunk.similarity > current.chunk.similarity { best[path] = (chunk, detail) }
                } else {
                    best[path] = (chunk, detail)
                }
                if seen.insert(path).inserted {
                    fused[path, default: 0] += 1 / (fusionConstant + Double(seen.count))
                }
            }
        }

        let ordered = fused
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                let left = best[lhs.key]?.chunk.similarity ?? 0
                let right = best[rhs.key]?.chunk.similarity ?? 0
                return left != right ? left > right : lhs.key < rhs.key
            }
            .map(\.key)

        var candidates: [CollectionCandidate] = []
        var groupIndex: [String: Int] = [:]
        for path in ordered {
            guard let entry = best[path] else { continue }
            // Ohne bekannten Hash ist jede Datei ihre eigene Gruppe.
            let key = hashes[path].map { "hash:" + $0 } ?? "path:" + path
            if let index = groupIndex[key] {
                candidates[index].copies.append(path)
                continue
            }
            guard candidates.count < maxDocuments else { continue }
            groupIndex[key] = candidates.count
            candidates.append(CollectionCandidate(
                path: path,
                score: entry.chunk.similarity,
                location: entry.detail.location,
                passage: entry.detail.text,
                isKeywordMatch: keywordMatch.contains(path)
            ))
        }
        return candidates.map { $0.preferringLocalCopy() }
    }
}

/// Erkennt Themen, die für die Bedeutungssuche mehrdeutig sind – z. B. „PV Anlage“
/// (PV = Photovoltaik, aber auch Pflegeversicherung in Gehaltsabrechnungen).
enum TopicHint {
    /// Abkürzungen: 2–4 Buchstaben, davon mindestens zwei groß („PV“, „BU“, „KfW“).
    static func abbreviations(in topic: String) -> [String] {
        var result: [String] = []
        for word in topic.components(separatedBy: CharacterSet.alphanumerics.inverted) {
            guard (2...4).contains(word.count), word.allSatisfy(\.isLetter),
                  word.filter(\.isUppercase).count >= 2,
                  !result.contains(word)
            else { continue }
            result.append(word)
        }
        return result
    }

    static func wordCount(in topic: String) -> Int {
        topic.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.count
    }

    /// Hinweistext – oder nil, wenn das Thema eindeutig genug wirkt.
    static func message(for topic: String) -> String? {
        let abbreviations = abbreviations(in: topic)
        if !abbreviations.isEmpty {
            let quoted = abbreviations.prefix(3).map { String(localized: "“\($0)”") }.joined(separator: ", ")
            return abbreviations.count == 1
                ? String(localized: "\(quoted) is ambiguous and may stand for something else in other documents. Spell out abbreviations and add related terms, e.g. “photovoltaics, solar system, inverter” instead of “PV system”.")
                : String(localized: "\(quoted) are ambiguous and may stand for something else in other documents. Spell out abbreviations and add related terms, e.g. “photovoltaics, solar system, inverter” instead of “PV system”.")
        }
        if wordCount(in: topic) == 1 {
            return String(localized: "A single word is often ambiguous. Add related terms so that MacCortex finds more precisely.")
        }
        return nil
    }
}
