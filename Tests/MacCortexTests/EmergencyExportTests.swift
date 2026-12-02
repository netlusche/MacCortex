import Foundation
import Testing
@testable import MacCortex

@Suite("Notfallmappe – Export und Übersicht")
struct EmergencyExportTests {
    private let date = Date(timeIntervalSince1970: 1_796_000_000)

    private func item(_ path: String, _ category: String?) -> CollectionItem {
        var item = CollectionItem(
            path: path, status: .accepted, score: 0.5, location: nil, passage: "", isKeywordMatch: false,
            isNew: false, addedAt: date
        )
        item.category = category
        return item
    }

    private func collection(notes: String = "") -> DocumentCollection {
        DocumentCollection(
            id: 1, name: "Meine Notfallmappe", kind: .emergency, topic: EmergencyCategories.topic,
            createdAt: date, updatedAt: date, lastRefresh: nil, notes: notes
        )
    }

    /// Versicherungen (mit Haftpflicht, Hausrat …), Immobilie, Steuern (trifft nicht zu), Bank.
    private var categories: [EmergencyCategory] {
        var categories = EmergencyCategories.defaults.filter {
            ["insurance", "insurance-liability", "insurance-home", "property", "taxes", "bank"].contains($0.key)
        }
        if let taxes = categories.firstIndex(where: { $0.key == "taxes" }) { categories[taxes].isApplicable = false }
        return categories
    }

    private var items: [CollectionItem] {
        [
            item("/u/a/Police.pdf", "insurance-liability"),
            item("/u/b/Police.pdf", "insurance-liability"),       // gleicher Name im selben Ordner
            item("/u/c/Hausrat.pdf", "insurance-home"),
            item("/u/d/Versicherungsschein.pdf", "insurance"),    // „Allgemein“
            item("/u/e/Grundbuch.pdf", "property"),
            item("/u/f/Notiz.txt", nil),
        ]
    }

    private var entries: [EmergencyEntry] {
        var checked = EmergencyEntry(category: "insurance-home", documents: ["/u/c/Hausrat.pdf"])
        checked.fields.provider = "AXA"
        checked.fields.number = "560 042"
        checked.origin = .automatic
        checked.isChecked = true
        var unchecked = EmergencyEntry(category: "insurance-liability", documents: ["/u/a/Police.pdf"])
        unchecked.fields.provider = "HUK24"
        unchecked.fields.phone = "0800 123"
        unchecked.origin = .automatic
        var manual = EmergencyEntry(category: nil)
        manual.fields.title = "Hausarzt"
        manual.fields.phone = "0521 99"
        return [checked, unchecked, manual]
    }

    @Test func numbersCategoryFoldersAndKeepsGeneralDocumentsInTheParent() {
        let (_, paths) = EmergencyOverviewDocument.make(
            collection: collection(), categories: categories, items: items, entries: entries, createdAt: date
        )
        #expect(paths["/u/a/Police.pdf"] == "Dokumente/01 Versicherungen/01 Haftpflicht/Police.pdf")
        #expect(paths["/u/b/Police.pdf"] == "Dokumente/01 Versicherungen/01 Haftpflicht/Police (2).pdf")
        #expect(paths["/u/c/Hausrat.pdf"] == "Dokumente/01 Versicherungen/02 Hausrat & Wohngebäude/Hausrat.pdf")
        #expect(paths["/u/d/Versicherungsschein.pdf"] == "Dokumente/01 Versicherungen/Versicherungsschein.pdf")
        #expect(paths["/u/e/Grundbuch.pdf"] == "Dokumente/02 Immobilie, Kredite & Darlehen/Grundbuch.pdf")
        #expect(paths["/u/f/Notiz.txt"] == "Dokumente/03 Ohne Kategorie/Notiz.txt")  // Bank ist leer → kein Ordner
    }

    @Test func overviewGroupsEntriesAndListsCategoryStatus() {
        let (overview, _) = EmergencyOverviewDocument.make(
            collection: collection(notes: "Testament liegt im Schreibtisch."), categories: categories, items: items,
            entries: entries, createdAt: date
        )
        #expect(overview.sections.map(\.title) == ["Versicherungen", "Immobilie, Kredite & Darlehen", "Ohne Kategorie"])
        let insurance = overview.sections[0]
        #expect(insurance.groups.map(\.title) == ["Haftpflicht", "Hausrat & Wohngebäude", "Allgemein"])
        #expect(insurance.groups[0].entries.first?.isUnchecked == true)
        #expect(insurance.groups[0].documents.map(\.fileName) == ["Police (2).pdf"])  // Police.pdf gehört zum Eintrag
        #expect(insurance.groups[1].entries.first?.fields.map(\.label) == ["Nummer"])
        #expect(overview.sections[2].groups[0].entries.first?.title == "Hausarzt")
        #expect(overview.uncheckedCount == 1)
        #expect(overview.missingCategories == ["Bank & Konten"])
        #expect(overview.notApplicable == ["Steuern"])
        #expect(overview.documentCount == 6)
        #expect(overview.notes == "Testament liegt im Schreibtisch.")
    }

    @Test func missingSubcategoriesAreListedWithPath() {
        let few = [item("/u/a/Police.pdf", "insurance-liability")]
        let (overview, _) = EmergencyOverviewDocument.make(
            collection: collection(), categories: categories, items: few, entries: [], createdAt: date
        )
        #expect(overview.missingCategories == [
            "Versicherungen › Hausrat & Wohngebäude", "Immobilie, Kredite & Darlehen", "Bank & Konten",
        ])
    }

    @Test func rendersWarningEntriesAndLinksWithoutOriginalPaths() {
        let (overview, _) = EmergencyOverviewDocument.make(
            collection: collection(notes: "Bitte zuerst <Anna> anrufen."), categories: categories, items: items,
            entries: entries, createdAt: date
        )
        let html = EmergencyOverviewRenderer.html(overview)
        #expect(html.contains("1 Eintrag ist nicht geprüft"))
        #expect(html.contains(#"<span class="unchecked">nicht geprüft</span>"#))
        #expect(html.contains("<h3>Haftpflicht</h3>"))
        #expect(html.contains("Dokumente/01%20Versicherungen/01%20Haftpflicht/Police.pdf"))
        #expect(html.contains("Bitte zuerst &lt;Anna&gt; anrufen."))
        #expect(html.contains("Trifft nicht zu:"))
        #expect(!html.contains("/u/"))

        let markdown = EmergencyOverviewRenderer.markdown(overview)
        #expect(markdown.contains("### Haftpflicht"))
        #expect(markdown.contains("**HUK24** *(nicht geprüft)*"))
        #expect(markdown.contains("- Telefon: 0800 123"))
        #expect(markdown.contains("(Dokumente/01%20Versicherungen/02%20Hausrat%20%26%20Wohngeb%C3%A4ude/Hausrat.pdf)"))
        #expect(!markdown.contains("/u/"))
    }

    @Test func emergencyPlanOffersOnlyEncryptedFormats() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let police = try dir.write("A", to: "Police.pdf")
        let plan = CollectionExporter.emergencyPlan(
            collection: collection(), categories: categories,
            items: [item(police.path, "insurance-liability"), item(dir.url.appending(path: "weg.pdf").path, "bank")],
            entries: [], createdAt: date
        )
        #expect(plan.isEmergency)
        #expect(plan.formats == [.diskImage, .aesZip, .classicZip])
        #expect(plan.missing == ["weg.pdf"])
        #expect(plan.files.map(\.packagePath) == ["Dokumente/01 Versicherungen/01 Haftpflicht/Police.pdf"])
        #expect(plan.suggestedFileName(for: .aesZip) == "Meine Notfallmappe.zip")
        #expect(plan.html().contains("Notfallmappe"))
    }

    @Test func folderNamesAreSafe() {
        #expect(EmergencyOverviewDocument.numbered(3, "Steuern: 2023/2024") == "03 Steuern- 2023-2024")
        #expect(EmergencyOverviewDocument.numbered(12, "Rente") == "12 Rente")
    }
}
