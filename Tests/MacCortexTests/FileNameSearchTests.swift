import Foundation
import Testing
@testable import MacCortex

/// Deterministischer Embedder ohne Ollama; zählt die eingebetteten Texte.
private actor NameEmbedder: TextEmbedder {
    nonisolated let modelName = "fake-embed"
    private(set) var embeddedTexts = 0

    func embed(_ texts: [String]) async throws -> [[Float]] {
        embeddedTexts += texts.count
        return texts.map { text in (0..<4).map { Float(text.count + $0) } }
    }
}

@Suite("Suche über Dateinamen")
struct FileNameSearchTests {
    // MARK: Regeln

    @Test func queryWordsKeepShortWordsAndDropFillers() {
        #expect(FileNameMatch.queryWords("PSM II Cheat Sheet") == ["psm", "ii", "cheat", "sheet"])
        #expect(FileNameMatch.queryWords("die Rechnung für März") == ["rechnung", "marz"])
        // Nur Füllwörter: dann doch suchen.
        #expect(FileNameMatch.queryWords("Die") == ["die"])
    }

    @Test func clearFileNameSearchIsPinned() throws {
        let words = FileNameMatch.queryWords("PSM II Cheat Sheet")
        let score = try #require(FileNameMatch.score(query: words, fileName: "PSM II Cheat Sheet - 2017er Guide.png"))
        #expect(score.matchesAll)
        #expect(score.isPinned)
    }

    @Test func singleWordsAndLooseMatchesAreNotPinned() throws {
        let single = try #require(FileNameMatch.score(query: ["rechnung"], fileName: "Rechnung.pdf"))
        #expect(single.coverage == 1)
        #expect(!single.isPinned)

        let loose = try #require(FileNameMatch.score(
            query: FileNameMatch.queryWords("Rechnung Telekom"), fileName: "Rechnung Telekom 2024-03.pdf"
        ))
        #expect(loose.matchesAll)
        #expect(!loose.isPinned)
    }

    @Test func typoStillCountsButIsNotPinned() throws {
        let score = try #require(FileNameMatch.score(
            query: FileNameMatch.queryWords("PSM II Cheat Sheat"), fileName: "PSM II Cheat Sheet - 2017er Guide.png"
        ))
        #expect(score.matchedQueryWords == 3)
        #expect(!score.isPinned)
        // Weniger als die Hälfte der Wörter: kein Treffer.
        #expect(FileNameMatch.score(query: ["psm", "agile", "budget", "plan"], fileName: "PSM.png") == nil)
    }

    // MARK: Tippfehler

    private let vocabulary: Set<String> = ["psm", "ii", "cheat", "sheet", "2017er", "guide", "vertrag", "vortrag", "konto",
                                           "kontakt", "versicherungsschein", "rechnung", "2024"]

    @Test func typosCountOnlyForWordsThatNoFileNameContains() {
        let unknown = FileNameMatch.unknownWords(["sheat", "vertrag", "konto", "rechnug", "versich", "ii", "2025"], vocabulary: vocabulary)
        // „versich“ ist Wortanfang, „ii“ zu kurz, „2025“ eine Zahl – nur echte Unbekannte bleiben.
        #expect(unknown == ["sheat", "rechnug"])
    }

    @Test func recognizesTyposButNotOtherRealWords() {
        #expect(FileNameMatch.matchesWithTypo("sheat", "sheet"))
        #expect(FileNameMatch.matchesWithTypo("rechnug", "rechnungen"))
        #expect(FileNameMatch.matchesWithTypo("lebenslauff", "lebenslauf"))
        #expect(FileNameMatch.matchesWithTypo("versicherrung", "versicherungsschein"))
        #expect(FileNameMatch.matchesWithTypo("kanbna", "kanban")) // vertauschte Buchstaben
        // Anderer Anfangsbuchstabe, zu kurz, Zahlen: nie.
        #expect(!FileNameMatch.matchesWithTypo("sheat", "wheat"))
        #expect(!FileNameMatch.matchesWithTypo("plan", "plon"))
        #expect(!FileNameMatch.matchesWithTypo("20245", "20246"))
        #expect(!FileNameMatch.matchesWithTypo("sheat", "shop"))
    }

    @Test func correctlySpelledWordsStayExact() throws {
        let tolerant = FileNameMatch.unknownWords(["vertrag"], vocabulary: vocabulary)
        #expect(FileNameMatch.score(query: ["vertrag"], fileName: "Vortrag Agile.pptx", tolerant: tolerant) == nil)
        #expect(try #require(FileNameMatch.score(query: ["vertrag"], fileName: "Vertrag 2024.pdf", tolerant: tolerant)).matchesAll)
    }

    @Test func aTypoStillPinsButExactMatchesComeFirst() throws {
        let query = FileNameMatch.queryWords("PSM II Cheat Sheat")
        let tolerant = FileNameMatch.unknownWords(query, vocabulary: vocabulary)
        let name = "PSM II Cheat Sheet - 2017er Guide.png"
        let typo = try #require(FileNameMatch.score(query: query, fileName: name, tolerant: tolerant))
        #expect(typo.matchesAll)
        #expect(typo.fuzzyQueryWords == 1)
        #expect(typo.isPinned)

        let exact = try #require(FileNameMatch.score(query: ["psm", "ii", "cheat", "sheat"], fileName: "PSM II Cheat Sheat.png"))
        let hits = [
            FileNameMatch.Hit(path: "/a/" + name, size: 1, mtime: 2, status: .indexed, hasChunks: true, score: typo),
            FileNameMatch.Hit(path: "/b/PSM II Cheat Sheat.png", size: 1, mtime: 1, status: .nameOnly, hasChunks: false, score: exact)
        ]
        #expect(FileNameMatch.ranked(hits).map(\.path) == ["/b/PSM II Cheat Sheat.png", "/a/" + name])
    }

    @Test func editDistanceStopsEarly() {
        #expect(FileNameMatch.editDistance(Array("sheat"), Array("sheet"), limit: 1) == 1)
        #expect(FileNameMatch.editDistance(Array("abcd"), Array("badc"), limit: 2) == 2)
        #expect(FileNameMatch.editDistance(Array("sheat"), Array("xxxxx"), limit: 1) == 2)
    }

    @Test func shortWordsMatchExactlyLongerOnesAsPrefix() {
        #expect(FileNameMatch.matches("ii", "ii"))
        #expect(!FileNameMatch.matches("ii", "iii"))
        #expect(FileNameMatch.matches("sheet", "sheets"))
        #expect(!FileNameMatch.matches("sheet", "cheatsheet"))
    }

    @Test func decomposedUmlautsFromNetworkDrivesMatch() throws {
        let decomposed = "Ma\u{0308}rz Bericht.png" // „März“ in zerlegter Form (NFD)
        let score = try #require(FileNameMatch.score(query: FileNameMatch.queryWords("März Bericht"), fileName: decomposed))
        #expect(score.matchesAll)
    }

    @Test func technicalFilesAreLeftOut() {
        #expect(NameOnlyFiles.isIncluded("PSM II Cheat Sheet.png"))
        #expect(NameOnlyFiles.isIncluded("Notizen.gdoc"))
        #expect(!NameOnlyFiles.isIncluded("Inter.woff2"))
        #expect(!NameOnlyFiles.isIncluded("places.sqlite"))
        #expect(!NameOnlyFiles.isIncluded("Icon\r"))
    }

    // MARK: Abgleich

    @Test func nameDiffFindsNewChangedAndRemovedFiles() {
        let existing: [String: FileRecord] = [
            "/a/same.png": FileRecord(path: "/a/same.png", size: 10, mtime: 1, status: .nameOnly, chunkCount: 0, indexedAt: 0),
            "/a/changed.png": FileRecord(path: "/a/changed.png", size: 10, mtime: 1, status: .nameOnly, chunkCount: 0, indexedAt: 0),
            "/a/gone.png": FileRecord(path: "/a/gone.png", size: 10, mtime: 1, status: .nameOnly, chunkCount: 0, indexedAt: 0),
            "/offline/kept.png": FileRecord(path: "/offline/kept.png", size: 10, mtime: 1, status: .nameOnly, chunkCount: 0, indexedAt: 0)
        ]
        let diff = ChangeDetector.nameDiff(
            otherFiles: [
                NamedFile(path: "/a/same.png", size: 10, mtime: 1),
                NamedFile(path: "/a/changed.png", size: 20, mtime: 2),
                NamedFile(path: "/a/new.png", size: 5, mtime: 3)
            ],
            existing: existing,
            unreadableRoots: [URL(fileURLWithPath: "/offline")]
        )
        #expect(diff.upserts.map(\.path) == ["/a/changed.png", "/a/new.png"])
        #expect(diff.deletedPaths == ["/a/gone.png"])
    }

    @Test func pipelineKeepsOtherFilesByNameWithoutEmbedding() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let docs = dir.url.appending(path: "Dokumente", directoryHint: .isDirectory)
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        let pipeline = IndexingPipeline(store: store, gate: PauseGate())
        // Ohne Texterkennung: Bilder sind dann nur über ihren Namen auffindbar (mit ihr siehe `ImageTextTests`).
        let configuration = ScanConfiguration(
            roots: [docs], excludedFolderNames: [], maxFileSize: 1_000_000, recognizeImageText: false
        )
        try dir.write("Inhalt über Scrum.", to: "Dokumente/Scrum.md")
        let image = try dir.write("png", to: "Dokumente/PSM II Cheat Sheet - 2017er Guide.png")
        try dir.write("font", to: "Dokumente/Inter.woff2")
        try dir.write("film", to: "Dokumente/Filme/Control.mp4")
        _ = try await store.addMediaLibrary(name: "Filme", kind: .films, rootPath: docs.appending(path: "Filme").path)
        let embedder = NameEmbedder()

        var summary = try await pipeline.run(configuration: configuration, embedder: embedder) { _ in }
        #expect(summary.added == 1)
        #expect(summary.namesChanged == 1)
        var stats = try await store.stats()
        #expect(stats.indexedFiles == 1)
        #expect(stats.nameOnlyFiles == 1)
        #expect(stats.totalFiles == 1)
        #expect(await embedder.embeddedTexts == 1)

        // Unverändert: nichts zu tun.
        summary = try await pipeline.run(configuration: configuration, embedder: embedder) { _ in }
        #expect(!summary.changedAnything)

        // Mit Tippfehler: „Sheat“ kommt in keinem Dateinamen vor, „Sheet“ wird gefunden.
        let typo = try await store.fileNameHits(query: FileNameMatch.queryWords("PSM Cheat Sheat"), filter: .none)
        #expect(typo.map { ($0.path as NSString).lastPathComponent } == [image.lastPathComponent])

        // Auffindbar über den Namen, auch mit Ordnerfilter – nicht außerhalb des Ordners.
        let words = FileNameMatch.queryWords("PSM II Cheat Sheet")
        let hits = try await store.fileNameHits(query: words, filter: .none)
        #expect(hits.map { ($0.path as NSString).lastPathComponent } == [image.lastPathComponent])
        #expect(hits.first?.status == .nameOnly)
        #expect(hits.first?.hasChunks == false)
        let elsewhere = try await store.fileNameHits(query: words, filter: ResolvedSearchFilter(folders: [dir.url.path + "/Anderswo"]))
        #expect(elsewhere.isEmpty)

        // Gelöscht: verschwindet aus dem Index, das Dokument bleibt.
        try FileManager.default.removeItem(at: image)
        summary = try await pipeline.run(configuration: configuration, embedder: embedder) { _ in }
        #expect(summary.namesChanged == 1)
        #expect(summary.deleted == 0)
        stats = try await store.stats()
        #expect(stats.nameOnlyFiles == 0)
        #expect(stats.indexedFiles == 1)
    }

    @Test func nameOnlyEntriesNeverReplaceDocuments() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        let record = FileRecord(path: "/x/Bericht.pdf", size: 1, mtime: 1, status: .indexed, chunkCount: 0, indexedAt: 0)
        try await store.save(record, chunks: [])

        try await store.saveNameOnly([NamedFile(path: "/x/Bericht.pdf", size: 9, mtime: 9)], indexedAt: 1)
        try await store.deleteNameOnly(paths: ["/x/Bericht.pdf"])
        let files = try await store.allFiles()
        #expect(files["/x/Bericht.pdf"]?.status == .indexed)
        #expect(files["/x/Bericht.pdf"]?.size == 1)
    }

    // MARK: Wertung

    private func result(_ path: String, unsearched: FileStatus? = nil) -> DocumentResult {
        DocumentResult(
            path: path, best: SearchPassage(id: Int64(abs(path.hashValue % 100_000)), location: nil, text: "", score: 0.5),
            more: [], unsearchedContent: unsearched
        )
    }

    private func hit(_ path: String, query: String, size: Int64 = 1, status: FileStatus = .nameOnly) -> FileNameMatch.Hit {
        let score = FileNameMatch.score(
            query: FileNameMatch.queryWords(query), fileName: (path as NSString).lastPathComponent
        )!
        return FileNameMatch.Hit(path: path, size: size, mtime: 0, status: status, hasChunks: status == .indexed, score: score)
    }

    @Test func withoutNameHitsTheOrderStaysTheSame() {
        let results = [result("/d/b.pdf"), result("/d/a.pdf"), result("/d/c.pdf")]
        let merged = SearchService.mergeFileNames(
            results: results, fusedScores: ["/d/b.pdf": 0.03, "/d/a.pdf": 0.02, "/d/c.pdf": 0.01],
            hits: [], fusionConstant: 60, maxDocuments: 20
        )
        #expect(merged.map(\.path) == ["/d/b.pdf", "/d/a.pdf", "/d/c.pdf"])
    }

    @Test func clearNameSearchPinsTheFileAndMergesCopies() {
        let query = "PSM II Cheat Sheet"
        let name = "PSM II Cheat Sheet - 2017er Guide.png"
        let results = [
            result("/d/Scrum Cheat Sheet.pdf"),
            result("/d/Scrum/\(name)", unsearched: .nameOnly),
            result("/drive/\(name)", unsearched: .nameOnly)
        ]
        let hits = [hit("/d/Scrum/\(name)", query: query), hit("/drive/\(name)", query: query)]
        let merged = SearchService.mergeFileNames(
            results: results, fusedScores: ["/d/Scrum Cheat Sheet.pdf": 0.033], hits: hits, fusionConstant: 60, maxDocuments: 20
        )
        #expect(merged.map(\.path) == ["/d/Scrum/\(name)", "/d/Scrum Cheat Sheet.pdf"])
        #expect(merged.first?.isNameMatch == true)
        #expect(merged.first?.otherLocations == ["/drive/\(name)"])
    }

    @Test func singleWordOnlyAddsPointsContentStaysFirst() {
        let results = [result("/d/Steuer 2024.pdf"), result("/d/Ablage.pdf"), result("/d/Rechnung.pdf")]
        let merged = SearchService.mergeFileNames(
            results: results,
            fusedScores: ["/d/Steuer 2024.pdf": 0.032, "/d/Ablage.pdf": 0.016, "/d/Rechnung.pdf": 0.012],
            hits: [hit("/d/Rechnung.pdf", query: "Rechnung", status: .indexed)], fusionConstant: 60, maxDocuments: 20
        )
        // Die Pluspunkte heben „Rechnung.pdf“ vor „Ablage.pdf“, aber nicht über den stärksten Inhaltstreffer.
        #expect(merged.map(\.path) == ["/d/Steuer 2024.pdf", "/d/Rechnung.pdf", "/d/Ablage.pdf"])
        #expect(merged.allSatisfy { !$0.isNameMatch })
    }
}
