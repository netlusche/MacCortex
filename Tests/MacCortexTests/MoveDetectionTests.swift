import Foundation
import Testing
@testable import MacCortex

/// Zählt eingebettete Texte – so lässt sich prüfen, dass Umzüge nichts neu berechnen.
private actor CountingEmbedder: TextEmbedder {
    nonisolated let modelName = "fake-embed"
    private let failure: Error?
    private(set) var embeddedTexts = 0
    private(set) var inputs: [String] = []

    init(failure: Error? = nil) { self.failure = failure }

    func embed(_ texts: [String]) async throws -> [[Float]] {
        if let failure { throw failure }
        embeddedTexts += texts.count
        inputs += texts
        return texts.map { text in (0..<4).map { Float(text.count + $0) } }
    }
}

@Suite("Verschieben, Kopieren, Umbenennen")
struct MoveDetectionTests {
    private struct Fixture {
        let dir: TemporaryDirectory
        let docs: URL
        let store: IndexStore

        init() throws {
            dir = try TemporaryDirectory()
            docs = dir.url.appending(path: "Dokumente", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        }

        @discardableResult
        func write(_ text: String, to relativePath: String) throws -> URL {
            let url = docs.appending(path: relativePath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            return url
        }

        func move(_ from: String, _ to: String) throws {
            let target = docs.appending(path: to)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: docs.appending(path: from), to: target)
        }

        func run(_ embedder: TextEmbedder, version: Int? = nil) async throws -> SyncSummary {
            var pipeline = IndexingPipeline(store: store, gate: PauseGate())
            if let version { pipeline.processingVersion = { _ in version } }
            let configuration = ScanConfiguration(roots: [docs], excludedFolderNames: [], maxFileSize: 1_000_000)
            return try await pipeline.run(configuration: configuration, embedder: embedder) { _ in }
        }

        func indexedPaths() async throws -> [String] {
            try await store.allFiles().keys.compactMap { $0.components(separatedBy: "/Dokumente/").last }.sorted()
        }
    }

    private let text = "# Haftpflicht\n\nVersicherungsschein Nummer 4711. Die Police gilt ab dem 1. Januar."

    // MARK: Index

    @Test func movedFolderKeepsChunksWithoutRecomputing() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let embedder = CountingEmbedder()
        try fixture.write(text, to: "Alt/Police.md")
        _ = try await fixture.run(embedder)
        let embedded = await embedder.embeddedTexts
        let chunkIDs = try await fixture.store.loadEmbeddings().chunkIDs

        try fixture.move("Alt", "Neu")
        let summary = try await fixture.run(embedder)

        #expect(summary.moved == 1)
        #expect(summary.added == 0 && summary.deleted == 0)
        #expect(await embedder.embeddedTexts == embedded) // nichts neu eingebettet
        #expect(try await fixture.store.loadEmbeddings().chunkIDs == chunkIDs) // dieselben Chunks
        #expect(try await fixture.indexedPaths() == ["Neu/Police.md"])
        #expect(summary.moves.count == 1)
        #expect(summary.moves.first.map { $0.key.hasSuffix("/Alt/Police.md") && $0.value.hasSuffix("/Neu/Police.md") } == true)
        // Beim zweiten Lauf ist alles unverändert.
        let again = try await fixture.run(embedder)
        #expect(!again.changedAnything)
    }

    @Test func copyReusesChunksWithoutRecomputing() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let embedder = CountingEmbedder()
        try fixture.write(text, to: "Versicherungen/Police.md")
        _ = try await fixture.run(embedder)
        let embedded = await embedder.embeddedTexts

        try fixture.write(text, to: "Steuer 2025/Police.md")
        let summary = try await fixture.run(embedder)

        #expect(summary.copied == 1 && summary.added == 0)
        #expect(await embedder.embeddedTexts == embedded)
        #expect(try await fixture.indexedPaths() == ["Steuer 2025/Police.md", "Versicherungen/Police.md"])
        #expect(try await fixture.store.stats().chunkCount == 2 * embedded)
        #expect(summary.moves.isEmpty) // Kopien sind keine Umzüge
    }

    @Test func renamedFileIsReembeddedUnderTheNewName() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let embedder = CountingEmbedder()
        try fixture.write(text, to: "scan_001.md")
        _ = try await fixture.run(embedder)
        let embedded = await embedder.embeddedTexts

        try fixture.move("scan_001.md", "Haftpflicht Police.md")
        let summary = try await fixture.run(embedder)

        #expect(summary.renamed == 1)
        #expect(summary.added == 0 && summary.deleted == 0)
        #expect(await embedder.embeddedTexts == 2 * embedded) // gleiche Texte, neu eingebettet …
        #expect(await embedder.inputs.last?.contains("Datei: Haftpflicht Police.md") == true) // … mit neuem Namen
        #expect(try await fixture.indexedPaths() == ["Haftpflicht Police.md"])
        #expect(summary.moves.count == 1)
    }

    @Test func outdatedProcessingIsNotReused() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let embedder = CountingEmbedder()
        try fixture.write(text, to: "Alt/Police.md")
        _ = try await fixture.run(embedder, version: 101)

        try fixture.move("Alt", "Neu")
        let summary = try await fixture.run(embedder, version: 102)

        #expect(summary.moved == 0)
        #expect(summary.added == 1 && summary.deleted == 1)
        #expect(try await fixture.indexedPaths() == ["Neu/Police.md"])
    }

    @Test func vanishedFilesAreRemovedEvenIfTheSyncFails() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        try fixture.write(text, to: "Alt.md")
        _ = try await fixture.run(CountingEmbedder())

        try FileManager.default.removeItem(at: fixture.docs.appending(path: "Alt.md"))
        try fixture.write("Ganz anderer Inhalt.", to: "Neu.md")
        await #expect(throws: SyncError.ollamaUnavailable) {
            _ = try await fixture.run(CountingEmbedder(failure: OllamaError.notReachable))
        }
        #expect(try await fixture.indexedPaths().contains("Alt.md") == false)
    }

    // MARK: Ordner-Umzüge ableiten

    @Test func derivesRenamedFolder() {
        let existing: Set<String> = ["/D/Themen", "/D/Themen/Kind"]
        let remap = PathRemap(
            files: ["/D/4 - THEMEN/Kind/a.pdf": "/D/Themen/Kind/a.pdf", "/D/4 - THEMEN/b.pdf": "/D/Themen/b.pdf"],
            directoryExists: existing.contains
        )
        #expect(remap.folders == ["/D/4 - THEMEN": "/D/Themen"])
        #expect(remap.mappedFolder("/D/4 - THEMEN/Kind") == "/D/Themen/Kind")
        #expect(remap.mappedFolder("/D/4 - THEMEN-alt") == nil)
        #expect(remap.mapped("/D/4 - THEMEN/b.pdf") == "/D/Themen/b.pdf")
    }

    @Test func derivesMovedSubfolderWhenParentStillExists() {
        // „Steuer 2024“ wurde von „Eingang“ nach „Finanzen“ verschoben – „Eingang“ gibt es noch.
        let existing: Set<String> = ["/D/Eingang", "/D/Finanzen", "/D/Finanzen/Steuer 2024"]
        let remap = PathRemap(
            files: ["/D/Eingang/Steuer 2024/a.pdf": "/D/Finanzen/Steuer 2024/a.pdf"],
            directoryExists: existing.contains
        )
        #expect(remap.folders == ["/D/Eingang/Steuer 2024": "/D/Finanzen/Steuer 2024"])
        #expect(remap.mappedFolder("/D/Eingang") == nil)
    }

    @Test func renamedFilesAndConflictsGiveNoFolderMove() {
        let renamed = PathRemap(files: ["/D/scan.pdf": "/D/Police.pdf"], directoryExists: { _ in true })
        #expect(renamed.folders.isEmpty)

        // Ein Ordner wurde aufgeteilt: kein eindeutiges Ziel.
        let split = PathRemap(
            files: ["/D/Alt/a.pdf": "/D/Neu1/a.pdf", "/D/Alt/b.pdf": "/D/Neu2/b.pdf"],
            directoryExists: { $0 != "/D/Alt" }
        )
        #expect(split.folders.isEmpty)
    }

    // MARK: Mappen und Chats

    private func candidate(_ path: String, copies: [String] = []) -> CollectionCandidate {
        CollectionCandidate(path: path, score: 0.5, location: nil, passage: "Text", isKeywordMatch: false, copies: copies)
    }

    @Test func collectionsFollowMovedFilesAndFolders() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "Notfall", kind: .topic, topic: "Versicherung").id
        try await store.applyCandidates(
            [candidate("/D/Alt/a.pdf", copies: ["/D/Kopie/a.pdf"]), candidate("/D/Alt/b.pdf"), candidate("/D/Neu/b.pdf")],
            to: id, markNew: false
        )
        try await store.setStatus(.accepted, paths: ["/D/Alt/a.pdf", "/D/Alt/b.pdf"], in: id)
        try await store.setDescription("Haftpflicht", edited: true, path: "/D/Alt/a.pdf", in: id)
        try await store.excludeFolder("/D/Alt/Privat", in: id)
        try await store.setSearchFolders(["/D/Alt"], in: id)
        _ = try await store.saveEntry(EmergencyEntry(category: nil, documents: ["/D/Alt/a.pdf"], origin: .manual), in: id)

        let remap = PathRemap(
            files: ["/D/Alt/a.pdf": "/D/Neu/a.pdf", "/D/Alt/b.pdf": "/D/Neu/b.pdf"],
            folders: ["/D/Alt": "/D/Neu"]
        )
        #expect(try await store.applyMoves(remap))

        let items = try await store.items(in: id)
        #expect(items.map(\.path).sorted() == ["/D/Neu/a.pdf", "/D/Neu/b.pdf"])
        let a = try #require(items.first { $0.path == "/D/Neu/a.pdf" })
        #expect(a.status == .accepted && a.description == "Haftpflicht" && a.copies == ["/D/Kopie/a.pdf"])
        // Der neue Pfad war schon als Vorschlag da – die übernommene Entscheidung gewinnt.
        #expect(items.first { $0.path == "/D/Neu/b.pdf" }?.status == .accepted)
        #expect(try await store.excludedFolders(in: id) == ["/D/Neu/Privat"])
        #expect(try await store.searchFolders(in: id) == ["/D/Neu"])
        #expect(try await store.entries(in: id).first?.documents == ["/D/Neu/a.pdf"])
        // Nichts mehr zu tun.
        #expect(try await store.applyMoves(remap) == false)
    }

    @Test func chatSourcesFollowMovedFiles() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try ChatStore(url: dir.url.appending(path: "chats.sqlite"))
        let chatID = UUID()
        let source = ChatSource(number: 1, path: "/D/Alt/a.pdf", location: "Seite 1", text: "Text", score: 0.6)
        let answer = ChatTurn(role: .assistant, text: "Siehe [1]", sources: [source], state: .done)
        try await store.createChat(id: chatID, title: "Frage")
        try await store.saveTurn(answer, in: chatID, position: 0)

        let changed = try await store.applyMoves(PathRemap(files: [:], folders: ["/D/Alt": "/D/Neu"]))

        #expect(changed == 1)
        let turns = try await store.turns(in: chatID)
        #expect(turns.first?.sources.first?.path == "/D/Neu/a.pdf")
        #expect(turns.first?.sources.first?.location == "Seite 1")
    }
}
