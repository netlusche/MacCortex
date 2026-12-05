import Foundation
import Testing
@testable import MacCortex

@Suite("Mappen – aus Suche und Chat hinzufügen")
struct AddToCollectionTests {
    private func candidate(_ path: String, _ score: Float = 0.5, category: String? = nil) -> CollectionCandidate {
        CollectionCandidate(
            path: path, score: score, location: "Seite 1", passage: "Text \(path)", isKeywordMatch: false, category: category
        )
    }

    private func makeStore() throws -> (CollectionStore, TemporaryDirectory) {
        let dir = try TemporaryDirectory()
        return (try CollectionStore(url: dir.url.appending(path: "collections.sqlite")), dir)
    }

    private func item(_ path: String, in id: Int64, _ store: CollectionStore) async throws -> CollectionItem? {
        try await store.items(in: id).first { $0.path == path }
    }

    @Test func addsNewDocumentWithoutScoreAndKeepsItOnRefresh() async throws {
        let (store, dir) = try makeStore()
        defer { dir.remove() }
        let id = try await store.create(name: "T", kind: .topic, topic: "t").id

        let document = CollectionDocument(path: "/x.pdf", copies: ["/kopie/x.pdf"], location: "Seite 3", passage: "Gesehen")
        let addition = try await store.addDocument(document, category: nil, to: id)
        #expect(addition.outcome == .added)
        #expect(addition.previous == nil)

        let added = try #require(try await item("/x.pdf", in: id, store))
        #expect(added.status == .accepted)
        #expect(added.score == 0)
        #expect(added.location == "Seite 3")
        #expect(added.passage == "Gesehen")
        #expect(added.copies == ["/kopie/x.pdf"])
        #expect(added.isNew == false)
        #expect(try await store.collections().first?.acceptedCount == 1)

        // Eine Aktualisierung, die das Dokument nicht findet, lässt es in der Mappe.
        try await store.applyCandidates([candidate("/y.pdf")], to: id, markNew: true)
        #expect(try await item("/x.pdf", in: id, store)?.status == .accepted)

        // Findet sie es später doch, bekommt es einen Ähnlichkeitswert.
        try await store.applyCandidates([candidate("/x.pdf", 0.7)], to: id, markNew: true)
        #expect(try await item("/x.pdf", in: id, store)?.score == 0.7)
        #expect(try await item("/x.pdf", in: id, store)?.status == .accepted)
    }

    @Test func acceptsSuggestionsAndExcludedDocuments() async throws {
        let (store, dir) = try makeStore()
        defer { dir.remove() }
        let id = try await store.create(name: "T", kind: .topic, topic: "t").id
        try await store.applyCandidates([candidate("/s.pdf", 0.6), candidate("/r.pdf", 0.4)], to: id, markNew: true)
        try await store.setStatus(.rejected, paths: ["/r.pdf"], in: id)

        let suggestion = try await store.addDocument(CollectionDocument(path: "/s.pdf"), category: nil, to: id)
        #expect(suggestion.outcome == .accepted)
        #expect(suggestion.previous?.status == .suggested)
        let rejected = try await store.addDocument(CollectionDocument(path: "/r.pdf"), category: nil, to: id)
        #expect(rejected.outcome == .wasRejected)

        let accepted = try await store.items(in: id).filter { $0.status == .accepted }
        #expect(Set(accepted.map(\.path)) == ["/s.pdf", "/r.pdf"])
        #expect(accepted.first { $0.path == "/s.pdf" }?.score == 0.6) // Fundstelle der Suche bleibt

        let again = try await store.addDocument(CollectionDocument(path: "/s.pdf"), category: nil, to: id)
        #expect(again.outcome == .alreadyIn)
    }

    @Test func usesExistingEntryForIdenticalCopies() async throws {
        let (store, dir) = try makeStore()
        defer { dir.remove() }
        let id = try await store.create(name: "T", kind: .topic, topic: "t").id
        var found = candidate("/a/x.pdf")
        found.copies = ["/b/x.pdf"]
        try await store.applyCandidates([found], to: id, markNew: false)

        // Eine bekannte Kopie …
        let viaCopy = try await store.addDocument(CollectionDocument(path: "/b/x.pdf"), category: nil, to: id)
        #expect(viaCopy.itemPath == "/a/x.pdf")
        #expect(viaCopy.outcome == .accepted)

        // … und eine Kopie, die erst der Hash verrät (neu seit der letzten Suche).
        let viaHash = try await store.addDocument(
            CollectionDocument(path: "/c/x.pdf", copies: ["/a/x.pdf", "/b/x.pdf"]), category: nil, to: id
        )
        #expect(viaHash.itemPath == "/a/x.pdf")
        #expect(viaHash.outcome == .alreadyIn)

        let items = try await store.items(in: id)
        #expect(items.count == 1)
        #expect(items[0].copies == ["/b/x.pdf", "/c/x.pdf"])
        let memberships = try await store.memberships()
        #expect(memberships["/c/x.pdf"] == [CollectionMembership(collectionID: id, category: nil)])
    }

    @Test func setsChosenCategoryThatSurvivesRefresh() async throws {
        let (store, dir) = try makeStore()
        defer { dir.remove() }
        let id = try await store.create(name: "N", kind: .emergency, topic: EmergencyCategories.topic).id
        let haftpflicht = EmergencyCategories.custom(title: "Haftpflicht", terms: "Haftpflicht", parentKey: "insurance")
        try await store.setCategories(
            [EmergencyCategory(key: "insurance", title: "Versicherungen", symbol: "umbrella", terms: "Versicherung"), haftpflicht],
            in: id
        )

        let added = try await store.addDocument(CollectionDocument(path: "/police.pdf"), category: haftpflicht.key, to: id)
        #expect(added.outcome == .added)
        #expect(try await item("/police.pdf", in: id, store)?.category == haftpflicht.key)
        #expect(try await item("/police.pdf", in: id, store)?.categoryEdited == true)

        // Die Suche schlägt eine andere Kategorie vor – die gewählte bleibt.
        try await store.applyCandidates([candidate("/police.pdf", category: "insurance")], to: id, markNew: true)
        #expect(try await item("/police.pdf", in: id, store)?.category == haftpflicht.key)

        let moved = try await store.addDocument(CollectionDocument(path: "/police.pdf"), category: "insurance", to: id)
        #expect(moved.outcome == .recategorized)
        #expect(try await item("/police.pdf", in: id, store)?.category == "insurance")
        let same = try await store.addDocument(CollectionDocument(path: "/police.pdf"), category: "insurance", to: id)
        #expect(same.outcome == .alreadyIn)
    }

    @Test func undoRestoresPreviousState() async throws {
        let (store, dir) = try makeStore()
        defer { dir.remove() }
        let id = try await store.create(name: "N", kind: .emergency, topic: EmergencyCategories.topic).id
        try await store.setCategories([
            EmergencyCategory(key: "insurance", title: "Versicherungen", symbol: "umbrella", terms: "Versicherung"),
            EmergencyCategory(key: "taxes", title: "Steuern", symbol: "doc", terms: "Steuer")
        ], in: id)
        try await store.applyCandidates([candidate("/s.pdf", category: "taxes")], to: id, markNew: true)

        // Neuer Eintrag: Rückgängig entfernt ihn.
        let new = try await store.addDocument(CollectionDocument(path: "/n.pdf"), category: "insurance", to: id)
        try await store.undo(new)
        #expect(try await item("/n.pdf", in: id, store) == nil)

        // Vorschlag: Rückgängig stellt Status, „neu“ und vorgeschlagene Kategorie wieder her.
        let accepted = try await store.addDocument(CollectionDocument(path: "/s.pdf"), category: "insurance", to: id)
        #expect(try await item("/s.pdf", in: id, store)?.category == "insurance")
        try await store.undo(accepted)
        let restored = try #require(try await item("/s.pdf", in: id, store))
        #expect(restored.status == .suggested)
        #expect(restored.isNew == true)
        #expect(restored.category == "taxes")
        #expect(restored.categoryEdited == false)
    }
}

@Suite("Index – identische Kopien")
struct IdenticalCopiesTests {
    @Test func findsFilesWithSameHash() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        for (path, hash) in [("/a/x.pdf", "H"), ("/b/x.pdf", "H"), ("/c/y.pdf", "Y"), ("/d/z.pdf", nil)] as [(String, String?)] {
            try await store.save(
                FileRecord(path: path, size: 1, mtime: 1, hash: hash, status: .indexed, error: nil, chunkCount: 0, indexedAt: 0),
                chunks: []
            )
        }
        #expect(try await store.identicalCopies(of: "/a/x.pdf") == ["/b/x.pdf"])
        #expect(try await store.identicalCopies(of: "/c/y.pdf").isEmpty)
        #expect(try await store.identicalCopies(of: "/d/z.pdf").isEmpty)
        #expect(try await store.identicalCopies(of: "/fehlt.pdf").isEmpty)
    }
}
