import Foundation
import Testing
@testable import MacCortex

@Suite("Identische Kopien")
struct CopyPreferenceTests {
    private let home = "/Users/test"
    private var local: String { home + "/Documents/Scrum/Sheet.png" }
    private var snapshot: String { home + "/Documents/Archiv/Snapshot 2026/_input/Sheet.png" }
    private var drive: String { home + "/Library/CloudStorage/GoogleDrive-x/My Drive/_input/Sheet.png" }
    private var icloud: String { home + "/Library/Mobile Documents/com~apple~CloudDocs/_input/Sheet.png" }

    @Test func classifiesLocations() {
        #expect(CopyPreference.location(of: local, home: home) == .local)
        #expect(CopyPreference.location(of: drive, home: home) == .cloud)
        #expect(CopyPreference.location(of: icloud, home: home) == .cloud)
        #expect(CopyPreference.location(of: "/Volumes/NAS/Dokumente/Sheet.png", home: home) == .volume)
        // Nur gleicher Anfang zählt nicht.
        #expect(CopyPreference.location(of: home + "/Library/CloudStorageArchiv/a.pdf", home: home) == .local)
    }

    @Test func prefersLocalThenShorterPath() {
        let order = CopyPreference.ordered([drive, snapshot, "/Volumes/NAS/Sheet.png", local, icloud], home: home)
        #expect(order == [local, snapshot, drive, icloud, "/Volumes/NAS/Sheet.png"])
    }

    private func result(_ path: String, others: [String] = [], unsearched: FileStatus? = nil) -> DocumentResult {
        DocumentResult(
            path: path, best: SearchPassage(id: Int64(path.count), location: nil, text: "Text", score: 0.6), more: [],
            unsearchedContent: unsearched, otherLocations: others
        )
    }

    @Test func collapsesCopiesAtTheBestPositionWithTheLocalCopyFirst() {
        let results = [result(drive), result("/Users/test/Documents/Anderes.pdf"), result(snapshot), result("/x/ohne-hash.txt")]
        let hashes = [drive: "h1", snapshot: "h1", "/Users/test/Documents/Anderes.pdf": "h2"]
        let copies = ["h1": [drive, snapshot, local, icloud], "h2": ["/Users/test/Documents/Anderes.pdf"]]

        let collapsed = CopyPreference.collapse(results, hashes: hashes, copies: copies, home: home)
        // An der Stelle des besten Treffers, vorne die lokale Kopie – auch wenn sie selbst kein Treffer war.
        #expect(collapsed.map(\.path) == [local, "/Users/test/Documents/Anderes.pdf", "/x/ohne-hash.txt"])
        #expect(collapsed[0].otherLocations == [snapshot, drive, icloud])
        #expect(collapsed[1].otherLocations.isEmpty)
    }

    @Test func filesWithoutContentKeepTheirCopiesButLocalComesFirst() {
        let results = [result(drive, others: [icloud, local], unsearched: .nameOnly)]
        let collapsed = CopyPreference.collapse(results, hashes: [:], copies: [:], home: home)
        #expect(collapsed.map(\.path) == [local])
        #expect(collapsed[0].otherLocations == [drive, icloud])
        #expect(collapsed[0].unsearchedContent == .nameOnly)
    }

    @Test func collectionSuggestionsPreferTheLocalCopy() {
        let candidate = CollectionCandidate(
            path: drive, score: 0.7, location: nil, passage: "", isKeywordMatch: false, copies: [local, icloud]
        )
        // Mit dem echten Benutzerordner: nur die Pfade zählen, ohne Dateizugriff.
        let realHome = NSHomeDirectory()
        let real = CollectionCandidate(
            path: realHome + "/Library/CloudStorage/G/a.pdf", score: 0.7, location: nil, passage: "", isKeywordMatch: false,
            copies: [realHome + "/Documents/a.pdf"]
        ).preferringLocalCopy()
        #expect(real.path == realHome + "/Documents/a.pdf")
        #expect(real.copies == [realHome + "/Library/CloudStorage/G/a.pdf"])
        #expect(candidate.allPaths.count == 3)
    }

    @Test func storeFindsAllCopiesByHash() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        for (path, hash) in [("/a/Sheet.png", "h1"), ("/b/Sheet.png", "h1"), ("/c/Anderes.pdf", "h2")] {
            try await store.save(
                FileRecord(path: path, size: 1, mtime: 1, hash: hash, status: .indexed, chunkCount: 0, indexedAt: 0), chunks: []
            )
        }
        let known = try await store.copies(of: ["/a/Sheet.png"])
        #expect(known.hashes == ["/a/Sheet.png": "h1"])
        #expect(known.copies == ["h1": ["/a/Sheet.png", "/b/Sheet.png"]])
    }

    @Test func chatSourcesPointToTheLocalCopyAndOlderChatsStillLoad() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        let realHome = NSHomeDirectory()
        let cloud = realHome + "/Library/CloudStorage/G/My Drive/Sheet.png"
        let mine = realHome + "/Documents/Scrum/Sheet.png"
        for path in [cloud, mine] {
            try await store.save(
                FileRecord(path: path, size: 1, mtime: 1, hash: "h1", status: .indexed, chunkCount: 0, indexedAt: 0), chunks: []
            )
        }
        let chat = ChatService(store: store, embedder: FixedTextEmbedder(), ollama: OllamaService())
        let sources = try await chat.preferringLocalCopies([
            ChatSource(number: 1, path: cloud, location: nil, text: "PSM", score: 0.6),
            ChatSource(number: 2, path: "/x/Einzeln.pdf", location: "Seite 1", text: "Andere", score: 0.5)
        ])
        #expect(sources.map(\.path) == [mine, "/x/Einzeln.pdf"])
        #expect(sources[0].otherLocations == [cloud])
        #expect(sources[1].otherLocations == nil)

        // Gespeicherte Chats von vorher kennen keine weiteren Orte.
        let old = #"{"number":1,"path":"/a.pdf","location":null,"text":"T","score":0.5}"#
        let decoded = try JSONDecoder().decode(ChatSource.self, from: Data(old.utf8))
        #expect(decoded.otherLocations == nil)
        // Zieht nur eine Kopie um, wandert ihr Ort mit.
        let moved = realHome + "/Archiv/Sheet.png"
        let remapped = sources.remapped(PathRemap(files: [cloud: moved], directoryExists: { _ in true }))
        #expect(remapped?[0].path == mine)
        #expect(remapped?[0].otherLocations == [moved])
    }
}

/// Embedder ohne Ollama – hier nicht gebraucht, nur für den Aufbau von `ChatService`.
private struct FixedTextEmbedder: TextEmbedder {
    let modelName = "fake-embed"
    func embed(_ texts: [String]) async throws -> [[Float]] { texts.map { _ in [1, 0, 0, 0] } }
}
