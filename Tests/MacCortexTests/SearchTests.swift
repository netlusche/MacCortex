import Foundation
import Testing
@testable import MacCortex

@Suite("Vektorindex")
struct VectorIndexTests {
    private let matrix = EmbeddingMatrix(
        chunkIDs: [10, 20, 30],
        dimensions: 3,
        values: [
            1, 0, 0,    // 10
            0, 5, 0,    // 20 (nicht normiert – darf keine Rolle spielen)
            1, 1, 0     // 30
        ]
    )

    @Test func ranksByCosineSimilarity() {
        let index = VectorIndex(matrix)
        let matches = index.search([0, 2, 0], limit: 3)
        #expect(matches.map(\.chunkID) == [20, 30, 10])
        #expect(abs(matches[0].score - 1) < 0.0001)
        #expect(abs(matches[1].score - 0.7071) < 0.001)
        #expect(abs(matches[2].score) < 0.0001)
    }

    @Test func respectsLimitAndDimensions() {
        let index = VectorIndex(matrix)
        #expect(index.search([1, 0, 0], limit: 1).map(\.chunkID) == [10])
        #expect(index.search([1, 0], limit: 3).isEmpty)
        #expect(VectorIndex.empty.search([1, 0, 0], limit: 3).isEmpty)
    }

    @Test func topMatchesKeepsBestInOrder() {
        let scores: [Float] = [0.1, 0.9, 0.5, 0.7, 0.3]
        let top = VectorIndex.topMatches(scores: scores, ids: [1, 2, 3, 4, 5], limit: 3)
        #expect(top.map(\.chunkID) == [2, 4, 3])
    }
}

@Suite("Suchergebnisse")
struct SearchResultTests {
    private func detail(_ id: Int64, _ path: String) -> ChunkDetail {
        ChunkDetail(id: id, path: path, ordinal: Int(id), location: "Seite \(id)", text: "Text \(id)")
    }

    @Test func groupsByDocumentInScoreOrder() {
        let matches: [VectorIndex.Match] = [
            .init(chunkID: 1, score: 0.9), .init(chunkID: 2, score: 0.8),
            .init(chunkID: 3, score: 0.7), .init(chunkID: 4, score: 0.6),
            .init(chunkID: 5, score: 0.5), .init(chunkID: 6, score: 0.4)
        ]
        let details: [Int64: ChunkDetail] = [
            1: detail(1, "/a.pdf"), 2: detail(2, "/b.md"), 3: detail(3, "/a.pdf"),
            4: detail(4, "/a.pdf"), 5: detail(5, "/a.pdf"), 6: detail(6, "/c.txt")
        ]
        let ranked = matches.map { RetrievedChunk(id: $0.chunkID, similarity: $0.score, isKeywordMatch: false, fusedScore: Double($0.score)) }
        let results = SearchService.group(ranked: ranked, details: details, maxDocuments: 2, extraPassages: 2)

        #expect(results.map(\.path) == ["/a.pdf", "/b.md"])
        #expect(results[0].best.id == 1)
        #expect(results[0].more.map(\.id) == [3, 4])
        #expect(results[1].more.isEmpty)
    }

    @Test func searchesThroughStoreWithEmbedder() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        try await store.save(
            FileRecord(path: "/burg.pages", size: 1, mtime: 1, hash: "a", status: .indexed, error: nil, chunkCount: 0, indexedAt: 0),
            chunks: [StoredChunk(ordinal: 0, location: nil, text: "Die Burg", embedding: [1, 0, 0])]
        )
        try await store.save(
            FileRecord(path: "/zahlen.xlsx", size: 1, mtime: 1, hash: "b", status: .indexed, error: nil, chunkCount: 0, indexedAt: 0),
            chunks: [StoredChunk(ordinal: 0, location: "Blatt 1", text: "Zahlen", embedding: [0, 1, 0])]
        )
        let index = VectorIndex(try await store.loadEmbeddings())
        let service = SearchService(store: store, embedder: KeywordEmbedder())

        let results = try await service.search("Wo steht die Burg?", in: index)
        #expect(results.map(\.path) == ["/burg.pages"])
        #expect(results.first?.best.text == "Die Burg")
    }

    @Test func reportsUnreachableOllama() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        let index = VectorIndex(EmbeddingMatrix(chunkIDs: [1], dimensions: 3, values: [1, 0, 0]))
        let service = SearchService(store: store, embedder: KeywordEmbedder(failure: OllamaError.notReachable))
        await #expect(throws: SearchError.ollamaUnavailable) {
            try await service.search("Burg", in: index)
        }
    }
}

/// Bildet Stichwörter auf feste Achsen ab – genug, um die Suchkette ohne Ollama zu testen.
private struct KeywordEmbedder: TextEmbedder {
    var failure: Error?
    let modelName = "keyword"

    func embed(_ texts: [String]) async throws -> [[Float]] {
        if let failure { throw failure }
        return texts.map { text in
            let lowered = text.lowercased()
            return [lowered.contains("burg") ? 1 : 0, lowered.contains("zahl") ? 1 : 0, 0.05]
        }
    }
}

@Suite("Textauszug")
struct SnippetTests {
    @Test func extractsTermsIgnoringShortWords() {
        #expect(SnippetBuilder.terms(in: "Wie hoch war die Bevölkerung um 1800?") == ["hoch", "bevölkerung", "1800"])
    }

    @Test func centersSnippetOnFirstTerm() {
        let text = String(repeating: "Vorspann ohne Bezug. ", count: 30) + "Hier geht es um die Sparrenburg in Bielefeld."
        let snippet = SnippetBuilder.snippet(from: text, terms: ["sparrenburg"], maxLength: 200)
        #expect(snippet.hasPrefix("… "))
        #expect(snippet.contains("Sparrenburg"))
    }

    @Test func keepsShortTextUnchanged() {
        #expect(SnippetBuilder.snippet(from: "Kurz\nund  knapp", terms: []) == "Kurz und knapp")
    }

    @Test func highlightsTermsCaseAndDiacriticInsensitive() {
        let attributed = SnippetBuilder.highlighted("Grüße aus KÖLN und Köln", terms: ["koln"])
        let bold = attributed.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }
        #expect(bold.count == 2)
    }
}
