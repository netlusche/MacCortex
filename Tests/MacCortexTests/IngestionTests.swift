import Foundation
import Testing
@testable import MacCortex

@Suite("Chunker")
struct ChunkerTests {
    let chunker = Chunker()

    @Test func keepsShortTextInOneChunk() {
        let chunks = chunker.chunks(for: ExtractedDocument(sections: [.prose(location: "Seite 1", text: "Kurzer Text.")], method: "t"))
        #expect(chunks == [TextChunk(location: "Seite 1", text: "Kurzer Text.")])
    }

    @Test func splitsLongTextWithOverlapAndSizeLimit() {
        let paragraph = (1...12).map { "Satz \($0) erklärt einen wichtigen Aspekt des Projekts." }.joined(separator: " ")
        let text = Array(repeating: paragraph, count: 6).joined(separator: "\n")
        let chunks = chunker.splitProse(text, location: nil)

        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.text.count <= chunker.maxSize })
        // Überlappung: Anfang von Chunk 2 stammt aus dem Ende von Chunk 1.
        let start = String(chunks[1].text.prefix(30))
        #expect(chunks[0].text.contains(start))
    }

    @Test func mergesTinySlides() {
        let document = ExtractedDocument(sections: [
            .slide(number: 1, title: "Agenda", body: "Punkt A", notes: nil),
            .slide(number: 2, title: "Ziele", body: "Punkt B", notes: "Notiz"),
            // Lang genug, dass ein Zusammenlegen die Zielgröße überschreiten würde.
            .slide(number: 3, title: "Details", body: String(repeating: "Inhalt ", count: 150), notes: nil)
        ], method: "t")
        let chunks = chunker.chunks(for: document)
        #expect(chunks.first?.location == "Folie 1–2")
        #expect(chunks.first?.text.contains("Notizen: Notiz") == true)
        #expect(chunks.last?.location == "Folie 3")
    }

    @Test func repeatsTableHeaderPerChunk() {
        let rows = [["Name", "Wert"]] + (1...200).map { ["Eintrag \($0)", "\($0 * 10)"] }
        let chunks = chunker.splitTable(rows, sheet: "Daten")
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.text.hasPrefix("Name | Wert\n") })
        #expect(chunks.first?.location?.hasPrefix("Blatt Daten, Zeilen 2–") == true)
        #expect(chunks.last?.location?.hasSuffix("–201") == true)
    }

    @Test func combinesLocations() {
        #expect(Chunker.combine("Seite 3", "Seite 4") == "Seite 3–4")
        #expect(Chunker.combine("Folie 1–2", "Folie 3") == "Folie 1–3")
        #expect(Chunker.combine("Einleitung", "Fazit") == "Einleitung – Fazit")
        #expect(Chunker.combine(nil, "Seite 1") == "Seite 1")
    }

    @Test func buildsEmbeddingInput() {
        let input = Chunker.embeddingInput(for: TextChunk(location: "Folie 2", text: "Inhalt"), fileName: "Deck.pptx")
        #expect(input == "Datei: Deck.pptx\nAbschnitt: Folie 2\n\nInhalt")
    }
}

@Suite("Änderungserkennung")
struct ChangeDetectorTests {
    private func file(_ path: String, size: Int64 = 10, mtime: Double = 100, availability: ScannedFile.Availability = .local) -> ScannedFile {
        ScannedFile(url: URL(fileURLWithPath: path), kind: .plainText, size: size, mtime: mtime, availability: availability, isPackage: false)
    }

    private func record(_ path: String, size: Int64 = 10, mtime: Double = 100, status: FileStatus = .indexed) -> FileRecord {
        FileRecord(path: path, size: size, mtime: mtime, hash: "h", status: status, error: nil, chunkCount: 1, indexedAt: 0)
    }

    @Test func classifiesFiles() {
        let scan = ScanResult(files: [
            file("/r/neu.txt"),
            file("/r/gleich.txt"),
            file("/r/geaendert.txt", mtime: 200),
            file("/r/fehler-alt.txt"),
            file("/r/ausgelagert.txt", availability: .cloudOnly),
            file("/r/nur-cloud.txt", availability: .cloudOnly),
            file("/r/gross.txt", availability: .tooLarge)
        ], unreadableRoots: [URL(fileURLWithPath: "/offline")])

        let existing = [
            "/r/gleich.txt": record("/r/gleich.txt"),
            "/r/geaendert.txt": record("/r/geaendert.txt"),
            "/r/fehler-alt.txt": record("/r/fehler-alt.txt", status: .failed),
            "/r/ausgelagert.txt": record("/r/ausgelagert.txt"),
            "/r/weg.txt": record("/r/weg.txt"),
            "/offline/datei.txt": record("/offline/datei.txt")
        ]

        let changes = ChangeDetector.diff(scan: scan, existing: existing)
        #expect(Set(changes.toProcess.map(\.path)) == ["/r/neu.txt", "/r/geaendert.txt"])
        #expect(Set(changes.toMark.map(\.path)) == ["/r/nur-cloud.txt", "/r/gross.txt"])
        #expect(changes.deletedPaths == ["/r/weg.txt"])
        #expect(changes.unchangedCount == 3)
    }
}

@Suite("Scanner")
struct FileScannerTests {
    @Test func findsSupportedFilesAndSkipsJunk() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        try dir.write("a", to: "notiz.md")
        try dir.write("b", to: "Unterordner/bericht.txt")
        try dir.write("c", to: "archiv.zip")
        try dir.write("d", to: ".versteckt.txt")
        try dir.write("e", to: "~$sperre.docx")
        try dir.write("f", to: "node_modules/paket.md")
        try dir.write(String(repeating: "x", count: 2_000), to: "gross.txt")

        let configuration = ScanConfiguration(
            roots: [dir.url, dir.url.appending(path: "fehlt")],
            excludedFolderNames: ScanConfiguration.defaultExcludedFolderNames,
            maxFileSize: 1_000
        )
        let result = try FileScanner().scan(configuration)
        let names = Dictionary(uniqueKeysWithValues: result.files.map { ($0.url.lastPathComponent, $0) })

        #expect(Set(names.keys) == ["notiz.md", "bericht.txt", "gross.txt"])
        // Kein Dokument: nur über den Namen auffindbar.
        #expect(result.otherFiles.map { ($0.path as NSString).lastPathComponent } == ["archiv.zip"])
        #expect(names["notiz.md"]?.kind == .markdown)
        #expect(names["gross.txt"]?.availability == .tooLarge)
        #expect(result.unreadableRoots.count == 1)
    }

    @Test func hashesContent() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let a = try dir.write("gleich", to: "a.txt")
        let b = try dir.write("gleich", to: "b.txt")
        let c = try dir.write("anders", to: "c.txt")
        #expect(try FileHasher.sha256(of: a) == FileHasher.sha256(of: b))
        #expect(try FileHasher.sha256(of: a) != FileHasher.sha256(of: c))
    }
}

@Suite("IndexStore")
struct IndexStoreTests {
    @Test func savesReadsAndDeletes() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))

        let record = FileRecord(path: "/x/a.md", size: 5, mtime: 1, hash: "abc", status: .indexed, error: nil, chunkCount: 0, indexedAt: 10)
        let chunks = [
            StoredChunk(ordinal: 0, location: "Seite 1", text: "Hallo", embedding: [0.25, -1, 3.5]),
            StoredChunk(ordinal: 1, location: nil, text: "Welt", embedding: [1, 2, 3])
        ]
        try await store.save(record, chunks: chunks)
        try await store.save(FileRecord(path: "/x/b.pdf", size: 1, mtime: 1, hash: nil, status: .noText, error: nil, chunkCount: 0, indexedAt: 10), chunks: [])

        #expect(try await store.chunks(forPath: "/x/a.md") == chunks)
        var stats = try await store.stats()
        #expect(stats.chunkCount == 2)
        #expect(stats.indexedFiles == 1)
        #expect(stats.filesByStatus[.noText] == 1)

        // Erneutes Speichern ersetzt die Chunks.
        try await store.save(record, chunks: [chunks[0]])
        #expect(try await store.chunks(forPath: "/x/a.md").count == 1)

        try await store.touch(path: "/x/a.md", size: 6, mtime: 2)
        #expect(try await store.allFiles()["/x/a.md"]?.mtime == 2)

        try await store.delete(paths: ["/x/a.md"])
        stats = try await store.stats()
        #expect(stats.chunkCount == 0)
        #expect(stats.totalFiles == 1)
    }

    @Test func storesMetaAndResets() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        try await store.setMeta(.embeddingModel, "bge-m3")
        try await store.save(FileRecord(path: "/a", size: 1, mtime: 1, hash: nil, status: .failed, error: "x", chunkCount: 0, indexedAt: 0), chunks: [])

        #expect(try await store.meta(.embeddingModel) == "bge-m3")
        try await store.reset()
        #expect(try await store.meta(.embeddingModel) == nil)
        #expect(try await store.meta(.schemaVersion) == String(IndexStore.schemaVersion))
        #expect(try await store.stats().totalFiles == 0)
    }
}
