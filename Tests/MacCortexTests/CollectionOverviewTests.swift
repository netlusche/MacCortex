import Foundation
import PDFKit
import Testing
@testable import MacCortex

@Suite("Mappen – Übersichtsdatei")
struct CollectionOverviewTests {
    private let date = Date(timeIntervalSince1970: 1_796_000_000) // 2026

    private func item(_ path: String, description: String? = nil, edited: Bool = false) -> CollectionItem {
        CollectionItem(
            path: path, status: .accepted, score: 0.5, location: nil, passage: "", isKeywordMatch: false,
            isNew: false, addedAt: date, description: description, descriptionEdited: edited
        )
    }

    private func collection(summary: TopicSummary? = nil, include: Bool = true) -> DocumentCollection {
        DocumentCollection(
            id: 1, name: "Agil & schlank", kind: .topic, topic: "Scrum <Kanban>", createdAt: date, updatedAt: date,
            lastRefresh: nil, summary: summary, includeSummary: include
        )
    }

    @Test func numbersDocumentsAndRenumbersSummary() {
        let summary = TopicSummary(text: "Scrum [1], Kanban [2] und Altes [3].", sources: ["/b.pdf", "/a.pdf", "/weg.pdf"], isEdited: false, createdAt: date)
        let overview = CollectionOverview.make(
            collection: collection(summary: summary),
            items: [item("/a.pdf", description: "Erstes."), item("/b.pdf")],
            createdAt: date
        )
        #expect(overview.documents.map(\.number) == [1, 2])
        #expect(overview.documents.map(\.packagePath) == ["Documents/a.pdf", "Documents/b.pdf"])
        #expect(overview.documents[1].description == nil)
        #expect(overview.summary?.text == "Scrum [2], Kanban [1] und Altes [?].")
        #expect(overview.summary?.isGenerated == true)
        #expect(overview.hasGeneratedText)
    }

    @Test func leavesOutSwitchedOffSummary() {
        let summary = TopicSummary(text: "Text [1].", sources: ["/a.pdf"], isEdited: true, createdAt: date)
        let overview = CollectionOverview.make(collection: collection(summary: summary, include: false), items: [item("/a.pdf", description: "Eigen.", edited: true)], createdAt: date)
        #expect(overview.summary == nil)
        #expect(!overview.hasGeneratedText)
        #expect(!OverviewRenderer.html(overview).contains("Zusammenfassung"))
        #expect(!OverviewRenderer.footerLines(overview).contains { $0.contains("Sprachmodell") })
    }

    @Test func disambiguatesEqualFileNames() {
        let names = CollectionOverview.packageFileNames(for: ["Angebot.pdf", "angebot.pdf", "Angebot.pdf", "README", "README", ""])
        #expect(names == ["Angebot.pdf", "angebot (2).pdf", "Angebot (3).pdf", "README", "README (2)", "Document"])
    }

    @Test func htmlEscapesTextAndLinksDocumentsAndCitations() {
        let summary = TopicSummary(text: "A <b> & B [1][2].\n\nZweiter Absatz [9].", sources: ["/a b (1).pdf", "/ü.pdf"], isEdited: false, createdAt: date)
        let overview = CollectionOverview.make(
            collection: collection(summary: summary),
            items: [item("/a b (1).pdf", description: "Mit <Tag>"), item("/ü.pdf")],
            createdAt: date
        )
        let html = OverviewRenderer.html(overview)
        #expect(html.contains("<h1>Agil &amp; schlank</h1>"))
        #expect(html.contains("Topic: Scrum &lt;Kanban&gt;"))
        #expect(html.contains("A &lt;b&gt; &amp; B <a class=\"cite\" href=\"#doc-1\">[1]</a><a class=\"cite\" href=\"#doc-2\">[2]</a>."))
        #expect(html.contains("<p>Zweiter Absatz [?].</p>"))
        #expect(html.contains("href=\"Documents/a%20b%20%281%29.pdf\""))
        #expect(html.contains("href=\"Documents/%C3%BC.pdf\""))
        #expect(html.contains("<li id=\"doc-2\">"))
        #expect(html.contains("<p>Mit &lt;Tag&gt;</p>"))
        // Datum im Format der Oberfläche (in den Tests: ohne Katalog, Sprache des Test-Prozesses).
        let day = date.formatted(.dateTime.day().month(.wide).year().locale(OverviewRenderer.locale))
        #expect(html.contains("2 documents · \(day)"))
        #expect(html.contains("Created automatically"))
        #expect(html.contains("<h2>Summary") && html.contains("<h2>Documents</h2>"))
        #expect(!html.contains("/a b (1).pdf\"")) // keine Originalpfade
    }

    @Test func markdownEscapesAndLinksCitationsToFiles() {
        let summary = TopicSummary(text: "Siehe *das* [1] und [2].", sources: ["/a_b.pdf", "/c.pdf"], isEdited: true, createdAt: date)
        let overview = CollectionOverview.make(
            collection: collection(summary: summary),
            items: [item("/a_b.pdf", description: "Plan [Entwurf]"), item("/c.pdf")],
            createdAt: date
        )
        let markdown = OverviewRenderer.markdown(overview)
        #expect(markdown.hasPrefix("# Agil & schlank\n"))
        #expect(markdown.contains("Topic: Scrum \\<Kanban\\>"))
        #expect(markdown.contains("Siehe \\*das\\* [\\[1\\]](Documents/a_b.pdf) und [\\[2\\]](Documents/c.pdf)."))
        #expect(!markdown.contains("*Created automatically*"))
        #expect(markdown.contains("1. **[a\\_b.pdf](Documents/a_b.pdf)**  \n   Plan \\[Entwurf\\]"))
        #expect(markdown.contains("2. **[c.pdf](Documents/c.pdf)**\n"))
    }

    @MainActor
    @Test func rendersMultiPageA4PDF() async throws {
        let items = (1...60).map { item("/doc\($0).pdf", description: String(repeating: "Beschreibung des Dokuments. ", count: 6)) }
        let overview = CollectionOverview.make(collection: collection(), items: items, createdAt: date)
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = dir.url.appending(path: "Übersicht.pdf")

        try await OverviewPDFRenderer.render(html: OverviewRenderer.html(overview), to: url)

        let document = try #require(PDFDocument(url: url))
        #expect(document.pageCount > 1)
        let bounds = try #require(document.page(at: 0)).bounds(for: .mediaBox)
        #expect(abs(bounds.width - 595.28) < 1 && abs(bounds.height - 841.89) < 1)
        #expect(document.string?.contains("doc60.pdf") == true)
    }
}
