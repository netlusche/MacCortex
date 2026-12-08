import Foundation
import Testing
@testable import MacCortex

@Suite("Ähnliche Dokumente")
struct SimilarDocumentsTests {
    private func makeStore(_ dir: TemporaryDirectory) async throws -> IndexStore {
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        func save(_ path: String, hash: String, _ chunks: [[Float]]) async throws {
            try await store.save(
                FileRecord(path: path, size: 1, mtime: 1, hash: path, status: .indexed, error: nil,
                           chunkCount: chunks.count, indexedAt: 0, contentHash: hash),
                chunks: chunks.enumerated().map { StoredChunk(ordinal: $0, location: "Seite \($0 + 1)", text: "\(path) \($0)", embedding: $1) }
            )
        }
        try await save("/r/quelle.pdf", hash: "q", [[1, 0, 0], [0.9, 0.1, 0]])
        try await save("/r/kopie/quelle.pdf", hash: "q", [[1, 0, 0], [0.9, 0.1, 0]])      // identische Kopie
        try await save("/r/aehnlich.pdf", hash: "a", [[0.95, 0.05, 0], [0, 0, 1]])
        try await save("/r/fassung1.pdf", hash: "f", [[0.9, 0.2, 0]])
        try await save("/r/fassung2.pdf", hash: "f", [[0.9, 0.2, 0]])                     // gleicher Inhalt
        try await save("/r/fremd.pdf", hash: "x", [[0, 1, 0]])
        return store
    }

    @Test func findsSimilarWithoutSourceCopiesAndDuplicates() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try await makeStore(dir)
        let index = VectorIndex(try await store.loadEmbeddings())
        let found = try await SimilarDocumentFinder(store: store).find(similarTo: "/r/quelle.pdf", full: index, in: index)
        let paths = found.map(\.path)
        #expect(!paths.contains("/r/quelle.pdf"))
        #expect(!paths.contains("/r/kopie/quelle.pdf"))
        #expect(!paths.contains("/r/fremd.pdf"))
        #expect(paths.filter { $0.hasPrefix("/r/fassung") }.count == 1)
        #expect(paths.contains("/r/aehnlich.pdf"))
        // Bester Abschnitt zuerst; die Relevanz ist die des Dokuments.
        let similar = try #require(found.first { $0.path == "/r/aehnlich.pdf" })
        #expect(similar.best.location == "Seite 1")
        #expect(similar.score > 0.55)
        #expect(similar.modified != nil)
    }

    @Test func searchesFilteredIndexWithSourceOutsideTheFilter() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try await makeStore(dir)
        let full = VectorIndex(try await store.loadEmbeddings())
        let onlyFassungen = full.restricted(to: try await store.chunkIDs(forFiles: ["/r/fassung1.pdf", "/r/fassung2.pdf"]))
        let found = try await SimilarDocumentFinder(store: store).find(similarTo: "/r/quelle.pdf", full: full, in: onlyFassungen)
        #expect(found.count == 1)
        #expect(found.first?.path.hasPrefix("/r/fassung") == true)
    }

    @Test func unknownSourceFindsNothing() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try await makeStore(dir)
        let index = VectorIndex(try await store.loadEmbeddings())
        #expect(try await SimilarDocumentFinder(store: store).find(similarTo: "/r/gibt-es-nicht.pdf", full: index, in: index).isEmpty)
    }

    @Test func sourceRowStartsAtTheBeginningOfTheDocument() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try await makeStore(dir)
        let source = try #require(try await SimilarDocumentFinder(store: store).sourceResult(for: "/r/quelle.pdf"))
        #expect(source.path == "/r/quelle.pdf")
        #expect(source.best.location == "Seite 1")
        #expect(source.modified != nil)
        #expect(try await SimilarDocumentFinder(store: store).sourceResult(for: "/r/gibt-es-nicht.pdf") == nil)
    }

    @Test func ranksByThemeAndCoverage() {
        let ranked = SimilarDocumentFinder.rank(
            source: "/s",
            theme: [.init(chunkID: 10, score: 0.9), .init(chunkID: 20, score: 0.8), .init(chunkID: 30, score: 0.5)],
            samples: [[.init(chunkID: 21, score: 0.9), .init(chunkID: 10, score: 0.6)]],
            paths: [10: "/a", 20: "/b", 21: "/b", 30: "/c"],
            hashes: [:], minimumScore: 0.55, relativeWindow: 0.2, limit: 10
        )
        // /b: (0,8 + 0,9) / 2 = 0,85 vor /a: (0,9 + 0,6) / 2 = 0,75; /c: 0,25 fällt raus.
        #expect(ranked.map(\.path) == ["/b", "/a"])
        #expect(ranked.first?.chunkIDs == [20])
    }

    @Test func spreadsSamplesOverTheDocument() {
        #expect(SimilarDocumentFinder.evenlySpaced(Array(0..<10), count: 4) == [0, 2, 5, 7])
        #expect(SimilarDocumentFinder.evenlySpaced([1, 2], count: 16) == [1, 2])
        #expect(VectorIndex.mean([]) == nil)
        #expect(VectorIndex.mean([[2, 0], [0, 2]]).map { abs($0[0] - 0.7071) < 0.001 } == true)
    }
}
