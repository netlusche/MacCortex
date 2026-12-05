import Foundation
import Testing
@testable import MacCortex

@Suite("Mappen – Suchbereich")
struct SearchScopeTests {
    @Test func restrictedIndexOnlyReturnsAllowedChunks() {
        let index = VectorIndex(EmbeddingMatrix(chunkIDs: [1, 2, 3], dimensions: 2, values: [1, 0, 0.9, 0.1, 0, 1]))
        let restricted = index.restricted(to: [2, 3])
        #expect(restricted.isRestricted)
        #expect(restricted.search([1, 0], limit: 3).map(\.chunkID) == [2, 3])
        #expect(restricted.similarity(of: [1, 2], to: [1, 0]).keys.sorted() == [2])
        #expect(index.search([1, 0], limit: 1).map(\.chunkID) == [1])  // Original unverändert

        #expect(restricted.restricted(to: [1, 3]).search([1, 0], limit: 3).map(\.chunkID) == [3])  // Schnittmenge
        #expect(index.restricted(to: []).isEmpty)
        #expect(index.restricted(to: [99]).isEmpty)
    }

    @Test func removesDuplicateAndNestedFolders() {
        #expect(CollectionFolders.withoutNested(["/a/b/", "/a", "/c", "/a/b", "/ab"]) == ["/a", "/c", "/ab"])
        #expect(CollectionFolders.isInside("/a/b/x.pdf", ["/a"]))
        #expect(!CollectionFolders.isInside("/ab/x.pdf", ["/a"]))
    }

    @Test func onlyFoldersInsideTheIndexAreSelectable() {
        let roots = ["/Users/t/Documents", "/Users/t/Library/Mobile Documents/com~apple~CloudDocs"]
        #expect(SearchScopeSection.isIndexed("/Users/t/Documents", roots: roots))
        #expect(SearchScopeSection.isIndexed("/Users/t/Documents/Finanzen/", roots: roots))
        #expect(!SearchScopeSection.isIndexed("/Users/t/Downloads", roots: roots))
        #expect(!SearchScopeSection.isIndexed("/Users/t/DocumentsAlt", roots: roots))
        // Übergeordnete Ordner, die eingelesene Ordner enthalten, sind wählbar.
        #expect(SearchScopeSection.isIndexed("/Users/t", roots: roots))
        #expect(SearchScopeSection.isIndexed("/Users/t/Library/Mobile Documents/", roots: roots))
        #expect(!SearchScopeSection.isIndexed("/Users/t/Library/Mobile", roots: roots))
        #expect(!SearchScopeSection.isIndexed("/Users/other", roots: roots))
    }

    // MARK: Index und Suche

    private func makeStore(_ dir: TemporaryDirectory) async throws -> IndexStore {
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        try await store.prepareKeywordIndex()
        func save(_ path: String, _ text: String, _ embedding: [Float]) async throws {
            try await store.save(
                FileRecord(path: path, size: 1, mtime: 1, hash: path, status: .indexed, error: nil, chunkCount: 0, indexedAt: 0),
                chunks: [StoredChunk(ordinal: 0, location: nil, text: text, embedding: embedding)]
            )
        }
        try await save("/Users/t/Finanzen/Versicherungen/police.pdf", "Versicherungsschein Hausrat", [1, 0])
        try await save("/Users/t/Finanzen/bescheid.pdf", "Steuerbescheid Finanzamt", [0, 1])
        try await save("/Users/t/Archiv/alte-police.pdf", "Versicherungsschein Haftpflicht", [1, 0])
        return store
    }

    @Test func keywordSearchAndChunkIDsRespectFolders() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try await makeStore(dir)
        #expect(try await store.keywordSearch(#""versicherungsschein""#, limit: 10).count == 2)
        #expect(try await store.keywordSearch(#""versicherungsschein""#, limit: 10, folders: ["/Users/t/Finanzen"]).count == 1)
        #expect(try await store.keywordSearch(#""versicherungsschein""#, limit: 10, folders: ["/Users/t/Fin"]).isEmpty)
        #expect(try await store.chunkIDs(inFolders: ["/Users/t/Finanzen"]).count == 2)
        #expect(try await store.chunkIDs(inFolders: []).isEmpty)
    }

    @Test func topicSearchStaysInsideSearchFolders() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try await makeStore(dir)
        let index = VectorIndex(try await store.loadEmbeddings())

        var finder = CollectionFinder(store: store, embedder: AxisEmbedder())
        #expect(Set(try await finder.find(topic: "Versicherungsschein", in: index).map(\.path)) == [
            "/Users/t/Finanzen/Versicherungen/police.pdf", "/Users/t/Archiv/alte-police.pdf",
        ])
        finder.folders = ["/Users/t/Finanzen"]
        #expect(try await finder.find(topic: "Versicherungsschein", in: index).map(\.path) == [
            "/Users/t/Finanzen/Versicherungen/police.pdf",
        ])
    }

    @Test func emergencyNameMatchesStayInsideSearchFolders() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try await makeStore(dir)
        let index = VectorIndex(try await store.loadEmbeddings())
        var finder = EmergencyFinder(store: store, embedder: AxisEmbedder())
        finder.home = "/Users/t"
        finder.folders = ["/Users/t/Archiv"]
        let found = try await finder.find(
            categories: EmergencyCategories.defaults.filter { $0.key == "insurance" || $0.key == "taxes" }, in: index
        )
        #expect(found.map(\.path) == ["/Users/t/Archiv/alte-police.pdf"])
    }

    // MARK: Suchbereich je Kategorie

    @Test func categoryScopeReplacesInheritedScope() {
        var categories = EmergencyCategories.defaults
        let mappe = ["/Users/t/Finanzen"]
        let liability = categories.category("insurance-liability")!
        #expect(categories.effectiveSearchFolders(of: liability, collection: mappe) == mappe)         // wie Mappe

        categories[0].searchFolders = ["/Users/t/Versicherungen"]                                        // Hauptkategorie
        #expect(categories.effectiveSearchFolders(of: categories.category("insurance-liability")!, collection: mappe)
                == ["/Users/t/Versicherungen"])                                                          // wie Hauptkategorie
        var own = categories.category("insurance-liability")!
        own.searchFolders = ["/Users/t/Archiv"]
        #expect(categories.effectiveSearchFolders(of: own, collection: mappe) == ["/Users/t/Archiv"])  // eigener ersetzt
        #expect(categories.effectiveSearchFolders(of: categories.category("taxes")!, collection: []) == [])
    }

    @Test func changedCategoryScopeTriggersSearch() {
        let old = EmergencyCategories.defaults
        var new = old
        new[2].searchFolders = ["/Users/t/Archiv"]
        #expect(CollectionsController.needsSearch(old: old, new: new))
        #expect(!CollectionsController.needsSearch(old: new, new: new))
    }

    @Test func nameMatchesRespectCategoryScopes() {
        let categories = EmergencyCategories.defaults.filter { $0.key == "insurance" || $0.key == "taxes" }
        let matches = EmergencyFinder.nameMatches(
            files: [("/Users/t/Archiv/Versicherungen/a.pdf", 1), ("/Users/t/Finanzen/Versicherungen/b.pdf", 2)],
            categories: categories, home: "/Users/t", scopes: ["insurance": ["/Users/t/Finanzen"], "taxes": []]
        )
        #expect(matches.map(\.path) == ["/Users/t/Finanzen/Versicherungen/b.pdf"])
    }

    @Test func eachCategorySearchesItsOwnScope() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try await makeStore(dir)
        let index = VectorIndex(try await store.loadEmbeddings())
        var finder = EmergencyFinder(store: store, embedder: AxisEmbedder())
        finder.home = "/Users/elsewhere"     // keine Namens-Treffer
        finder.folders = ["/Users/t/Finanzen"] // Mappe
        var categories = EmergencyCategories.defaults.filter { $0.key == "insurance" || $0.key == "taxes" }
        categories[0].searchFolders = ["/Users/t/Archiv"]  // Versicherungen sucht nur im Archiv

        let found = try await finder.find(categories: categories, in: index)
        let byPath = Dictionary(uniqueKeysWithValues: found.map { ($0.path, $0.category) })
        #expect(byPath["/Users/t/Archiv/alte-police.pdf"] == "insurance")
        #expect(byPath["/Users/t/Finanzen/bescheid.pdf"] == "taxes")
        // Liegt außerhalb des Bereichs von „Versicherungen“ – darf höchstens über „Steuern“ (Finanzen) kommen.
        #expect(byPath["/Users/t/Finanzen/Versicherungen/police.pdf"] != "insurance")
    }

    @Test func storesCategoryScopes() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "N", kind: .emergency, topic: "t").id
        var categories = EmergencyCategories.defaults
        categories[1].searchFolders = ["/Users/t/Archiv", "/Users/t/Archiv/2020"]
        try await store.setCategories(categories, in: id)
        let loaded = try await store.categories(in: id)
        #expect(loaded[1].searchFolders == ["/Users/t/Archiv"])
        #expect(loaded[0].searchFolders.isEmpty)
    }

    // MARK: Speicher

    @Test func storesSearchFoldersPerCollection() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "N", kind: .topic, topic: "t").id
        #expect(try await store.searchFolders(in: id).isEmpty)

        try await store.setSearchFolders(["/Users/t/Finanzen", "/Users/t/Finanzen/Versicherungen", "/Users/t/Archiv/"], in: id)
        #expect(try await store.searchFolders(in: id) == ["/Users/t/Finanzen", "/Users/t/Archiv"])

        try await store.setSearchFolders([], in: id)
        #expect(try await store.searchFolders(in: id).isEmpty)

        try await store.setSearchFolders(["/Users/t/Archiv"], in: id)
        try await store.delete(id: id)
        #expect(try await store.searchFolders(in: id).isEmpty)
    }
}

/// Versicherung und Steuer auf eigenen Achsen – ohne Ollama.
private struct AxisEmbedder: TextEmbedder {
    let modelName = "axis"
    func embed(_ texts: [String]) async throws -> [[Float]] {
        texts.map { $0.lowercased().contains("steuer") ? [0, 1] : [1, 0] }
    }
}

@Suite("Ordnerauswahl bearbeiten")
struct FolderSelectionEditingTests {
    @Test func addsFoldersAndReportsCoveredOnes() {
        let result = CollectionFolders.adding(["/r/b", "/r/a/x", "/r/c/"], to: ["/r/a", "/r/b"])
        #expect(result.folders == ["/r/a", "/r/b", "/r/c"])
        #expect(result.covered.map(\.folder) == ["/r/b", "/r/a/x"])
        #expect(result.covered.map(\.by) == ["/r/b", "/r/a"])
        // Ein übergeordneter Ordner ersetzt seine Unterordner.
        #expect(CollectionFolders.adding(["/r"], to: ["/r/a", "/r/b"]).folders == ["/r"])
        #expect(CollectionFolders.adding(["/r"], to: ["/r/a", "/r/b"]).covered.isEmpty)
    }

    @Test func removesFolders() {
        #expect(CollectionFolders.removing("/r/a/", from: ["/r/a", "/r/b"]) == ["/r/b"])
        #expect(CollectionFolders.removing("/r/a", from: ["/r/a"]).isEmpty)
    }

    @Test func distinguishesEqualNames() {
        let names = CollectionFolders.distinctNames(["/r/2023/Versicherungen", "/r/2024/Versicherungen", "/r/Steuer"])
        #expect(names["/r/2023/Versicherungen"] == "Versicherungen (2023)")
        #expect(names["/r/2024/Versicherungen"] == "Versicherungen (2024)")
        #expect(names["/r/Steuer"] == "Steuer")
    }

    @Test func noticeNamesRejectedAndCoveredFolders() {
        #expect(ScopeFolders.selectionNotice(rejected: [], covered: []) == nil)
        let notice = ScopeFolders.selectionNotice(rejected: [], covered: [("/r/a/x", "/r/a")]) ?? ""
        #expect(notice.contains("x") && notice.contains("a"))
    }
}
