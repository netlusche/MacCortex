import Foundation
import Testing
@testable import MacCortex

@Suite("Vorschau")
struct PreviewTests {
    @Test func parsesPageLocations() {
        #expect(PassageLocation.pages(in: "Seite 3") == 3...3)
        #expect(PassageLocation.pages(in: "Seite 3–4") == 3...4)
        #expect(PassageLocation.pages(in: "Seite 12-15") == 12...15)
    }

    @Test func ignoresOtherLocations() {
        #expect(PassageLocation.pages(in: nil) == nil)
        #expect(PassageLocation.pages(in: "Folie 3") == nil)
        #expect(PassageLocation.pages(in: "Blatt 1, Zeilen 2–20") == nil)
        #expect(PassageLocation.pages(in: "Seite 3 – Einleitung") == nil)
        #expect(PassageLocation.pages(in: "Seite 0") == nil)
        #expect(PassageLocation.pages(in: "Seite 5–2") == nil)
        #expect(PassageLocation.pages(in: "Seitenzahlen") == nil)
    }

    @Test func parsesSlideLocations() {
        #expect(PassageLocation.numberedRange(in: "Folie 7–9", label: "Folie") == 7...9)
    }

    @Test func findsTermsCaseAndDiacriticInsensitive() {
        let text = "Die Kündigung der Kundigung – KÜNDIGUNG!"
        let ranges = TermMatcher.ranges(of: ["kündigung"], in: text)
        #expect(ranges.count == 3)
        #expect(ranges.map(\.location) == ranges.map(\.location).sorted())
        #expect((text as NSString).substring(with: ranges[0]) == "Kündigung")
    }

    @Test func respectsLimitAndEmptyTerms() {
        let text = String(repeating: "aa ", count: 50)
        #expect(TermMatcher.ranges(of: ["aa"], in: text, limit: 10).count == 10)
        #expect(TermMatcher.ranges(of: [""], in: text).isEmpty)
        #expect(TermMatcher.ranges(of: ["xyz"], in: text).isEmpty)
    }

    // MARK: Passage im Originaltext

    private let document = """
    Einleitung zum Vertrag.

    Die  Kündigung ist mit einer Frist
    von drei Monaten zum Ende des Versicherungsjahres möglich. Sie muss schriftlich erfolgen.
    Danach endet der Vertrag automatisch.

    Schlussbestimmungen folgen hier.
    """

    @Test func findsPassageAcrossDifferentWhitespace() throws {
        let passage = "Die Kündigung ist mit einer Frist von drei Monaten zum Ende des Versicherungsjahres möglich. Sie muss schriftlich erfolgen."
        let range = try #require(PassageFinder.range(of: passage, in: document))
        let found = (document as NSString).substring(with: range)
        #expect(found.hasPrefix("Die  Kündigung"))
        #expect(found.hasSuffix("schriftlich erfolgen."))
    }

    @Test func toleratesWordsMissingFromOriginal() throws {
        // Erste Wortfolge gibt es so nicht (z. B. Platzhalter aus der Bereinigung) – die nächste greift.
        let passage = "[Bild] [Bild] [Bild] [Bild] [Bild] [Bild] [Bild] [Bild] von drei Monaten zum Ende des Versicherungsjahres möglich. Sie muss"
        let range = try #require(PassageFinder.range(of: passage, in: document))
        #expect((document as NSString).substring(with: range).hasPrefix("von drei Monaten"))
    }

    @Test func returnsNilWhenPassageIsUnknown() {
        #expect(PassageFinder.range(of: "Völlig anderer Inhalt ohne jeden Bezug zum Dokument hier", in: document) == nil)
        #expect(PassageFinder.range(of: "", in: document) == nil)
    }

    @Test func handlesShortPassagesAndRegexCharacters() throws {
        let text = "Preis (netto): 12,50 € [inkl. Versand?]"
        let range = try #require(PassageFinder.range(of: "(netto): 12,50 € [inkl.", in: text))
        #expect((text as NSString).substring(with: range) == "(netto): 12,50 € [inkl.")
    }
}

