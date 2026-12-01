import Foundation
import Testing
@testable import MacCortex

@Suite("ZIP-Leser")
struct ZipArchiveTests {
    @Test func readsDeflatedAndStoredEntries() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let long = String(repeating: "Wissensnetz äöü ", count: 200)
        let zip = try dir.makeZip(named: "t.zip", files: ["a/long.txt": long, "short.txt": "kurz"], stored: ["short.txt"])

        let archive = try ZipArchive(url: zip)
        #expect(archive.entryNames.contains("a/long.txt"))
        #expect(try archive.string(for: "a/long.txt") == long)
        #expect(try archive.string(for: "short.txt") == "kurz")
    }

    @Test func rejectsNonZipData() {
        #expect(throws: ExtractionError.self) {
            try ZipArchive(data: Data("kein zip, nur Text".utf8))
        }
    }
}

@Suite("PowerPoint")
struct PowerPointTests {
    private func slide(title: String, body: String) -> String {
        """
        <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:cSld><p:spTree>
        <p:sp><p:nvSpPr><p:nvPr><p:ph type="title"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>\(title)</a:t></a:r></a:p></p:txBody></p:sp>
        <p:sp><p:nvSpPr><p:nvPr><p:ph idx="1"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>\(body)</a:t></a:r></a:p><a:p><a:r><a:t>Zweite Zeile</a:t></a:r></a:p></p:txBody></p:sp>
        </p:spTree></p:cSld></p:sld>
        """
    }

    @Test func readsSlidesInPresentationOrderWithNotes() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let rels = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let files: [String: String] = [
            "ppt/presentation.xml": """
                <p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:r="\(rels)">
                <p:sldIdLst><p:sldId id="256" r:id="rId3"/><p:sldId id="257" r:id="rId2"/></p:sldIdLst></p:presentation>
                """,
            "ppt/_rels/presentation.xml.rels": """
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
                <Relationship Id="rId2" Type="\(rels)/slide" Target="slides/slide1.xml"/>
                <Relationship Id="rId3" Type="\(rels)/slide" Target="slides/slide2.xml"/></Relationships>
                """,
            "ppt/slides/slide1.xml": slide(title: "Zweite Folie", body: "Inhalt B"),
            "ppt/slides/slide2.xml": slide(title: "Erste Folie", body: "Inhalt A"),
            "ppt/slides/_rels/slide2.xml.rels": """
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
                <Relationship Id="rId9" Type="\(rels)/notesSlide" Target="../notesSlides/notesSlide7.xml"/></Relationships>
                """,
            "ppt/notesSlides/notesSlide7.xml": """
                <p:notes xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:cSld><p:spTree>
                <p:sp><p:nvSpPr><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>Sprechernotiz</a:t></a:r></a:p></p:txBody></p:sp>
                <p:sp><p:nvSpPr><p:nvPr><p:ph type="sldNum"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>1</a:t></a:r></a:p></p:txBody></p:sp>
                </p:spTree></p:cSld></p:notes>
                """
        ]
        let url = try dir.makeZip(named: "deck.pptx", files: files)
        let document = try PowerPointExtractor().extract(from: url)

        #expect(document.sections == [
            .slide(number: 1, title: "Erste Folie", body: "Inhalt A\nZweite Zeile", notes: "Sprechernotiz"),
            .slide(number: 2, title: "Zweite Folie", body: "Inhalt B\nZweite Zeile", notes: nil)
        ])
    }
}

@Suite("Tabellen")
struct SpreadsheetTests {
    @Test func readsExcelSheetsWithSharedStringsAndGaps() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let rels = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let files: [String: String] = [
            "xl/workbook.xml": """
                <workbook xmlns="\(main)" xmlns:r="\(rels)"><sheets>
                <sheet name="Umsätze" sheetId="1" r:id="rId1"/></sheets></workbook>
                """,
            "xl/_rels/workbook.xml.rels": """
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
                <Relationship Id="rId1" Type="\(rels)/worksheet" Target="/xl/worksheets/sheet1.xml"/></Relationships>
                """,
            "xl/sharedStrings.xml": """
                <sst xmlns="\(main)"><si><t>Jahr</t></si><si><r><t>Um</t></r><r><t>satz</t></r></si><si><t>Notiz</t></si></sst>
                """,
            "xl/worksheets/sheet1.xml": """
                <worksheet xmlns="\(main)"><sheetData>
                <row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="D1" t="s"><v>2</v></c></row>
                <row r="2"><c r="A2"><v>2024</v></c><c r="B2"><v>1234.5</v></c><c r="D2" t="inlineStr"><is><t>gut</t></is></c></row>
                <row r="3"><c r="A3" t="b"><v>1</v></c></row>
                <row r="4"></row>
                </sheetData></worksheet>
                """
        ]
        let url = try dir.makeZip(named: "t.xlsx", files: files)
        let document = try ExcelExtractor().extract(from: url)

        #expect(document.sections == [
            .table(sheet: "Umsätze", rows: [["Jahr", "Umsatz", "", "Notiz"], ["2024", "1234.5", "", "gut"], ["WAHR"]])
        ])
        #expect(ExcelExtractor.columnIndex(fromReference: "AB12") == 27)
    }

    @Test func readsOpenDocumentWithRepeatedCells() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let content = """
            <office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"
              xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">
            <office:body><office:spreadsheet><table:table table:name="Kosten">
            <table:table-row><table:table-cell><text:p>Posten</text:p></table:table-cell><table:table-cell><text:p>Betrag</text:p></table:table-cell>
              <table:table-cell table:number-columns-repeated="16380"/></table:table-row>
            <table:table-row><table:table-cell><text:p>Miete<office:annotation><text:p>geheim</text:p></office:annotation></text:p></table:table-cell>
              <table:table-cell><text:p>900</text:p></table:table-cell></table:table-row>
            <table:table-row table:number-rows-repeated="1048570"><table:table-cell table:number-columns-repeated="1024"/></table:table-row>
            </table:table></office:spreadsheet></office:body></office:document-content>
            """
        let url = try dir.makeZip(named: "t.ods", files: ["content.xml": content])
        let document = try OpenDocumentSpreadsheetExtractor().extract(from: url)
        #expect(document.sections == [.table(sheet: "Kosten", rows: [["Posten", "Betrag"], ["Miete", "900"]])])
    }
}

@Suite("Spotlight")
struct SpotlightParsingTests {
    @Test func parsesTextContentWithEscapes() {
        let output = #"""
        {
            "kMDItemTitle" = "x";
            kMDItemTextContent = "Stra\U00dfe \"Zitat\"\nZeile 2 \U00e4\U00f6\U00fc";
            kMDItemVersion = 1;
        }
        """#
        #expect(SpotlightExtractor.textContent(fromImporterOutput: output) == "Straße \"Zitat\"\nZeile 2 äöü")
    }

    @Test func returnsNilWithoutTextContent() {
        #expect(SpotlightExtractor.textContent(fromImporterOutput: "{ kMDItemTitle = \"x\"; }") == nil)
    }

    @Test func removesEmbeddedMediaFileNames() {
        let text = "Kultur\nMauritius - 03 - Kultur.jpeg\nmt-2B03.jpg\nDas Bild.png zeigt einen Strand\nPreview.PDF"
        #expect(SpotlightExtractor.removingMediaFileNames(text) == "Kultur\nDas Bild.png zeigt einen Strand")
    }

    @Test func manualUnescapeHandlesSurrogates() {
        #expect(SpotlightExtractor.manualUnescape(#"A\Ud83d\Ude00 B\nC"#) == "A😀 B\nC")
    }
}

@Suite("Bordmittel-Extraktion")
struct NativeExtractionTests {
    @Test(arguments: ["docx", "doc", "odt", "rtf"])
    func readsWordLikeFormats(format: String) throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = try dir.makeDocument("Erster Absatz über Ölpreise.\n\nZweiter Absatz.", format: format, named: "t.\(format)")
        let kind = try #require(DocumentKind(url: url))
        let document = try DocumentExtraction().extract(url: url, kind: kind)
        #expect(document.allText.contains("Ölpreise"))
        #expect(document.allText.contains("Zweiter Absatz"))
    }

    @Test func readsPDFPerPage() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = try dir.makePDF(pages: ["Seite eins Inhalt", "Seite zwei Inhalt"], named: "t.pdf")
        let document = try PDFExtractor().extract(from: url)
        #expect(document.sections.count == 2)
        if case .prose(let location, let text) = document.sections[1] {
            #expect(location == "Seite 2")
            #expect(text.contains("zwei"))
        } else {
            Issue.record("Abschnitt ist kein Fließtext")
        }
    }

    @Test func rejectsBrokenPDF() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = try dir.write("kein pdf", to: "kaputt.pdf")
        #expect(throws: ExtractionError.self) { try PDFExtractor().extract(from: url) }
    }

    @Test func splitsMarkdownAtHeadings() {
        let sections = PlainTextExtractor.markdownSections("Intro\n# Kapitel A\nText A\n```\n# kein Titel\n```\n## Kapitel B\nText B")
        #expect(sections.count == 3)
        #expect(sections[1] == .prose(location: "Kapitel A", text: "# Kapitel A\nText A\n```\n# kein Titel\n```"))
        #expect(sections[2] == .prose(location: "Kapitel B", text: "## Kapitel B\nText B"))
    }

    @Test func readsRTFDisguisedAsDoc() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let rtf = try dir.makeDocument("Übergabeprotokoll für die Wohnung.", format: "rtf", named: "echt.rtf")
        let disguised = dir.url.appending(path: "getarnt.doc")
        try FileManager.default.copyItem(at: rtf, to: disguised)

        let text = try DocumentExtraction().extract(url: disguised, kind: .doc).allText
        #expect(text.contains("Übergabeprotokoll für die Wohnung."))
        #expect(!text.contains("\\rtf"))
    }

    @Test func replacesEmbeddedImagesAndDropsLongBlobs() {
        let base64 = String(repeating: "iVBORw0KGgoAAAANSUhEUgAAB", count: 400)
        let markdown = "# Titel\n![Image](data:image/png;base64,\(base64)=)\nText danach.\n"
            + "Anhang: data:application/pdf;base64,\(base64)\n"
            + "Hash: " + String(repeating: "a1b2c3d4", count: 40) + " Ende"
        let cleaned = markdown.normalizedForIndexing
        #expect(cleaned.contains("![Image]([Bild])"))
        #expect(cleaned.contains("Anhang: [Daten]"))
        #expect(cleaned.contains("Hash:  Ende"))
        #expect(cleaned.count < 120)
    }

    @Test func keepsNormalTextAndShortURLs() {
        let text = "Siehe https://example.com/pfad?x=1 und den Abschnitt „Qualitätsmanagement“. " + String(repeating: "Wort ", count: 100)
        #expect(text.normalizedForIndexing == text.trimmingCharacters(in: .whitespaces))
    }

    @Test func readsWindows1252Text() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = dir.url.appending(path: "alt.txt")
        try "Grüße aus Köln".data(using: .windowsCP1252)!.write(to: url)
        #expect(try PlainTextExtractor(isMarkdown: false).extract(from: url).allText == "Grüße aus Köln")
    }
}
