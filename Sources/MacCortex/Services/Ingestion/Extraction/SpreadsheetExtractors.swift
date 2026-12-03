import Foundation

/// Gemeinsame Grenzen für Tabellen, damit riesige Blätter den Index nicht fluten.
enum SpreadsheetLimits {
    static let maxColumns = 100
    static let maxRowsPerSheet = 5_000

    /// Entfernt leere Zellen am Zeilenende; `nil` bei komplett leerer Zeile.
    static func trimmed(_ row: [String]) -> [String]? {
        var row = row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        while let last = row.last, last.isEmpty { row.removeLast() }
        return row.isEmpty ? nil : row
    }

    /// Zahlen kompakt darstellen (`1234`, `0.3`), Rest unverändert.
    static func formatNumber(_ raw: String) -> String {
        guard let value = Double(raw), value.isFinite else { return raw }
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return String(format: "%.10g", value)
    }
}

// MARK: - Excel (.xlsx)

struct ExcelExtractor: DocumentExtractor {
    func extract(from url: URL) throws -> ExtractedDocument {
        try extract(from: try ZipArchive(url: url))
    }

    func extract(from zip: ZipArchive) throws -> ExtractedDocument {
        let workbookPath = "xl/workbook.xml"
        guard zip.contains(workbookPath) else { throw ExtractionError.corrupt(String(localized: "workbook.xml missing")) }

        let sharedStrings = try loadSharedStrings(zip)
        let relationships = try XMLSupport.relationships(in: zip, for: workbookPath)
        let workbook = WorkbookParser()
        try XMLSupport.parse(try zip.data(for: workbookPath), delegate: workbook)

        var sections: [DocumentSection] = []
        for sheet in workbook.sheets {
            try Task.checkCancellation()
            guard let relationship = relationships[sheet.relationshipID] else { continue }
            let path = XMLSupport.resolve(target: relationship.target, relativeTo: workbookPath)
            guard zip.contains(path) else { continue }
            let parser = WorksheetParser(sharedStrings: sharedStrings)
            try XMLSupport.parse(try zip.data(for: path), delegate: parser)
            if !parser.rows.isEmpty {
                sections.append(.table(sheet: sheet.name, rows: parser.rows))
            }
        }
        return ExtractedDocument(sections: sections, method: "Excel-XML")
    }

    private func loadSharedStrings(_ zip: ZipArchive) throws -> [String] {
        let path = "xl/sharedStrings.xml"
        guard zip.contains(path) else { return [] }
        let parser = SharedStringsParser()
        try XMLSupport.parse(try zip.data(for: path), delegate: parser)
        return parser.strings
    }

    /// `"AB12"` → 27 (0-basiert)
    static func columnIndex(fromReference reference: String) -> Int? {
        var index = 0
        var hasLetters = false
        for scalar in reference.unicodeScalars {
            guard (65...90).contains(scalar.value) || (97...122).contains(scalar.value) else { break }
            index = index * 26 + Int((scalar.value & ~0x20) - 64)
            hasLetters = true
        }
        return hasLetters ? index - 1 : nil
    }
}

private final class WorkbookParser: NSObject, XMLParserDelegate {
    struct Sheet { let name: String; let relationshipID: String }
    var sheets: [Sheet] = []

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        guard elementName == "sheet",
              let name = attributeDict["name"],
              let id = XMLSupport.attribute(attributeDict, "id", prefixed: true) else { return }
        sheets.append(Sheet(name: name, relationshipID: id))
    }
}

private final class SharedStringsParser: NSObject, XMLParserDelegate {
    var strings: [String] = []
    private var current = ""
    private var inItem = false
    private var inText = false
    private var phoneticDepth = 0

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "si": inItem = true; current = ""
        case "rPh": phoneticDepth += 1
        case "t": inText = inItem && phoneticDepth == 0
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { current += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "si": strings.append(current); inItem = false
        case "rPh": phoneticDepth -= 1
        case "t": inText = false
        default: break
        }
    }
}

private final class WorksheetParser: NSObject, XMLParserDelegate {
    private let sharedStrings: [String]
    private(set) var rows: [[String]] = []

    private var row: [String] = []
    private var cellColumn = 0
    private var cellType = ""
    private var cellValue = ""
    private var capture = false
    private var nextColumn = 0

    init(sharedStrings: [String]) {
        self.sharedStrings = sharedStrings
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "row":
            row = []
            nextColumn = 0
        case "c":
            cellColumn = attributeDict["r"].flatMap(ExcelExtractor.columnIndex(fromReference:)) ?? nextColumn
            cellType = attributeDict["t"] ?? "n"
            cellValue = ""
        case "v", "t":
            capture = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capture { cellValue += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "v", "t":
            capture = false
        case "c":
            nextColumn = cellColumn + 1
            guard cellColumn < SpreadsheetLimits.maxColumns else { return }
            if row.count <= cellColumn {
                row.append(contentsOf: Array(repeating: "", count: cellColumn - row.count + 1))
            }
            row[cellColumn] = resolvedValue()
        case "row":
            if rows.count < SpreadsheetLimits.maxRowsPerSheet, let trimmed = SpreadsheetLimits.trimmed(row) {
                rows.append(trimmed)
            }
        default:
            break
        }
    }

    private func resolvedValue() -> String {
        switch cellType {
        case "s":
            guard let index = Int(cellValue), sharedStrings.indices.contains(index) else { return "" }
            return sharedStrings[index]
        case "b":
            return cellValue == "1" ? "WAHR" : "FALSCH"
        case "str", "inlineStr", "e":
            return cellValue
        default:
            return SpreadsheetLimits.formatNumber(cellValue)
        }
    }
}

// MARK: - OpenDocument Tabelle (.ods)

struct OpenDocumentSpreadsheetExtractor: DocumentExtractor {
    func extract(from url: URL) throws -> ExtractedDocument {
        try extract(from: try ZipArchive(url: url))
    }

    func extract(from zip: ZipArchive) throws -> ExtractedDocument {
        guard zip.contains("content.xml") else { throw ExtractionError.corrupt(String(localized: "content.xml missing")) }
        let parser = OpenDocumentTableParser()
        try XMLSupport.parse(try zip.data(for: "content.xml"), delegate: parser)
        let sections = parser.sheets.filter { !$0.rows.isEmpty }.map { DocumentSection.table(sheet: $0.name, rows: $0.rows) }
        return ExtractedDocument(sections: sections, method: "OpenDocument-XML")
    }
}

private final class OpenDocumentTableParser: NSObject, XMLParserDelegate {
    struct Sheet { var name: String; var rows: [[String]] }

    /// Leere Zeilen/Spalten werden in ODS oft mit riesigen Wiederholungszahlen kodiert.
    private static let maxRowRepeat = 10

    private(set) var sheets: [Sheet] = []
    private var row: [String] = []
    private var rowRepeat = 1
    private var cellRepeat = 1
    private var cellText = ""
    private var paragraphCount = 0
    private var inCell = false
    private var annotationDepth = 0

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "table":
            sheets.append(Sheet(name: XMLSupport.attribute(attributeDict, "name") ?? "Tabelle \(sheets.count + 1)", rows: []))
        case "table-row":
            row = []
            rowRepeat = Int(XMLSupport.attribute(attributeDict, "number-rows-repeated") ?? "") ?? 1
        case "table-cell", "covered-table-cell":
            inCell = true
            cellText = ""
            paragraphCount = 0
            cellRepeat = Int(XMLSupport.attribute(attributeDict, "number-columns-repeated") ?? "") ?? 1
        case "annotation":
            annotationDepth += 1
        case "p" where inCell && annotationDepth == 0:
            if paragraphCount > 0 { cellText += "\n" }
            paragraphCount += 1
        case "s" where inCell && annotationDepth == 0:
            let count = Int(XMLSupport.attribute(attributeDict, "c") ?? "") ?? 1
            cellText += String(repeating: " ", count: min(count, 20))
        case "tab" where inCell && annotationDepth == 0:
            cellText += "\t"
        case "line-break" where inCell && annotationDepth == 0:
            cellText += "\n"
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inCell && annotationDepth == 0 { cellText += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "annotation":
            annotationDepth -= 1
        case "table-cell", "covered-table-cell":
            inCell = false
            let available = SpreadsheetLimits.maxColumns - row.count
            if available > 0 {
                row.append(contentsOf: Array(repeating: cellText, count: min(cellRepeat, available)))
            }
        case "table-row":
            guard !sheets.isEmpty, let trimmed = SpreadsheetLimits.trimmed(row) else { return }
            for _ in 0..<min(rowRepeat, Self.maxRowRepeat) where sheets[sheets.count - 1].rows.count < SpreadsheetLimits.maxRowsPerSheet {
                sheets[sheets.count - 1].rows.append(trimmed)
            }
        default:
            break
        }
    }
}
