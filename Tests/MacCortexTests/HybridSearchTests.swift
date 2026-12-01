import Foundation
import Testing
@testable import MacCortex

@Suite("Stichwort-Anfrage")
struct KeywordQueryTests {
    @Test func dropsStopwordsAndShortWords() {
        let query = KeywordQuery("Wie hoch war die Bevölkerung um 1800?")
        #expect(query.terms == [
            .init(text: "hoch", kind: .prefix),
            .init(text: "bevolkerung", kind: .prefix),
            .init(text: "1800", kind: .exact)
        ])
        #expect(query.matchExpression == #""hoch"* OR "bevolkerung"* OR "1800""#)
    }

    @Test func treatsCompoundIdentifiersAndQuotesAsPhrases() {
        let query = KeywordQuery(#"Rechnung RE-2024-0815 „Lessons Learned“ O365"#)
        #expect(query.terms == [
            .init(text: "lessons learned", kind: .phrase),
            .init(text: "rechnung", kind: .prefix),
            .init(text: "re 2024 0815", kind: .phrase),
            .init(text: "o365", kind: .prefix) // ≥ 4 Zeichen → findet auch „O365-Einführung“
        ])
    }

    @Test func returnsNothingForStopwordsOnly() {
        #expect(KeywordQuery("Was ist das?").matchExpression == nil)
        #expect(KeywordQuery("  ").isEmpty)
    }

    @Test func neutralizesFTSSyntax() {
        // Operatoren und Sonderzeichen landen nur als harmlose Wörter in Anführungszeichen.
        let expression = KeywordQuery(#"NEAR(a b) "x" AND * ^ col:val"#).matchExpression ?? ""
        #expect(!expression.contains("("))
        #expect(!expression.contains("^"))
        #expect(!expression.contains(":"))
    }

    @Test func detectsStrongMatches() {
        let query = KeywordQuery("Lessons Learned O365")
        #expect(query.isStrongMatch("HSW – O365 Lessons Learned aus der Einführung"))
        #expect(!query.isStrongMatch("Lessons aus dem Projekt"))

        let many = KeywordQuery("Qualität Management Grundsätze Lieferanten Führung Prozesse")
        #expect(many.isStrongMatch("Qualitätsmanagement: Grundsätze, Führung, Prozesse und Lieferanten"))
    }
}

@Suite("Hybride Zusammenführung")
struct HybridFusionTests {
    @Test func combinesRanksAndKeepsStrongKeywordHitsBelowFloor() {
        let results = HybridRetriever.fuse(
            semantic: [1, 2, 3],
            keyword: [9, 2],
            similarity: [1: 0.62, 2: 0.55, 3: 0.30, 9: 0.21],
            strongKeywordIDs: [9],
            floor: 0.42,
            fusionConstant: 60
        )
        // 2 steht in beiden Listen → vorne; 9 nur wörtlich, aber stark → bleibt trotz 0,21; 3 fällt unter die Schwelle.
        #expect(results.map(\.id) == [2, 1, 9])
        #expect(results.first { $0.id == 9 }?.isKeywordMatch == true)
        #expect(results.first { $0.id == 1 }?.isKeywordMatch == false)
    }

    @Test func dropsWeakKeywordHitsBelowFloor() {
        let results = HybridRetriever.fuse(
            semantic: [1], keyword: [7], similarity: [1: 0.6, 7: 0.2],
            strongKeywordIDs: [], floor: 0.42, fusionConstant: 60
        )
        #expect(results.map(\.id) == [1])
    }
}

@Suite("Volltextindex")
struct KeywordIndexTests {
    private func record(_ path: String) -> FileRecord {
        FileRecord(path: path, size: 1, mtime: 1, hash: "h", status: .indexed, error: nil, chunkCount: 0, indexedAt: 0)
    }

    @Test func keepsFullTextIndexInSyncWithChunks() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        try await store.prepareKeywordIndex()

        try await store.save(record("/docs/Rechnungen 2024.pdf"), chunks: [
            StoredChunk(ordinal: 0, location: nil, text: "Rechnung RE-2024-0815 über Beratung", embedding: [1, 0]),
            StoredChunk(ordinal: 1, location: nil, text: "Zahlbar in Köln", embedding: [0, 1])
        ])
        #expect(try await store.keywordSearch(#""re 2024 0815""#, limit: 10).count == 1)
        #expect(try await store.keywordSearch(#""koln""#, limit: 10).count == 1)
        // Treffer im Dateinamen
        #expect(try await store.keywordSearch(#""rechnungen"*"#, limit: 10).count == 2)

        // Neu speichern ersetzt, Löschen entfernt – über die Trigger.
        try await store.save(record("/docs/Rechnungen 2024.pdf"), chunks: [
            StoredChunk(ordinal: 0, location: nil, text: "Nur noch dieser Text", embedding: [1, 0])
        ])
        #expect(try await store.keywordSearch(#""koln""#, limit: 10).isEmpty)
        try await store.delete(paths: ["/docs/Rechnungen 2024.pdf"])
        #expect(try await store.keywordSearch(#""text""#, limit: 10).isEmpty)

        // Ungültige Anfrage → keine Treffer statt Fehler
        #expect(try await store.keywordSearch("AND OR (", limit: 10).isEmpty)
    }

    @Test func buildsFullTextIndexForExistingChunksOnUpgrade() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = dir.url.appending(path: "index.sqlite")
        do {
            let store = try IndexStore(url: url)
            try await store.save(record("/a/Notiz.md"), chunks: [StoredChunk(ordinal: 0, location: nil, text: "Hypercare Phase", embedding: [1])])
        }
        // Zustand vor dem Update simulieren: Volltextindex leer, Kennzeichen fehlt.
        let raw = try SQLiteDatabase(path: url.path)
        try raw.execute("DELETE FROM chunks_fts; DELETE FROM meta WHERE key = 'keyword_index_ready'; UPDATE meta SET value = '1' WHERE key = 'schema_version';")

        let store = try IndexStore(url: url)
        #expect(try await store.keywordSearch(#""hypercare""#, limit: 10).isEmpty)
        #expect(try await store.prepareKeywordIndex())
        #expect(try await store.keywordSearch(#""hypercare""#, limit: 10).count == 1)
        try await store.prepareContentHashes()
        #expect(try await store.meta(.schemaVersion) == String(IndexStore.schemaVersion))
        #expect(try await store.prepareKeywordIndex() == false)
    }
}

@Suite("Hybride Suche Ende-zu-Ende (ohne Ollama)")
struct HybridSearchServiceTests {
    @Test func findsExactIdentifierThatSemanticsMisses() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        try await store.prepareKeywordIndex()
        try await store.save(
            FileRecord(path: "/r/Rechnung.pdf", size: 1, mtime: 1, hash: "a", status: .indexed, error: nil, chunkCount: 0, indexedAt: 0),
            chunks: [StoredChunk(ordinal: 0, location: "Seite 1", text: "Rechnungsnummer RE-2024-0815", embedding: [0, 0.2, 1])]
        )
        try await store.save(
            FileRecord(path: "/r/Burg.pages", size: 1, mtime: 1, hash: "b", status: .indexed, error: nil, chunkCount: 0, indexedAt: 0),
            chunks: [StoredChunk(ordinal: 0, location: nil, text: "Die Burg", embedding: [1, 0, 0])]
        )
        let index = VectorIndex(try await store.loadEmbeddings())
        let service = SearchService(store: store, embedder: AxisEmbedder())

        let results = try await service.search("RE-2024-0815", in: index)
        #expect(results.first?.path == "/r/Rechnung.pdf")
        #expect(results.first?.best.isKeywordMatch == true)
    }
}

/// Liefert für jede Anfrage denselben Vektor nahe „Burg“ – semantisch würde die Rechnung nie gefunden.
private struct AxisEmbedder: TextEmbedder {
    let modelName = "axis"
    func embed(_ texts: [String]) async throws -> [[Float]] { texts.map { _ in [1, 0.1, 0] } }
}
