import Foundation
import Testing
@testable import MacCortex

@Suite("Notfallmappe – Angaben prüfen und auslesen")
struct EmergencyEntryCheckTests {
    private let document = """
        Allianz Versicherungs-AG · Königinstraße 28 · 80802 München
        Telefon: 089 / 38 00 - 0 · service@allianz.de · www.allianz.de
        Versicherungsschein Nr. AS-1234/5678 – Hausratversicherung
        Kundennummer 99887766 · Beitrag 12,50 EUR monatlich
        IBAN: DE89 3704 0044 0532 0130 00
        Kündigungsfrist: 3 Monate zum Ablauf
        """

    private func fields(_ change: (inout EmergencyEntry.Fields) -> Void) -> EmergencyEntry.Fields {
        var fields = EmergencyEntry.Fields()
        change(&fields)
        return fields
    }

    @Test func keepsNumbersThatAppearLiterallyIgnoringSpacesAndCase() {
        let verified = EmergencyEntries.verified(fields {
            $0.provider = "Allianz"
            $0.number = "as 1234 5678"
            $0.customerNumber = "99887766"
            $0.email = "Service@Allianz.de"
        }, against: document)
        #expect(verified.number == "as 1234 5678")
        #expect(verified.customerNumber == "99887766")
        #expect(verified.email == "Service@Allianz.de")
    }

    @Test func acceptsIBANWithOrWithoutSpaces() {
        #expect(EmergencyEntries.verified(fields { $0.number = "DE89370400440532013000" }, against: document).number == "DE89370400440532013000")
        #expect(EmergencyEntries.verified(fields { $0.number = "DE89 3704 0044 0532 0130 00" }, against: document).number != "")
    }

    @Test func dropsInventedValues() {
        let verified = EmergencyEntries.verified(fields {
            $0.provider = "Allianz"
            $0.number = "AS-9999/0000"
            $0.email = "kontakt@allianz.de"
            $0.website = "https://www.allianz.com"
            $0.contribution = "15,00 € monatlich"
        }, against: document)
        #expect(verified.provider == "Allianz")
        #expect(verified.number.isEmpty)
        #expect(verified.email.isEmpty)
        #expect(verified.website.isEmpty)
        #expect(verified.contribution.isEmpty)
    }

    @Test func acceptsPhoneNumbersInOtherNotation() {
        #expect(EmergencyEntries.verified(fields { $0.phone = "+49 89 3800-0" }, against: document).phone == "+49 89 3800-0")
        #expect(EmergencyEntries.verified(fields { $0.phone = "089 38000" }, against: document).phone == "089 38000")
        #expect(EmergencyEntries.verified(fields { $0.phone = "089 1234567" }, against: document).phone.isEmpty)
    }

    @Test func checksEveryNumberInAmountsPeriodsAndAddresses() {
        let verified = EmergencyEntries.verified(fields {
            $0.contribution = "12,50 € monatlich"
            $0.noticePeriod = "3 Monate zum Ablauf"
            $0.address = "Königinstraße 28, 80802 München"
            $0.website = "https://www.allianz.de/"
        }, against: document)
        #expect(verified.contribution == "12,50 € monatlich")
        #expect(verified.noticePeriod == "3 Monate zum Ablauf")
        #expect(verified.address == "Königinstraße 28, 80802 München")
        #expect(verified.website == "https://www.allianz.de/")
        #expect(EmergencyEntries.verified(fields { $0.address = "Königinstraße 41, 80802 München" }, against: document).address.isEmpty)
    }

    @Test func neverFillsUserOnlyFields() {
        let verified = EmergencyEntries.verified(fields {
            $0.emergencyAction = "Versicherung kündigen"
            $0.notes = "Allianz"
        }, against: document)
        #expect(verified.emergencyAction.isEmpty)
        #expect(verified.notes.isEmpty)
    }

    @Test func parsesAnswerWithThinkingAndSurroundingText() throws {
        let raw = """
            <think>Ich prüfe das Dokument.</think>
            Hier ist das Ergebnis: {"relevant": true, "anbieter": "Allianz", "bezeichnung": "Hausratversicherung",
            "nummer": "AS-1234/5678", "kundennummer": "-", "telefon": "", "email": "k. A.", "adresse": "", "website": "",
            "beitrag": "12,50 EUR monatlich", "kuendigungsfrist": "unbekannt"}
            """
        let fields = try #require(EmergencyPrompt.fields(fromAnswer: raw, documentText: document))
        #expect(fields.provider == "Allianz")
        #expect(fields.title == "Hausratversicherung")
        #expect(fields.number == "AS-1234/5678")
        #expect(fields.customerNumber.isEmpty)
        #expect(fields.email.isEmpty)
        #expect(fields.noticePeriod.isEmpty)
        #expect(fields.contribution == "12,50 EUR monatlich")
    }

    @Test func ignoresIrrelevantUselessOrBrokenAnswers() {
        #expect(EmergencyPrompt.fields(fromAnswer: #"{"relevant": false, "anbieter": "Allianz"}"#, documentText: document) == nil)
        #expect(EmergencyPrompt.fields(fromAnswer: #"{"relevant": true, "anbieter": "", "bezeichnung": "Notiz"}"#, documentText: document) == nil)
        #expect(EmergencyPrompt.fields(fromAnswer: "Keine Angaben gefunden.", documentText: document) == nil)
        #expect(EmergencyPrompt.fields(fromAnswer: #"{"relevant": true, "anbieter": "Allianz""#, documentText: document) == nil)
    }

    @Test func schemaRequiresAllKeysAndIsSentAsFormat() throws {
        let request = OllamaChatRequest(
            model: "m", messages: [], stream: true, think: false, options: nil, keepAlive: nil,
            format: EmergencyPrompt.schema
        )
        let json = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        #expect(json.contains(#""format":{"#))
        #expect(json.contains("kuendigungsfrist"))
        #expect(json.contains(#""type":"boolean""#))

        let plain = OllamaChatRequest(model: "m", messages: [], stream: true, think: nil, options: nil, keepAlive: nil)
        #expect(!String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("format"))
    }
}

@Suite("Notfallmappe – Einträge zusammenführen")
struct EmergencyEntryMergeTests {
    private func entry(_ provider: String, number: String = "", title: String = "", category: String? = "insurance") -> EmergencyEntry {
        var fields = EmergencyEntry.Fields()
        fields.provider = provider
        fields.number = number
        fields.title = title
        return EmergencyEntry(id: 1, category: category, fields: fields, documents: ["/a.pdf"], origin: .automatic)
    }

    private func fields(_ provider: String, number: String = "", title: String = "") -> EmergencyEntry.Fields {
        entry(provider, number: number, title: title).fields
    }

    @Test func sameNumberIsSameContract() {
        let entries = [entry("Allianz", number: "AS-1234")]
        #expect(EmergencyEntries.placement(of: fields("Allianz SE", number: "as 1234"), category: "insurance", in: entries) == .existing(0))
        #expect(EmergencyEntries.placement(of: fields("Allianz", number: "AS-1234"), category: "taxes", in: entries) == .new)
    }

    @Test func differentNumbersAreDifferentContracts() {
        let entries = [entry("Allianz", number: "AS-1234")]
        #expect(EmergencyEntries.placement(of: fields("Allianz", number: "HR-5678"), category: "insurance", in: entries) == .new)
    }

    @Test func sameProviderWithoutNumberMergesUnlessTitlesDiffer() {
        let entries = [entry("Allianz", number: "AS-1234", title: "Hausratversicherung")]
        #expect(EmergencyEntries.placement(of: fields("allianz"), category: "insurance", in: entries) == .existing(0))
        #expect(EmergencyEntries.placement(of: fields("Allianz", title: "Hausratversicherung"), category: "insurance", in: entries) == .existing(0))
        #expect(EmergencyEntries.placement(of: fields("Allianz", title: "Haftpflichtversicherung"), category: "insurance", in: entries) == .new)
        #expect(EmergencyEntries.placement(of: fields("HUK"), category: "insurance", in: entries) == .new)
    }

    @Test func untouchedEntriesGetMissingFieldsEditedOnesOnlyTheDocument() {
        var extracted = fields("Allianz", number: "AS-1234")
        extracted.phone = "089 38000"

        let filled = EmergencyEntries.merged(entry("Allianz"), with: extracted, document: "/b.pdf")
        #expect(filled.documents == ["/a.pdf", "/b.pdf"])
        #expect(filled.fields.number == "AS-1234")
        #expect(filled.fields.phone == "089 38000")

        var edited = entry("Allianz")
        edited.isEdited = true
        let kept = EmergencyEntries.merged(edited, with: extracted, document: "/b.pdf")
        #expect(kept.documents == ["/a.pdf", "/b.pdf"])
        #expect(kept.fields == edited.fields)

        var checked = entry("Allianz")
        checked.isChecked = true
        #expect(EmergencyEntries.merged(checked, with: extracted, document: "/a.pdf").fields == checked.fields)
    }

    @Test func displayTitleCombinesTitleAndProvider() {
        #expect(entry("Allianz", title: "Hausratversicherung").displayTitle == "Hausratversicherung · Allianz")
        #expect(entry("Allianz", title: "allianz").displayTitle == "allianz")
        #expect(entry("").displayTitle == "Eintrag ohne Bezeichnung")
    }
}

@Suite("Notfallmappe – Einträge speichern")
struct EmergencyEntryStoreTests {
    private func makeStore() async throws -> (TemporaryDirectory, CollectionStore, Int64) {
        let dir = try TemporaryDirectory()
        let store = try CollectionStore(url: dir.url.appending(path: "collections.sqlite"))
        let id = try await store.create(name: "N", kind: .emergency, topic: "t").id
        try await store.setCategories(Array(EmergencyCategories.defaults.topLevel.prefix(3)), in: id)
        let candidates = ["/a.pdf", "/b.pdf", "/c.pdf"].map {
            CollectionCandidate(path: $0, score: 0.5, location: nil, passage: "", isKeywordMatch: false, category: "insurance")
        }
        try await store.applyCandidates(candidates, to: id, markNew: false)
        try await store.setStatus(.accepted, paths: ["/a.pdf", "/b.pdf", "/c.pdf"], in: id)
        return (dir, store, id)
    }

    private func fields(_ provider: String, number: String) -> EmergencyEntry.Fields {
        var fields = EmergencyEntry.Fields()
        fields.provider = provider
        fields.number = number
        return fields
    }

    @Test func extractionCreatesMergesAndMarksDocuments() async throws {
        let (dir, store, id) = try await makeStore()
        defer { dir.remove() }

        try await store.applyExtraction(fields("Allianz", number: "AS-1"), path: "/a.pdf", category: "insurance", in: id)
        try await store.applyExtraction(fields("Allianz", number: "AS-1"), path: "/b.pdf", category: "insurance", in: id)
        try await store.applyExtraction(nil, path: "/c.pdf", category: "insurance", in: id)

        let entries = try await store.entries(in: id)
        #expect(entries.count == 1)
        #expect(entries.first?.documents == ["/a.pdf", "/b.pdf"])
        #expect(entries.first?.origin == .automatic)
        #expect(try await store.items(in: id).allSatisfy(\.entriesExtracted))
    }

    @Test func removingDocumentsUnlinksAndDropsOnlyUntouchedEntries() async throws {
        let (dir, store, id) = try await makeStore()
        defer { dir.remove() }
        try await store.applyExtraction(fields("Allianz", number: "AS-1"), path: "/a.pdf", category: "insurance", in: id)
        try await store.applyExtraction(fields("HUK", number: "H-2"), path: "/b.pdf", category: "insurance", in: id)
        var huk = try #require(try await store.entries(in: id).first { $0.fields.provider == "HUK" })
        huk.isEdited = true
        try await store.saveEntry(huk, in: id)

        try await store.setStatus(.suggested, paths: ["/a.pdf", "/b.pdf"], in: id)

        let entries = try await store.entries(in: id)
        #expect(entries.map(\.fields.provider) == ["HUK"])     // bearbeitet – bleibt
        #expect(entries.first?.documents == [])
        let items = Dictionary(uniqueKeysWithValues: try await store.items(in: id).map { ($0.path, $0) })
        #expect(items["/a.pdf"]?.entriesExtracted == false)  // bei erneuter Aufnahme wieder auslesen
    }

    @Test func resetKeepsEditedCheckedAndManualEntries() async throws {
        let (dir, store, id) = try await makeStore()
        defer { dir.remove() }
        try await store.applyExtraction(fields("Allianz", number: "AS-1"), path: "/a.pdf", category: "insurance", in: id)
        try await store.applyExtraction(fields("HUK", number: "H-2"), path: "/b.pdf", category: "insurance", in: id)
        let huk = try #require(try await store.entries(in: id).first { $0.fields.provider == "HUK" })
        try await store.setEntryChecked(true, id: huk.id, in: id)
        try await store.saveEntry(EmergencyEntry(category: nil, fields: fields("Dr. Müller", number: ""), origin: .manual), in: id)

        try await store.resetExtraction(in: id)

        #expect(Set(try await store.entries(in: id).map(\.fields.provider)) == ["HUK", "Dr. Müller"])
        #expect(try await store.items(in: id).allSatisfy { !$0.entriesExtracted })
    }

    @Test func checkedEntryIsNotFilledByLaterExtraction() async throws {
        let (dir, store, id) = try await makeStore()
        defer { dir.remove() }
        try await store.applyExtraction(fields("Allianz", number: "AS-1"), path: "/a.pdf", category: "insurance", in: id)
        let entry = try #require(try await store.entries(in: id).first)
        try await store.setEntryChecked(true, id: entry.id, in: id)

        var more = fields("Allianz", number: "AS-1")
        more.phone = "089 38000"
        try await store.applyExtraction(more, path: "/b.pdf", category: "insurance", in: id)

        let updated = try #require(try await store.entries(in: id).first)
        #expect(updated.fields.phone.isEmpty)
        #expect(updated.documents == ["/a.pdf", "/b.pdf"])
        #expect(updated.isChecked)
    }

    @Test func notesAndRemovedCategoriesRoundTrip() async throws {
        let (dir, store, id) = try await makeStore()
        defer { dir.remove() }
        try await store.setNotes("Testament liegt im Schreibtisch.", in: id)
        #expect(try await store.collection(id: id)?.notes == "Testament liegt im Schreibtisch.")
        #expect(try await store.collections().first?.acceptedCount == 3)

        try await store.saveEntry(EmergencyEntry(category: "taxes", fields: fields("Finanzamt", number: "123/456"), origin: .manual), in: id)
        try await store.setCategories(Array(EmergencyCategories.defaults.topLevel.prefix(2)), in: id)
        #expect(try await store.entries(in: id).first?.category == nil)
    }

    @Test func untouchedEntryFollowsDocumentToOtherCategory() async throws {
        let (dir, store, id) = try await makeStore()
        defer { dir.remove() }
        try await store.applyExtraction(fields("Finanzamt", number: "123/456"), path: "/a.pdf", category: "insurance", in: id)
        try await store.setCategory("taxes", paths: ["/a.pdf"], in: id)
        #expect(try await store.entries(in: id).first?.category == "taxes")
    }
}
