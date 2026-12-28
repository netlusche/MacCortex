import Foundation
import Testing
@testable import MacCortex

@Suite("Mappen – Speicher")
struct CollectionStoreTests {
    private func candidate(_ path: String, _ score: Float = 0.5) -> CollectionCandidate {
        CollectionCandidate(path: path, score: score, location: "Seite 1", passage: "Text \(path)", isKeywordMatch: false)
    }

    @Test func createsAndListsCollectionsWithCounts() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))

        let collection = try await store.create(name: "Agil", kind: .topic, topic: "Scrum, Kanban")
        try await store.applyCandidates([candidate("/a.pdf", 0.7), candidate("/b.pdf", 0.6), candidate("/c.pdf")], to: collection.id, markNew: false)
        try await store.setStatus(.accepted, paths: ["/a.pdf"], in: collection.id)

        let summaries = try await store.collections()
        #expect(summaries.count == 1)
        #expect(summaries[0].collection.name == "Agil")
        #expect(summaries[0].collection.topic == "Scrum, Kanban")
        #expect(summaries[0].collection.lastRefresh != nil)
        #expect(summaries[0].acceptedCount == 1)
        #expect(summaries[0].suggestedCount == 2)
        #expect(summaries[0].newCount == 0) // Erste Suche markiert nichts als „neu“.

        let items = try await store.items(in: collection.id)
        #expect(items.map(\.path) == ["/a.pdf", "/b.pdf", "/c.pdf"]) // nach Relevanz
    }

    @Test func refreshKeepsDecisionsDropsStaleSuggestionsAndMarksNew() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "T", kind: .topic, topic: "t").id

        try await store.applyCandidates(
            [candidate("/accepted.pdf"), candidate("/rejected.pdf"), candidate("/open.pdf"), candidate("/stale.pdf")],
            to: id, markNew: false
        )
        try await store.setStatus(.accepted, paths: ["/accepted.pdf"], in: id)
        try await store.setStatus(.rejected, paths: ["/rejected.pdf"], in: id)

        // Aktualisierung: „stale“ und „accepted“ werden nicht mehr gefunden, „rejected“ schon wieder, „neu“ kommt hinzu.
        let result = try await store.applyCandidates(
            [candidate("/rejected.pdf", 0.9), candidate("/open.pdf", 0.8), candidate("/new.pdf", 0.4)],
            to: id, markNew: true
        )
        #expect(result == CollectionRefreshResult(added: 1, removedSuggestions: 1))

        let items = Dictionary(uniqueKeysWithValues: try await store.items(in: id).map { ($0.path, $0) })
        #expect(items["/accepted.pdf"]?.status == .accepted)   // Entscheidung bleibt, auch ohne neuen Fund
        #expect(items["/rejected.pdf"]?.status == .rejected)   // taucht nicht wieder als Vorschlag auf
        #expect(items["/rejected.pdf"]?.score == 0.9)          // Fundstelle aufgefrischt
        #expect(items["/open.pdf"]?.status == .suggested)
        #expect(items["/open.pdf"]?.isNew == false)
        #expect(items["/stale.pdf"] == nil)
        #expect(items["/new.pdf"]?.isNew == true)
        #expect(try await store.collections().first?.newCount == 1)

        // Eine Entscheidung nimmt die Markierung „neu“ weg …
        try await store.setStatus(.accepted, paths: ["/new.pdf"], in: id)
        #expect(try await store.items(in: id).first { $0.path == "/new.pdf" }?.isNew == false)

        // … und die nächste Aktualisierung setzt alte Markierungen zurück.
        try await store.applyCandidates([candidate("/open.pdf"), candidate("/later.pdf")], to: id, markNew: true)
        let newPaths = try await store.items(in: id).filter(\.isNew).map(\.path)
        #expect(newPaths == ["/later.pdf"])
    }

    @Test func mergesCopiesAndKeepsStrongestDecision() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "T", kind: .topic, topic: "t").id

        // Vor der Kopien-Erkennung: drei Kopien als eigene Einträge, unterschiedlich entschieden.
        try await store.applyCandidates([candidate("/a/x.md"), candidate("/b/x.md"), candidate("/c/x.md")], to: id, markNew: false)
        try await store.setStatus(.rejected, paths: ["/a/x.md"], in: id)
        try await store.setStatus(.accepted, paths: ["/c/x.md"], in: id)

        var grouped = candidate("/a/x.md", 0.7)
        grouped.copies = ["/b/x.md", "/c/x.md"]
        let result = try await store.applyCandidates([grouped], to: id, markNew: true)
        #expect(result == CollectionRefreshResult(added: 0, removedSuggestions: 0))

        let items = try await store.items(in: id)
        #expect(items.count == 1)
        #expect(items[0].path == "/c/x.md")          // „aufgenommen“ gewinnt
        #expect(items[0].status == .accepted)
        #expect(items[0].copies == ["/a/x.md", "/b/x.md"])
        #expect(items[0].score == 0.7)

        // Neue Gruppe → ein Vorschlag mit Kopien
        var fresh = candidate("/n/y.pdf")
        fresh.copies = ["/m/y.pdf"]
        try await store.applyCandidates([grouped, fresh], to: id, markNew: true)
        let new = try await store.items(in: id).first { $0.path == "/n/y.pdf" }
        #expect(new?.copies == ["/m/y.pdf"])
        #expect(new?.isNew == true)
    }

    @Test func upgradesSchemaOneWithoutCopiesColumn() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = dir.url.appending(path: "collections.sqlite")
        do {
            let raw = try SQLiteDatabase(path: url.path)
            try raw.execute("""
                CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
                INSERT INTO meta VALUES ('schema_version', '1');
                CREATE TABLE collections (id INTEGER PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, topic TEXT NOT NULL,
                    created_at REAL NOT NULL, updated_at REAL NOT NULL, last_refresh REAL);
                CREATE TABLE collection_items (collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                    path TEXT NOT NULL, status TEXT NOT NULL, score REAL NOT NULL, location TEXT, passage TEXT NOT NULL,
                    keyword_match INTEGER NOT NULL DEFAULT 0, is_new INTEGER NOT NULL DEFAULT 0, added_at REAL NOT NULL,
                    PRIMARY KEY (collection_id, path));
                INSERT INTO collections VALUES (1, 'Alt', 'topic', 'alt', 0, 0, NULL);
                INSERT INTO collection_items VALUES (1, '/x.pdf', 'accepted', 0.5, NULL, 'Text', 0, 0, 0);
                """)
        }
        let store = try CollectionStore(url: url)
        let items = try await store.items(in: 1)
        #expect(items.map(\.path) == ["/x.pdf"])
        #expect(items.first?.copies == [])
    }

    @Test func updatesAndDeletesCollections() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = dir.url.appending(path: "collections.sqlite")
        let store = try CollectionStore(url: url)
        let id = try await store.create(name: "Alt", kind: .topic, topic: "alt").id
        try await store.applyCandidates([candidate("/x.pdf")], to: id, markNew: false)

        try await store.update(id: id, name: "Neu", topic: "neues Thema")
        #expect(try await store.collection(id: id)?.name == "Neu")
        #expect(try await store.collection(id: id)?.topic == "neues Thema")

        // Bleibt über einen Neustart erhalten.
        let reopened = try CollectionStore(url: url)
        #expect(try await reopened.items(in: id).count == 1)

        try await reopened.delete(id: id)
        #expect(try await reopened.collections().isEmpty)
        #expect(try await reopened.items(in: id).isEmpty) // Dokumente werden mitgelöscht
    }
}

@Suite("Mappen – Kandidatensuche")
struct CollectionFinderTests {
    @Test func splitsTopicIntoWholeAndParts() {
        #expect(CollectionFinder.queries(for: "Agiles Projektmanagement") == ["Agiles Projektmanagement"])
        #expect(CollectionFinder.queries(for: "Agiles Projektmanagement, Scrum; Kanban") == [
            "Agiles Projektmanagement, Scrum; Kanban", "Agiles Projektmanagement", "Scrum", "Kanban"
        ])
        // Zeilenumbrüche, Dubletten und zu kurze Teile
        #expect(CollectionFinder.queries(for: "Scrum\nscrum\nKanban, XP") == ["Scrum, scrum, Kanban, XP", "Scrum", "Kanban"])
        #expect(CollectionFinder.queries(for: "  \n ").isEmpty)
    }

    @Test func mergesRankingsPerDocument() {
        let details: [Int64: ChunkDetail] = [
            1: ChunkDetail(id: 1, path: "/a.pdf", ordinal: 0, location: "Seite 1", text: "a1"),
            2: ChunkDetail(id: 2, path: "/a.pdf", ordinal: 1, location: "Seite 2", text: "a2"),
            3: ChunkDetail(id: 3, path: "/b.pdf", ordinal: 0, location: nil, text: "b"),
            4: ChunkDetail(id: 4, path: "/c.pdf", ordinal: 0, location: nil, text: "c")
        ]
        func chunk(_ id: Int64, _ similarity: Float, keyword: Bool = false) -> RetrievedChunk {
            RetrievedChunk(id: id, similarity: similarity, isKeywordMatch: keyword, fusedScore: 0)
        }
        let merged = CollectionFinder.merge(
            rankings: [
                [chunk(3, 0.55), chunk(1, 0.50), chunk(2, 0.62)],
                [chunk(2, 0.62), chunk(4, 0.30, keyword: true)]
            ],
            details: details,
            maxDocuments: 10
        )
        // a ist in beiden Ranglisten → vorne; die beste Stelle von a ist Seite 2.
        #expect(merged.map(\.path) == ["/a.pdf", "/b.pdf", "/c.pdf"])
        #expect(merged[0].location == "Seite 2")
        #expect(merged[0].score == 0.62)
        #expect(merged[2].isKeywordMatch)
        #expect(!merged[1].isKeywordMatch)

        #expect(CollectionFinder.merge(rankings: [[chunk(1, 0.5), chunk(3, 0.5)]], details: details, maxDocuments: 1).count == 1)
    }

    @Test func groupsIdenticalFilesByHash() {
        let icloud = NSHomeDirectory() + "/Library/Mobile Documents/com~apple~CloudDocs/x.md"
        let local = NSHomeDirectory() + "/Documents/x.md"
        let details: [Int64: ChunkDetail] = [
            1: ChunkDetail(id: 1, path: icloud, ordinal: 0, location: nil, text: "x"),
            2: ChunkDetail(id: 2, path: local, ordinal: 0, location: nil, text: "x"),
            3: ChunkDetail(id: 3, path: "/y.pdf", ordinal: 0, location: nil, text: "y"),
            4: ChunkDetail(id: 4, path: "/z.txt", ordinal: 0, location: nil, text: "z")
        ]
        func chunk(_ id: Int64, _ similarity: Float) -> RetrievedChunk {
            RetrievedChunk(id: id, similarity: similarity, isKeywordMatch: false, fusedScore: 0)
        }
        let merged = CollectionFinder.merge(
            rankings: [[chunk(1, 0.7), chunk(2, 0.7), chunk(3, 0.6), chunk(4, 0.5)]],
            details: details,
            hashes: [icloud: "H", local: "H", "/y.pdf": "Y"], // z ohne Hash
            maxDocuments: 2
        )
        // Kopien zählen nicht gegen die Obergrenze; vorn steht die lokale Kopie, auch wenn die aus iCloud
        // Drive zuerst gefunden wurde.
        #expect(merged.map(\.path) == [local, "/y.pdf"])
        #expect(merged[0].copies == [icloud])
        #expect(merged[1].copies.isEmpty)
    }

    @Test func findsDocumentsForTopicEndToEnd() async throws {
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
        try await save("/docs/Scrum Guide.pdf", "Der Sprint ist das Herz von Scrum", [1, 0, 0])
        try await save("/docs/Kanban.md", "Kanban begrenzt die Arbeit in Bearbeitung", [0, 1, 0])
        try await save("/docs/Rezept.txt", "Apfelkuchen mit Zimt", [0, 0, 1])
        let index = VectorIndex(try await store.loadEmbeddings())

        let finder = CollectionFinder(store: store, embedder: TopicEmbedder())
        let found = try await finder.find(topic: "Scrum, Kanban", in: index)
        #expect(Set(found.map(\.path)) == ["/docs/Scrum Guide.pdf", "/docs/Kanban.md"])
    }

    @Test func derivesNameFromTopic() {
        #expect(CollectionsController.resolvedName("  Mein Name ", topic: "x") == "Mein Name")
        #expect(CollectionsController.resolvedName("", topic: "Agiles Projektmanagement, Scrum") == "Agiles Projektmanagement")
        #expect(CollectionsController.resolvedName("", topic: "  ") == "New Collection")
    }
}

/// Bettet „Scrum“ und „Kanban“ auf eigene Achsen ein, alles andere dazwischen – ohne Ollama.
private struct TopicEmbedder: TextEmbedder {
    let modelName = "topic"
    func embed(_ texts: [String]) async throws -> [[Float]] {
        texts.map { text in
            let lower = text.lowercased()
            switch (lower.contains("scrum"), lower.contains("kanban")) {
            case (true, false): return [1, 0.05, 0]
            case (false, true): return [0.05, 1, 0]
            default: return [0.7, 0.7, 0]
            }
        }
    }
}

@Suite("Mappen – ausgeschlossene Ordner")
struct CollectionFolderTests {
    private func candidate(_ path: String, _ score: Float = 0.5) -> CollectionCandidate {
        CollectionCandidate(path: path, score: score, location: nil, passage: "Text", isKeywordMatch: false)
    }

    @Test func matchesFolderAndSubfoldersOnly() {
        let folders = ["/Users/x/Documents/01 - GEHALT/"]
        #expect(CollectionFolders.isHidden("/Users/x/Documents/01 - GEHALT/2011-10 eGain/2014_05.pdf", by: folders))
        #expect(CollectionFolders.isHidden("/Users/x/Documents/01 - GEHALT/a.pdf", by: folders))
        #expect(!CollectionFolders.isHidden("/Users/x/Documents/01 - GEHALTSLISTE/a.pdf", by: folders))
        #expect(!CollectionFolders.isHidden("/Users/x/Documents/a.pdf", by: folders))
    }

    @Test func listsAncestorsBelowHome() {
        let ancestors = CollectionFolders.ancestors(of: "/Users/x/Documents/A/B/C/file.pdf", levels: 3, home: "/Users/x")
        #expect(ancestors == ["/Users/x/Documents/A/B/C", "/Users/x/Documents/A/B", "/Users/x/Documents/A"])
        #expect(CollectionFolders.ancestors(of: "/Users/x/Documents/file.pdf", home: "/Users/x") == ["/Users/x/Documents"])
        #expect(CollectionFolders.ancestors(of: "/Users/x/file.pdf", home: "/Users/x").isEmpty)
    }

    @Test func hidesSuggestionsInCountsAndKeepsDecisions() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "PV", kind: .topic, topic: "PV Anlage").id
        // Unterstrich im Ordnernamen: darf nicht als SQL-Platzhalter wirken.
        try await store.applyCandidates([
            candidate("/d/_GEHALT/2014_05.pdf"), candidate("/d/_GEHALT/sub/2015_06.pdf"),
            candidate("/d/XGEHALT/x.pdf"), candidate("/d/PV/Angebot.pdf"), candidate("/d/_GEHALT/kept.pdf")
        ], to: id, markNew: false)
        try await store.setStatus(.accepted, paths: ["/d/_GEHALT/kept.pdf"], in: id)

        try await store.excludeFolder("/d/_GEHALT/", in: id)
        #expect(try await store.excludedFolders(in: id) == ["/d/_GEHALT"])
        var summary = try #require(try await store.collections().first)
        #expect(summary.suggestedCount == 2)  // XGEHALT + PV
        #expect(summary.acceptedCount == 1)   // Aufgenommenes bleibt

        // Aktualisieren: neue Funde im Ordner werden gespeichert, aber weder gezählt noch als „neu“ gemeldet.
        let result = try await store.applyCandidates([
            candidate("/d/_GEHALT/2014_05.pdf"), candidate("/d/_GEHALT/sub/2015_06.pdf"), candidate("/d/XGEHALT/x.pdf"),
            candidate("/d/PV/Angebot.pdf"), candidate("/d/_GEHALT/2026_01.pdf"), candidate("/d/PV/Wechselrichter.pdf")
        ], to: id, markNew: true)
        #expect(result.added == 1)
        summary = try #require(try await store.collections().first)
        #expect(summary.newCount == 1)
        #expect(try await store.items(in: id).contains { $0.path == "/d/_GEHALT/2026_01.pdf" && !$0.isNew })

        // Wieder zulassen: sofort sichtbar, ohne neue Suche.
        try await store.includeFolder("/d/_GEHALT", in: id)
        #expect(try await store.collections().first?.suggestedCount == 6)

        // Regeln werden mit der Mappe gelöscht.
        try await store.excludeFolder("/d/_GEHALT", in: id)
        try await store.delete(id: id)
        #expect(try await store.excludedFolders(in: id).isEmpty)
    }
}

@Suite("Mappen – Hinweis bei mehrdeutigen Themen")
struct TopicHintTests {
    @Test func detectsAbbreviations() {
        #expect(TopicHint.abbreviations(in: "PV Anlage") == ["PV"])
        #expect(TopicHint.abbreviations(in: "KfW-Förderung, BU Versicherung") == ["KfW", "BU"])
        #expect(TopicHint.abbreviations(in: "Agiles Projektmanagement, Scrum, Kanban").isEmpty)
        #expect(TopicHint.abbreviations(in: "O365 Einführung").isEmpty) // Ziffern: Produktname, keine Abkürzung
    }

    @Test func suggestsSpellingOutOnlyWhenNeeded() {
        #expect(TopicHint.message(for: "PV Anlage")?.contains("“PV” is ambiguous") == true)
        #expect(TopicHint.message(for: "Steuern") != nil)
        #expect(TopicHint.message(for: "Photovoltaik, Solaranlage, Wechselrichter") == nil)
        #expect(TopicHint.message(for: "") == nil)
    }
}

@Suite("Mappen – Übersichtstexte")
struct CollectionOverviewTextTests {
    @Test func cleansDescriptions() {
        #expect(CollectionPrompt.cleanedDescription("<think>hmm</think>\n„**Angebot** für eine PV-Anlage mit 10 kWp.“") == "Angebot für eine PV-Anlage mit 10 kWp.")
        #expect(CollectionPrompt.cleanedDescription("Beschreibung: Ein Leitfaden\nzu Scrum.") == "Ein Leitfaden zu Scrum.")
        let long = String(repeating: "Wort ", count: 200)
        let cut = CollectionPrompt.cleanedDescription(long, maxLength: 50)
        #expect(cut.count <= 52 && cut.hasSuffix(" …"))
    }

    @Test func cleansSummaryAndDropsInvalidCitations() {
        let raw = "<think>x</think>**Scrum** nutzt Sprints [1]. Kanban begrenzt WIP [2, 3]. Unsinn [9].\n\n\n\nEnde [1][2]."
        let cleaned = CollectionPrompt.cleanedSummary(raw, sourceCount: 2)
        #expect(cleaned == "Scrum nutzt Sprints [1]. Kanban begrenzt WIP [2]. Unsinn.\n\nEnde [1][2].")
    }

    @Test func renumbersCitationsWhenDocumentsChange() {
        let summary = TopicSummary(text: "A [1]. B [2][3]. C [3].", sources: ["/a", "/b", "/c"], isEdited: false, createdAt: .now)
        // b wurde herausgenommen, c steht jetzt vorn, d ist neu.
        let shown = CollectionPrompt.renumbered(summary, order: ["/c", "/a", "/d"])
        #expect(shown.text == "A [2]. B [?][1]. C [1].")
        #expect(shown.missing == 1)
    }

    @Test func linkifiesOnlyExistingDocuments() {
        let text = CollectionPrompt.linkified("Siehe [1] und [4].", documentCount: 2)
        #expect(text == "Siehe [[1]](maccortex-doc://1) und [4].")
    }

    @Test func summaryPromptRespectsBudget() {
        let sources = (1...5).map { SummarySource(fileName: "d\($0).pdf", description: "Beschreibung \($0)", passage: String(repeating: "x", count: 500)) }
        let messages = CollectionPrompt.summaryMessages(topic: "Thema", sources: sources, budget: 1_200)
        let content = messages.last?.content ?? ""
        #expect(content.contains("[5] Datei: d5.pdf\nBeschreibung: Beschreibung 5"))
        #expect(content.components(separatedBy: "Auszug:").count - 1 < 5) // spätere ohne Auszug
        #expect(content.contains("[1] Datei: d1.pdf\nBeschreibung: Beschreibung 1\nAuszug: x"))
    }

    @Test func descriptionPromptAddsPassageOnlyIfNew() {
        let withPassage = CollectionPrompt.descriptionMessages(topic: "PV", fileName: "a.pdf", leadingText: "Anfang", passage: "Wechselrichter")
        #expect(withPassage.last?.content.contains("Stelle zum Thema:\nWechselrichter") == true)
        let without = CollectionPrompt.descriptionMessages(topic: "PV", fileName: "a.pdf", leadingText: "Anfang Wechselrichter", passage: "Wechselrichter")
        #expect(without.last?.content.contains("Stelle zum Thema") == false)
    }

    @Test func storesDescriptionsAndSummary() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = dir.url.appending(path: "collections.sqlite")
        let store = try CollectionStore(url: url)
        let id = try await store.create(name: "T", kind: .topic, topic: "t").id
        try await store.applyCandidates(
            [CollectionCandidate(path: "/a.pdf", score: 0.5, location: nil, passage: "p", isKeywordMatch: false)],
            to: id, markNew: false
        )
        try await store.setDescription("Ein Angebot.", edited: false, path: "/a.pdf", in: id)
        let summary = TopicSummary(text: "Text [1].", sources: ["/a.pdf"], isEdited: true, createdAt: Date(timeIntervalSince1970: 1_000))
        try await store.setSummary(summary, in: id)
        try await store.setIncludeSummary(false, in: id)

        let reopened = try CollectionStore(url: url)
        let item = try #require(try await reopened.items(in: id).first)
        #expect(item.description == "Ein Angebot.")
        #expect(item.descriptionEdited == false)
        let collection = try #require(try await reopened.collection(id: id))
        #expect(collection.summary == summary)
        #expect(collection.includeSummary == false)
        #expect(try await reopened.collections().first?.collection.summary == summary)

        try await reopened.setSummary(nil, in: id)
        #expect(try await reopened.collection(id: id)?.summary == nil)
    }

    @Test func readsLeadingTextFromIndex() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        try await store.save(
            FileRecord(path: "/x.pdf", size: 1, mtime: 1, hash: "h", status: .indexed, error: nil, chunkCount: 0, indexedAt: 0),
            chunks: [
                StoredChunk(ordinal: 1, location: nil, text: "Zweiter", embedding: [1]),
                StoredChunk(ordinal: 0, location: nil, text: "Erster", embedding: [1])
            ]
        )
        #expect(try await store.leadingText(path: "/x.pdf", maxCharacters: 100) == "Erster\n\nZweiter")
        #expect(try await store.leadingText(path: "/x.pdf", maxCharacters: 4) == "Erst")
        #expect(try await store.leadingText(path: "/fehlt.pdf", maxCharacters: 100).isEmpty)
    }
}
