import Foundation
import Testing
@testable import MacCortex

/// Deterministischer Embedder ohne Ollama; zählt die eingebetteten Texte.
private actor FakeEmbedder: TextEmbedder {
    nonisolated let modelName: String
    private let dimensions: Int
    private let failure: Error?
    private(set) var embeddedTexts = 0

    init(modelName: String = "fake-embed", dimensions: Int = 4, failure: Error? = nil) {
        self.modelName = modelName
        self.dimensions = dimensions
        self.failure = failure
    }

    func embed(_ texts: [String]) async throws -> [[Float]] {
        if let failure { throw failure }
        embeddedTexts += texts.count
        return texts.map { text in (0..<dimensions).map { Float(text.count + $0) } }
    }
}

@Suite("Indexierungs-Pipeline")
struct IndexingPipelineTests {
    private struct Fixture {
        let dir: TemporaryDirectory
        let docs: URL
        let store: IndexStore
        let pipeline: IndexingPipeline

        init() throws {
            dir = try TemporaryDirectory()
            docs = dir.url.appending(path: "Dokumente", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
            pipeline = IndexingPipeline(store: store, gate: PauseGate())
        }

        func configuration(roots: [URL]? = nil) -> ScanConfiguration {
            ScanConfiguration(roots: roots ?? [docs], excludedFolderNames: [], maxFileSize: 1_000_000)
        }

        @discardableResult
        func write(_ text: String, to name: String) throws -> URL {
            let url = docs.appending(path: name)
            try Data(text.utf8).write(to: url)
            return url
        }

        func run(_ embedder: TextEmbedder, roots: [URL]? = nil) async throws -> SyncSummary {
            try await pipeline.run(configuration: configuration(roots: roots), embedder: embedder) { _ in }
        }
    }

    @Test func indexesIncrementally() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let embedder = FakeEmbedder()

        try fixture.write("# Titel\nErster Inhalt über Projekte.", to: "a.md")
        let b = try fixture.write("Zweiter Inhalt.", to: "b.txt")
        try fixture.write("", to: "leer.txt")

        // Erster Lauf
        var summary = try await fixture.run(embedder)
        #expect(summary.added == 2)
        #expect(summary.noText == 1)
        let firstCount = await embedder.embeddedTexts
        #expect(firstCount == 2)
        #expect(try await fixture.store.meta(.embeddingModel) == "fake-embed")
        #expect(try await fixture.store.meta(.embeddingDimensions) == "4")

        // Zweiter Lauf ohne Änderungen: nichts wird eingebettet.
        summary = try await fixture.run(embedder)
        #expect(summary.unchangedCount == 3)
        #expect(await embedder.embeddedTexts == firstCount)

        // Nur Zeitstempel geändert, Inhalt gleich: Hash gleich → kein Embedding.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: b.path)
        summary = try await fixture.run(embedder)
        #expect(summary.updated == 0)
        #expect(await embedder.embeddedTexts == firstCount)

        // Inhalt geändert → neu eingebettet.
        try fixture.write("Zweiter Inhalt, jetzt erweitert.", to: "b.txt")
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(120)], ofItemAtPath: b.path)
        summary = try await fixture.run(embedder)
        #expect(summary.updated == 1)
        #expect(await embedder.embeddedTexts == firstCount + 1)

        // Datei gelöscht → aus dem Index entfernt.
        try FileManager.default.removeItem(at: b)
        summary = try await fixture.run(embedder)
        #expect(summary.deleted == 1)
        #expect(try await fixture.store.stats().indexedFiles == 1)
    }

    @Test func removesFilesOfDisabledFolders() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        try fixture.write("Inhalt", to: "a.txt")
        _ = try await fixture.run(FakeEmbedder())

        let summary = try await fixture.run(FakeEmbedder(), roots: [])
        #expect(summary.deleted == 1)
        #expect(try await fixture.store.stats().totalFiles == 0)
    }

    @Test func stopsWhenOllamaIsUnreachableWithoutMarkingFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        try fixture.write("Inhalt", to: "a.txt")

        await #expect(throws: SyncError.ollamaUnavailable) {
            try await fixture.run(FakeEmbedder(failure: OllamaError.notReachable))
        }
        #expect(try await fixture.store.stats().totalFiles == 0)

        // Nächster Lauf holt die Datei nach.
        let summary = try await fixture.run(FakeEmbedder())
        #expect(summary.added == 1)
    }

    @Test func rejectsDifferentEmbeddingModel() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        try fixture.write("Inhalt", to: "a.txt")
        _ = try await fixture.run(FakeEmbedder(modelName: "bge-m3:latest"))

        await #expect(throws: SyncError.embeddingModelMismatch(indexed: "bge-m3:latest", selected: "nomic-embed-text")) {
            try await fixture.run(FakeEmbedder(modelName: "nomic-embed-text"))
        }
        // Gleiches Modell ohne `:latest` gilt als identisch.
        _ = try await fixture.run(FakeEmbedder(modelName: "bge-m3"))
    }

    @Test func marksBrokenFilesAndContinues() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        try fixture.write("kein pdf", to: "kaputt.pdf")
        try fixture.write("Gültiger Text", to: "ok.txt")

        let summary = try await fixture.run(FakeEmbedder())
        #expect(summary.failed == 1)
        #expect(summary.added == 1)
        let failed = try await fixture.store.files(withStatus: .failed)
        #expect(failed.first?.error?.isEmpty == false)
    }

    @Test func pauseGateBlocksUntilResumed() async throws {
        let gate = PauseGate()
        await gate.pause()
        let waiter = Task { await gate.waitIfPaused(); return true }
        try await Task.sleep(for: .milliseconds(50))
        await gate.resume()
        #expect(await waiter.value)
    }
}

private extension SyncSummary {
    var unchangedCount: Int { unchanged }
}
