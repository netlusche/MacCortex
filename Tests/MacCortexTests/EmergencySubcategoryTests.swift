import Foundation
import Testing
@testable import MacCortex

@Suite("Notfallmappe – Unterkategorien")
struct EmergencySubcategoryTests {
    private var defaults: [EmergencyCategory] { EmergencyCategories.defaults }

    @Test func defaultsKeepSubcategoriesDirectlyBehindTheirParent() {
        #expect(EmergencyCategories.ordered(defaults) == defaults)
        let insurance = defaults.children(of: "insurance")
        #expect(insurance.count == 6)
        #expect(insurance.allSatisfy { $0.isBuiltIn })
        #expect(defaults.topLevel.count == 10)
        #expect(defaults.family(of: "insurance").count == 7)
        #expect(defaults.family(of: "taxes") == ["taxes"])
    }

    @Test func ordersTreeAndPromotesOrphans() {
        let parent = EmergencyCategories.custom(title: "Haustiere", terms: "Tierarzt")
        let child = EmergencyCategories.custom(title: "Hund", terms: "Hundehaftpflicht", parentKey: parent.key)
        let orphan = EmergencyCategories.custom(title: "Waise", terms: "x", parentKey: "gibt-es-nicht")
        let ordered = EmergencyCategories.ordered([child, defaults[0], orphan, parent])
        #expect(ordered.map(\.key) == [defaults[0].key, orphan.key, parent.key, child.key])
        #expect(ordered[1].parentKey == nil)
    }

    @Test func activeOnlyIfParentApplies() {
        var categories = defaults
        let liability = categories.category("insurance-liability")!
        #expect(categories.isActive(liability))
        categories[0].isApplicable = false   // Versicherungen
        #expect(!categories.isActive(liability))
        #expect(categories.pathTitle(of: "insurance-liability") == "Versicherungen › Haftpflicht")
        #expect(categories.pathTitle(of: "taxes") == "Steuern")
        #expect(categories.topLevelKey(of: "insurance-home") == "insurance")
    }

    @Test func addsSuggestedSubcategoriesToExistingCollections() {
        // Mappe von vor den Unterkategorien: alte Suchbegriffe, keine Unterkategorien.
        var old = defaults.topLevel
        old[0].terms = EmergencyCategories.termsBeforeSubcategories["insurance"]!
        let updated = EmergencyCategories.addingDefaultSubcategories(of: "insurance", to: old)
        #expect(updated.map(\.key) == defaults.map(\.key))
        #expect(updated[0].terms == defaults[0].terms)  // alte Vorgabe ersetzt

        // Eigene Begriffe bleiben, vorhandene Unterkategorien werden nicht verdoppelt.
        var custom = old
        custom[0].terms = "Meine Begriffe"
        let partial = EmergencyCategories.addingDefaultSubcategories(of: "insurance", to: custom)
        #expect(partial[0].terms == "Meine Begriffe")
        #expect(EmergencyCategories.addingDefaultSubcategories(of: "insurance", to: partial) == partial)
        #expect(EmergencyCategories.missingSubcategories(of: partial[0], in: partial).isEmpty)
    }

    @Test func nameMatchesPreferSubcategories() {
        let matches = EmergencyFinder.nameMatches(
            files: [
                ("/Users/t/Versicherungen/Hausrat/police.pdf", 3),
                ("/Users/t/Versicherungen/Allianz.pdf", 2),
                ("/Users/t/Documents/Haftpflichtversicherung.pdf", 1),
            ],
            categories: defaults, home: "/Users/t"
        )
        let byPath = Dictionary(uniqueKeysWithValues: matches.map { ($0.path, $0.category) })
        #expect(byPath["/Users/t/Versicherungen/Hausrat/police.pdf"] == "insurance-home")
        #expect(byPath["/Users/t/Versicherungen/Allianz.pdf"] == "insurance")
        #expect(byPath["/Users/t/Documents/Haftpflichtversicherung.pdf"] == "insurance-liability")
    }

    @Test func subcategoryWinsWhenScoreIsClose() {
        func found(_ path: String, _ score: Float) -> CollectionCandidate {
            CollectionCandidate(path: path, score: score, location: nil, passage: "", isKeywordMatch: false)
        }
        let assigned = EmergencyFinder.assign(
            results: [
                ("insurance", [found("/phv.pdf", 0.68), found("/schein.pdf", 0.70), found("/kfz.pdf", 0.60)]),
                ("insurance-liability", [found("/phv.pdf", 0.65), found("/schein.pdf", 0.50)]),
                ("vehicles", [found("/kfz.pdf", 0.58)]),
            ],
            nameMatches: [], hashes: [:], nameMatchesPerCategory: 0,
            parents: ["insurance-liability": "insurance"]
        )
        let byPath = Dictionary(uniqueKeysWithValues: assigned.map { ($0.path, $0.category) })
        #expect(byPath["/phv.pdf"] == "insurance-liability")  // knapp schlechter → Unterkategorie
        #expect(byPath["/schein.pdf"] == "insurance")          // deutlich schlechter → Allgemein
        #expect(byPath["/kfz.pdf"] == "insurance")             // gilt nicht gegenüber anderen Hauptkategorien
    }

    @Test func searchIsNeededForNewOrReactivatedSubcategories() {
        let old = defaults
        let custom = EmergencyCategories.custom(title: "E-Bike", terms: "E-Bike-Versicherung", parentKey: "insurance")
        #expect(CollectionsController.needsSearch(old: old, new: EmergencyCategories.ordered(old + [custom])))

        var parentOff = old
        parentOff[0].isApplicable = false
        #expect(!CollectionsController.needsSearch(old: old, new: parentOff))
        #expect(CollectionsController.needsSearch(old: parentOff, new: old))  // Unterkategorien wieder aktiv
    }

    // MARK: Speicher

    private func candidate(_ path: String, category: String?) -> CollectionCandidate {
        CollectionCandidate(path: path, score: 0.5, location: nil, passage: "Text", isKeywordMatch: false, category: category)
    }

    @Test func storesParentKeysAndMovesContentOfRemovedSubcategoryUp() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "N", kind: .emergency, topic: "t").id
        let custom = EmergencyCategories.custom(title: "E-Bike", terms: "E-Bike-Versicherung", parentKey: "insurance")
        let categories = EmergencyCategories.ordered(defaults + [custom])
        try await store.setCategories(categories, in: id)
        #expect(try await store.categories(in: id) == categories)

        try await store.applyCandidates([candidate("/ebike.pdf", category: custom.key)], to: id, markNew: false)
        try await store.setStatus(.accepted, paths: ["/ebike.pdf"], in: id)
        var fields = EmergencyEntry.Fields()
        fields.provider = "Bike AG"
        _ = try await store.saveEntry(
            EmergencyEntry(category: custom.key, fields: fields, documents: ["/ebike.pdf"]), in: id
        )

        try await store.setCategories(defaults, in: id)
        #expect(try await store.items(in: id).first?.category == "insurance")
        #expect(try await store.entries(in: id).first?.category == "insurance")
    }

    @Test func hidesSuggestionsOfSubcategoriesWhenParentDoesNotApply() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "N", kind: .emergency, topic: "t").id
        var categories = defaults
        try await store.setCategories(categories, in: id)
        try await store.applyCandidates(
            [candidate("/a.pdf", category: "insurance-liability"), candidate("/b.pdf", category: "taxes")],
            to: id, markNew: false
        )
        categories[0].isApplicable = false
        try await store.setCategories(categories, in: id)
        let summary = try await store.collections().first
        #expect(summary?.suggestedCount == 1)  // nur /b.pdf
    }
}
