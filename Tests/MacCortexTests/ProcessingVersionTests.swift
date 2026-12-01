import Foundation
import Testing
@testable import MacCortex

/// Zählt eingebettete Texte – genug, um „neu eingebettet ja/nein“ zu prüfen.
private actor CountingEmbedder: TextEmbedder {
    nonisolated let modelName = "fake-embed"
    private(set) var embeddedTexts = 0

    func embed(_ texts: [String]) async throws -> [[Float]] {
        embeddedTexts += texts.count
        return texts.map { [Float($0.count), 1, 0, 0] }
    }
}

@Suite("Versionierte Verarbeitung")
struct ProcessingVersionTests {
    @Test func contentHashReflectsTextAndLocation() {
        let a = [TextChunk(location: "Seite 1", text: "Inhalt")]
        #expect(ProcessingVersion.contentHash(of: a) == ProcessingVersion.contentHash(of: a))
        #expect(ProcessingVersion.contentHash(of: a) != ProcessingVersion.contentHash(of: [TextChunk(location: "Seite 2", text: "Inhalt")]))
        #expect(ProcessingVersion.contentHash(of: a) != ProcessingVersion.contentHash(of: [TextChunk(location: "Seite 1", text: "Inhalt!")]))
        #expect(ProcessingVersion.current(for: .pdf) >= ProcessingVersion.initial)
    }

    @Test func changeDetectorReprocessesOutdatedFiles() {
        func file(_ name: String, kind: DocumentKind = .pdf, availability: ScannedFile.Availability = .local) -> ScannedFile {
            ScannedFile(url: URL(fileURLWithPath: "/r/\(name)"), kind: kind, size: 10, mtime: 100, availability: availability, isPackage: false)
        }
        func record(_ name: String, status: FileStatus, version: Int) -> FileRecord {
            FileRecord(path: "/r/\(name)", size: 10, mtime: 100, hash: "h", status: status, error: nil,
                       chunkCount: 1, indexedAt: 0, processingVersion: version)
        }
        let scan = ScanResult(files: [
            file("alt.pdf"), file("scan.pdf"), file("aktuell.pdf"), file("notiz.md", kind: .markdown),
            file("wolke.pdf", availability: .cloudOnly)
        ], unreadableRoots: [])
        let existing = [
            "/r/alt.pdf": record("alt.pdf", status: .indexed, version: 101),
            "/r/scan.pdf": record("scan.pdf", status: .noText, version: 101),
            "/r/aktuell.pdf": record("aktuell.pdf", status: .indexed, version: 102),
            "/r/notiz.md": record("notiz.md", status: .indexed, version: 101),
            "/r/wolke.pdf": record("wolke.pdf", status: .indexed, version: 101)
        ]
        // Nur PDF auf Version 102 angehoben.
        let changes = ChangeDetector.diff(scan: scan, existing: existing) { $0 == .pdf ? 102 : 101 }
        #expect(Set(changes.toProcess.map(\.url.lastPathComponent)) == ["alt.pdf", "scan.pdf"])
        #expect(changes.unchangedCount == 3)
    }

    @Test func versionBumpReembedsOnlyChangedContent() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let docs = dir.url.appending(path: "docs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        try Data("Gleicher Inhalt bleibt gleich.".utf8).write(to: docs.appending(path: "a.txt"))
        try Data("Dieser Inhalt wird sich ändern.".utf8).write(to: docs.appending(path: "b.txt"))
        try Data().write(to: docs.appending(path: "leer.txt"))

        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        let configuration = ScanConfiguration(roots: [docs], excludedFolderNames: [], maxFileSize: 1_000_000)
        let embedder = CountingEmbedder()

        var pipeline = IndexingPipeline(store: store, gate: PauseGate())
        pipeline.processingVersion = { _ in 101 }
        _ = try await pipeline.run(configuration: configuration, embedder: embedder) { _ in }
        let afterFirstRun = await embedder.embeddedTexts
        #expect(afterFirstRun == 2)

        // „Extraktion hat sich für b.txt geändert“: gespeicherten Inhalts-Prüfwert verfälschen.
        let bPath = try #require(try await store.allFiles().keys.first { $0.hasSuffix("/b.txt") })
        var bRecord = try #require(try await store.allFiles()[bPath])
        let bChunks = try await store.chunks(forPath: bPath)
        bRecord.contentHash = "veraltet"
        try await store.save(bRecord, chunks: bChunks)

        // Versionssprung für Text-Dateien
        pipeline.processingVersion = { _ in 102 }
        let summary = try await pipeline.run(configuration: configuration, embedder: embedder) { _ in }

        #expect(summary.refreshed == 2)      // a.txt (gleicher Inhalt) + leer.txt (weiterhin leer)
        #expect(summary.reprocessed == 1)    // b.txt
        #expect(await embedder.embeddedTexts == afterFirstRun + 1)
        let files = try await store.allFiles()
        #expect(files.values.allSatisfy { $0.processingVersion == 102 })

        // Danach ist alles aktuell.
        let third = try await pipeline.run(configuration: configuration, embedder: embedder) { _ in }
        #expect(third.unchanged == 3)
        #expect(third.refreshed == 0)
    }

    @Test func computesContentHashesForExistingIndexOnUpgrade() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = dir.url.appending(path: "index.sqlite")
        let chunks = [
            StoredChunk(ordinal: 0, location: "Seite 1", text: "Erste Stelle", embedding: [1]),
            StoredChunk(ordinal: 1, location: nil, text: "Zweite Stelle", embedding: [1])
        ]
        do {
            let store = try IndexStore(url: url)
            try await store.save(
                FileRecord(path: "/a.pdf", size: 1, mtime: 1, hash: "h", status: .indexed, error: nil, chunkCount: 0, indexedAt: 0),
                chunks: chunks
            )
            try await store.save(
                FileRecord(path: "/scan.pdf", size: 1, mtime: 1, hash: "s", status: .noText, error: nil, chunkCount: 0, indexedAt: 0),
                chunks: []
            )
        }
        // Zustand vor dem Update: keine Prüfwerte.
        try SQLiteDatabase(path: url.path).execute("UPDATE files SET content_hash = NULL; DELETE FROM meta WHERE key = 'content_hashes_ready';")

        let store = try IndexStore(url: url)
        #expect(try await store.prepareContentHashes() == 1)
        let files = try await store.allFiles()
        #expect(files["/a.pdf"]?.contentHash == ProcessingVersion.contentHash(of: chunks.map { TextChunk(location: $0.location, text: $0.text) }))
        #expect(files["/scan.pdf"]?.contentHash == ProcessingVersion.contentHash(of: [TextChunk]()))
        #expect(try await store.prepareContentHashes() == 0)
    }
}
