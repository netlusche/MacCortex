import Foundation
import Testing
@testable import MacCortex

@Suite("Notfallmappe – Kategorien und Namen")
struct EmergencyCategoryTests {
    private let home = "/Users/test"

    private func keywords(_ key: String) -> [String] {
        EmergencyCategories.keywords(for: EmergencyCategories.defaults.first { $0.key == key }!)
    }

    @Test func defaultsHaveUniqueKeysTermsAndFolderKeywords() {
        let keys = EmergencyCategories.defaults.map(\.key)
        #expect(Set(keys).count == keys.count)
        for category in EmergencyCategories.defaults {
            #expect(!category.terms.isEmpty)
            #expect(EmergencyCategories.folderKeywords[category.key]?.isEmpty == false)
            #expect(category.isBuiltIn)
        }
    }

    @Test func matchesFolderNamesIncludingCompounds() {
        #expect(EmergencyCategories.matchingName(in: "\(home)/Documents/Versicherungen/Police.pdf", keywords: keywords("insurance"), home: home) == "Versicherungen")
        #expect(EmergencyCategories.matchingName(in: "\(home)/Documents/Hausratversicherung 2024/a.pdf", keywords: keywords("insurance"), home: home) == "Hausratversicherung 2024")
        #expect(EmergencyCategories.matchingName(in: "\(home)/Documents/Finanzen/Lohnsteuer/a.pdf", keywords: keywords("taxes"), home: home) == "Lohnsteuer")
        #expect(EmergencyCategories.matchingName(in: "\(home)/Notizen/04-hybride-steuerung.md", keywords: keywords("taxes"), home: home) == nil)
    }

    @Test func wholeWordKeywordsDoNotMatchInsideOtherWords() {
        #expect(EmergencyCategories.matchingName(in: "\(home)/Documents/Datenbank/a.pdf", keywords: keywords("bank"), home: home) == nil)
        #expect(EmergencyCategories.matchingName(in: "\(home)/Documents/Banken/a.pdf", keywords: keywords("bank"), home: home) == "Banken")
        #expect(EmergencyCategories.matchingName(in: "\(home)/Documents/Automation/a.pdf", keywords: keywords("vehicles"), home: home) == nil)
        #expect(EmergencyCategories.matchingName(in: "\(home)/Documents/Auto/a.pdf", keywords: keywords("vehicles"), home: home) == "Auto")
    }

    @Test func prefersNearestFolderThenFileNameAndIgnoresPathAboveHome() {
        let path = "\(home)/Steuer/Versicherung/a.pdf"
        #expect(EmergencyCategories.matchingName(in: path, keywords: ["steuer", "versicherung"], home: home) == "Versicherung")
        #expect(EmergencyCategories.matchingName(in: "\(home)/Documents/Haftpflichtversicherung.pdf", keywords: keywords("insurance"), home: home) == "Haftpflichtversicherung.pdf")
        #expect(EmergencyCategories.matchingName(in: "/Users/versicherung/a.pdf", keywords: keywords("insurance"), home: home) == nil)
    }

    @Test func matchesDecomposedUmlauts() {
        let decomposed = "Verträge".decomposedStringWithCanonicalMapping
        #expect(EmergencyCategories.matchingName(in: "\(home)/\(decomposed)/a.pdf", keywords: keywords("contracts"), home: home) == decomposed)
    }

    @Test func customCategoriesUseSingleWordTerms() {
        let custom = EmergencyCategories.custom(title: "Haustiere", terms: "Tierarzt, Impfausweis Hund, Hund")
        #expect(EmergencyCategories.keywords(for: custom) == ["tierarzt", "=hund"])
        #expect(EmergencyCategories.matches("Hunde", keywords: ["=hund"]))
        #expect(!EmergencyCategories.matches("Hundert Sachen", keywords: ["=hund"]))
        #expect(!custom.isBuiltIn)
        #expect(custom.key.hasPrefix("custom-"))
    }

    @Test func detectsWhenSearchIsNeeded() {
        let old = Array(EmergencyCategories.defaults.topLevel.prefix(3))
        #expect(!CollectionsController.needsSearch(old: old, new: old))

        var notApplicable = old
        notApplicable[1].isApplicable = false
        #expect(!CollectionsController.needsSearch(old: old, new: notApplicable)) // nur ausblenden
        #expect(CollectionsController.needsSearch(old: notApplicable, new: old))  // wieder zutreffend

        var changedTerms = old
        changedTerms[0].terms += ", Rechtsschutz"
        #expect(CollectionsController.needsSearch(old: old, new: changedTerms))
        #expect(!CollectionsController.needsSearch(old: old, new: Array(old.prefix(2)))) // entfernt
        #expect(CollectionsController.needsSearch(old: old, new: old + [EmergencyCategories.custom(title: "X", terms: "Y")]))
    }
}

@Suite("Notfallmappe – Zuordnung")
struct EmergencyAssignmentTests {
    private func candidate(_ path: String, _ score: Float, copies: [String] = []) -> CollectionCandidate {
        CollectionCandidate(path: path, score: score, location: nil, passage: "Text", isKeywordMatch: false, copies: copies)
    }

    @Test func assignsEachDocumentToCategoryWithBestScore() {
        let merged = EmergencyFinder.assign(
            results: [
                ("insurance", [candidate("/kfz.pdf", 0.55), candidate("/hausrat.pdf", 0.7)]),
                ("vehicles", [candidate("/kfz.pdf", 0.65)]),
            ],
            nameMatches: [], hashes: [:], nameMatchesPerCategory: 10
        )
        let categories = Dictionary(uniqueKeysWithValues: merged.map { ($0.path, $0.category) })
        #expect(merged.count == 2)
        #expect(categories["/kfz.pdf"] == "vehicles")
        #expect(categories["/hausrat.pdf"] == "insurance")
    }

    @Test func mergesIdenticalFilesAcrossCategories() {
        let merged = EmergencyFinder.assign(
            results: [
                ("taxes", [candidate("/a/bescheid.pdf", 0.6)]),
                ("bank", [candidate("/b/bescheid.pdf", 0.5)]),
            ],
            nameMatches: [EmergencyFinder.NameMatch(category: "taxes", path: "/c/bescheid.pdf", name: "Steuer", mtime: 1)],
            hashes: ["/a/bescheid.pdf": "H", "/b/bescheid.pdf": "H", "/c/bescheid.pdf": "H"],
            nameMatchesPerCategory: 10
        )
        #expect(merged.count == 1)
        #expect(merged[0].path == "/a/bescheid.pdf")
        #expect(merged[0].category == "taxes")
        #expect(Set(merged[0].copies) == ["/b/bescheid.pdf", "/c/bescheid.pdf"])
        #expect(merged[0].folderMatch == nil)
    }

    @Test func addsNameMatchesOnlyForUnfoundFilesAndCapsThem() {
        let matches = (1...4).map {
            EmergencyFinder.NameMatch(category: "insurance", path: "/Versicherungen/\($0).pdf", name: "Versicherungen", mtime: Double(10 - $0))
        }
        let merged = EmergencyFinder.assign(
            results: [("insurance", [candidate("/Versicherungen/1.pdf", 0.6)])],
            nameMatches: matches, hashes: [:], nameMatchesPerCategory: 2
        )
        #expect(merged.map(\.path) == ["/Versicherungen/1.pdf", "/Versicherungen/2.pdf", "/Versicherungen/3.pdf"])
        #expect(merged[0].folderMatch == nil) // inhaltlich gefunden
        #expect(merged[1].folderMatch == "Versicherungen")
        #expect(merged[1].score == 0)
        #expect(merged[1].category == "insurance")
    }

    @Test func nameMatchesTakeFirstCategoryAndNewestFirst() {
        let categories = EmergencyCategories.defaults
        let matches = EmergencyFinder.nameMatches(
            files: [
                ("/Users/t/Versicherungen/alt.pdf", 1),
                ("/Users/t/Versicherungen/neu.pdf", 5),
                ("/Users/t/Rezepte/kuchen.pdf", 9),
                ("/Users/t/Auto/Kfz-Versicherung.pdf", 3),
            ],
            categories: categories, home: "/Users/t"
        )
        #expect(matches.map(\.path) == ["/Users/t/Versicherungen/neu.pdf", "/Users/t/Auto/Kfz-Versicherung.pdf", "/Users/t/Versicherungen/alt.pdf"])
        // Zwischen Kategorien gewinnt die Reihenfolge: „Kfz-Versicherung.pdf“ im Ordner „Auto“ zählt zu den Versicherungen.
        #expect(matches[1].category == "insurance")
        #expect(matches[0].category == "insurance")
    }

    @Test func findsByCategoryEndToEnd() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        try await store.prepareKeywordIndex()
        func save(_ path: String, _ text: String, _ embedding: [Float]) async throws {
            try await store.save(
                FileRecord(path: path, size: 1, mtime: 1, hash: path, status: .indexed, error: nil, chunkCount: 0, indexedAt: 0),
                chunks: [StoredChunk(ordinal: 0, location: nil, text: text, embedding: embedding)]
            )
        }
        try await save("/Users/t/Docs/police.pdf", "Ihr Versicherungsschein für die Hausrat", [1, 0, 0])
        try await save("/Users/t/Docs/bescheid.pdf", "Einkommensteuerbescheid vom Finanzamt", [0, 1, 0])
        try await save("/Users/t/Docs/Rezept.txt", "Apfelkuchen mit Zimt", [0, 0, 1])
        try await save("/Users/t/Fahrzeuge/scan.pdf", "Scan", [0, 0, 1])
        let index = VectorIndex(try await store.loadEmbeddings())

        var finder = EmergencyFinder(store: store, embedder: CategoryEmbedder())
        finder.home = "/Users/t"
        let categories = EmergencyCategories.defaults.filter { ["insurance", "taxes", "vehicles"].contains($0.key) }
        let found = try await finder.find(categories: categories, in: index)
        let byPath = Dictionary(uniqueKeysWithValues: found.map { ($0.path, $0) })
        #expect(byPath["/Users/t/Docs/police.pdf"]?.category == "insurance")
        #expect(byPath["/Users/t/Docs/bescheid.pdf"]?.category == "taxes")
        #expect(byPath["/Users/t/Docs/Rezept.txt"] == nil)
        #expect(byPath["/Users/t/Fahrzeuge/scan.pdf"]?.folderMatch == "Fahrzeuge")
        #expect(byPath["/Users/t/Fahrzeuge/scan.pdf"]?.category == "vehicles")
    }
}

/// Versicherung und Steuer auf eigenen Achsen, alles andere dazwischen – ohne Ollama.
private struct CategoryEmbedder: TextEmbedder {
    let modelName = "category"
    func embed(_ texts: [String]) async throws -> [[Float]] {
        texts.map { text in
            let lower = text.lowercased()
            if lower.contains("versicherung") && !lower.contains("kfz") { return [1, 0.05, 0] }
            if lower.contains("steuer") && !lower.contains("kfz") { return [0.05, 1, 0] }
            return [0.5, 0.5, 0.1]
        }
    }
}

@Suite("Notfallmappe – Speicher")
struct EmergencyStoreTests {
    private func candidate(_ path: String, _ score: Float = 0.5, category: String?) -> CollectionCandidate {
        CollectionCandidate(path: path, score: score, location: nil, passage: "Text", isKeywordMatch: false, category: category)
    }

    @Test func storesCategoriesInOrder() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "Notfallmappe", kind: .emergency, topic: EmergencyCategories.topic).id
        var categories = Array(EmergencyCategories.defaults.topLevel.prefix(3))
        categories[2].isApplicable = false
        categories.append(EmergencyCategories.custom(title: "Haustiere", terms: "Tierarzt"))
        try await store.setCategories(categories, in: id)

        #expect(try await store.categories(in: id) == categories)
        #expect(try await store.collection(id: id)?.kind == .emergency)
    }

    @Test func keepsUserChosenCategoryOnRefresh() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "N", kind: .emergency, topic: "t").id
        try await store.setCategories(Array(EmergencyCategories.defaults.topLevel.prefix(3)), in: id)

        try await store.applyCandidates([candidate("/a.pdf", category: "insurance"), candidate("/b.pdf", category: "insurance")], to: id, markNew: false)
        try await store.setCategory("taxes", paths: ["/a.pdf"], in: id)
        try await store.applyCandidates([candidate("/a.pdf", category: "insurance"), candidate("/b.pdf", category: "property")], to: id, markNew: true)

        let items = Dictionary(uniqueKeysWithValues: try await store.items(in: id).map { ($0.path, $0) })
        #expect(items["/a.pdf"]?.category == "taxes")       // vom Nutzer gewählt – bleibt
        #expect(items["/a.pdf"]?.categoryEdited == true)
        #expect(items["/b.pdf"]?.category == "property")    // folgt dem Suchergebnis
    }

    @Test func removedCategoryLeavesDocumentsUncategorized() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "N", kind: .emergency, topic: "t").id
        let custom = EmergencyCategories.custom(title: "Haustiere", terms: "Tierarzt")
        try await store.setCategories([EmergencyCategories.defaults[0], custom], in: id)
        try await store.applyCandidates([candidate("/tier.pdf", category: custom.key)], to: id, markNew: false)

        try await store.setCategories([EmergencyCategories.defaults[0]], in: id)
        #expect(try await store.items(in: id).first?.category == nil)
    }

    @Test func hidesSuggestionsOfNotApplicableCategoriesInCounts() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "N", kind: .emergency, topic: "t").id
        var categories = Array(EmergencyCategories.defaults.topLevel.prefix(2))
        try await store.setCategories(categories, in: id)
        try await store.applyCandidates(
            [candidate("/a.pdf", category: "insurance"), candidate("/b.pdf", category: "property"), candidate("/c.pdf", category: "property")],
            to: id, markNew: false
        )
        try await store.setStatus(.accepted, paths: ["/c.pdf"], in: id)

        categories[1].isApplicable = false
        try await store.setCategories(categories, in: id)
        let summary = try await store.collections().first
        #expect(summary?.suggestedCount == 1)  // /b.pdf ausgeblendet
        #expect(summary?.acceptedCount == 1)   // aufgenommene bleiben
    }

    @Test func storesNameMatches() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "N", kind: .emergency, topic: "t").id
        var match = candidate("/Versicherungen/x.pdf", 0, category: "insurance")
        match.folderMatch = "Versicherungen"
        try await store.applyCandidates([match], to: id, markNew: false)
        #expect(try await store.items(in: id).first?.folderMatch == "Versicherungen")

        // Später inhaltlich gefunden: kein Namens-Treffer mehr.
        try await store.applyCandidates([candidate("/Versicherungen/x.pdf", 0.6, category: "insurance")], to: id, markNew: true)
        #expect(try await store.items(in: id).first?.folderMatch == nil)
    }
}
