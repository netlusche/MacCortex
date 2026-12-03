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
        #expect(paths["/u/a/Police.pdf"] == "Documents/01 Insurance/01 Liability/Police.pdf")
        #expect(paths["/u/b/Police.pdf"] == "Documents/01 Insurance/01 Liability/Police (2).pdf")
        #expect(paths["/u/c/Hausrat.pdf"] == "Documents/01 Insurance/02 Home Contents & Buildings/Hausrat.pdf")
        #expect(paths["/u/d/Versicherungsschein.pdf"] == "Documents/01 Insurance/Versicherungsschein.pdf")
        #expect(paths["/u/e/Grundbuch.pdf"] == "Documents/02 Property, Loans & Mortgages/Grundbuch.pdf")
        #expect(paths["/u/f/Notiz.txt"] == "Documents/03 No Category/Notiz.txt")  // Bank ist leer → kein Ordner
    }

    @Test func overviewGroupsEntriesAndListsCategoryStatus() {
        let (overview, _) = EmergencyOverviewDocument.make(
            collection: collection(notes: "Testament liegt im Schreibtisch."), categories: categories, items: items,
            entries: entries, createdAt: date
        )
        #expect(overview.sections.map(\.title) == ["Insurance", "Property, Loans & Mortgages", "No Category"])
        let insurance = overview.sections[0]
        #expect(insurance.groups.map(\.title) == ["Liability", "Home Contents & Buildings", "General"])
        #expect(insurance.groups[0].entries.first?.isUnchecked == true)
        #expect(insurance.groups[0].documents.map(\.fileName) == ["Police (2).pdf"])  // Police.pdf gehört zum Eintrag
        #expect(insurance.groups[1].entries.first?.fields.map(\.label) == ["Number"])
        #expect(overview.sections[2].groups[0].entries.first?.title == "Hausarzt")
        #expect(overview.uncheckedCount == 1)
        #expect(overview.missingCategories == ["Bank & Accounts"])
        #expect(overview.notApplicable == ["Taxes"])
        #expect(overview.documentCount == 6)
        #expect(overview.notes == "Testament liegt im Schreibtisch.")
    }

    @Test func missingSubcategoriesAreListedWithPath() {
        let few = [item("/u/a/Police.pdf", "insurance-liability")]
        let (overview, _) = EmergencyOverviewDocument.make(
            collection: collection(), categories: categories, items: few, entries: [], createdAt: date
        )
        #expect(overview.missingCategories == [
            "Insurance › Home Contents & Buildings", "Property, Loans & Mortgages", "Bank & Accounts",
        ])
    }

    @Test func rendersWarningEntriesAndLinksWithoutOriginalPaths() {
        let (overview, _) = EmergencyOverviewDocument.make(
            collection: collection(notes: "Bitte zuerst <Anna> anrufen."), categories: categories, items: items,
            entries: entries, createdAt: date
        )
        let html = EmergencyOverviewRenderer.html(overview)
        #expect(html.contains("1 entry is not checked"))
        #expect(html.contains(#"<span class="unchecked">not checked</span>"#))
        #expect(html.contains("<h3>Liability</h3>"))
        #expect(html.contains("Documents/01%20Insurance/01%20Liability/Police.pdf"))
        #expect(html.contains("Bitte zuerst &lt;Anna&gt; anrufen."))
        #expect(html.contains("Doesn’t apply:"))
        #expect(!html.contains("/u/"))

        let markdown = EmergencyOverviewRenderer.markdown(overview)
        #expect(markdown.contains("### Liability"))
        #expect(markdown.contains("**HUK24** *(not checked)*"))
        #expect(markdown.contains("- Phone: 0800 123"))
        #expect(markdown.contains("(Documents/01%20Insurance/02%20Home%20Contents%20%26%20Buildings/Hausrat.pdf)"))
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
        #expect(plan.files.map(\.packagePath) == ["Documents/01 Insurance/01 Liability/Police.pdf"])
        #expect(plan.suggestedFileName(for: .aesZip) == "Meine Notfallmappe.zip")
        #expect(plan.html().contains("Notfallmappe"))
    }

    @Test func folderNamesAreSafe() {
        #expect(EmergencyOverviewDocument.numbered(3, "Steuern: 2023/2024") == "03 Steuern- 2023-2024")
        #expect(EmergencyOverviewDocument.numbered(12, "Rente") == "12 Rente")
    }
}
