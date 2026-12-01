import Foundation

/// `.pptx`: ein Abschnitt pro Folie in Präsentationsreihenfolge, inklusive Sprechernotizen.
struct PowerPointExtractor: DocumentExtractor {
    func extract(from url: URL) throws -> ExtractedDocument {
        try extract(from: try ZipArchive(url: url))
    }

    func extract(from zip: ZipArchive) throws -> ExtractedDocument {
        var sections: [DocumentSection] = []
        for (index, slidePath) in try slidePaths(in: zip).enumerated() {
            try Task.checkCancellation()
            let shapes = try ShapeTextParser.shapes(in: zip.data(for: slidePath))
            let title = shapes.first { $0.isTitle }?.text
            let body = shapes.filter { !$0.isTitle && !$0.isMetadata }.map(\.text).joined(separator: "\n")
            let notes = try notesText(for: slidePath, in: zip)
            sections.append(.slide(
                number: index + 1,
                title: title?.normalizedForIndexing.nilIfEmpty,
                body: body.normalizedForIndexing,
                notes: notes?.normalizedForIndexing.nilIfEmpty
            ))
        }
        return ExtractedDocument(sections: sections, method: "PowerPoint-XML")
    }

    /// Folienreihenfolge aus `presentation.xml`; Fallback: numerisch nach Dateiname.
    private func slidePaths(in zip: ZipArchive) throws -> [String] {
        let presentation = "ppt/presentation.xml"
        if zip.contains(presentation) {
            let relationships = try XMLSupport.relationships(in: zip, for: presentation)
            let delegate = SlideListParser()
            try XMLSupport.parse(try zip.data(for: presentation), delegate: delegate)
            let paths = delegate.relationshipIDs.compactMap { id in
                relationships[id].map { XMLSupport.resolve(target: $0.target, relativeTo: presentation) }
            }.filter(zip.contains)
            if !paths.isEmpty { return paths }
        }
        return zip.entryNames
            .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private func notesText(for slidePath: String, in zip: ZipArchive) throws -> String? {
        let relationships = try XMLSupport.relationships(in: zip, for: slidePath)
        guard let notes = relationships.values.first(where: { $0.type.hasSuffix("/notesSlide") }) else { return nil }
        let notesPath = XMLSupport.resolve(target: notes.target, relativeTo: slidePath)
        guard zip.contains(notesPath) else { return nil }
        let shapes = try ShapeTextParser.shapes(in: zip.data(for: notesPath))
        return shapes.filter { !$0.isMetadata && !$0.isTitle }.map(\.text).joined(separator: "\n")
    }
}

// MARK: - XML-Parser

private final class SlideListParser: NSObject, XMLParserDelegate {
    var relationshipIDs: [String] = []

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "sldId", let id = XMLSupport.attribute(attributeDict, "id", prefixed: true) {
            relationshipIDs.append(id)
        }
    }
}

/// Sammelt den Text je Form (`p:sp`, `p:graphicFrame`) samt Platzhalter-Typ.
final class ShapeTextParser: NSObject, XMLParserDelegate {
    struct Shape {
        var placeholderType: String?
        var text: String

        var isTitle: Bool { ["title", "ctrTitle"].contains(placeholderType ?? "") }
        /// Foliennummer, Datum, Kopf-/Fußzeile, Folienbild in Notizen.
        var isMetadata: Bool { ["sldNum", "dt", "hdr", "ftr", "sldImg"].contains(placeholderType ?? "") }
    }

    private static let drawingML = "http://schemas.openxmlformats.org/drawingml/2006/main"

    private(set) var shapes: [Shape] = []
    private var current: Shape?
    private var depth = 0
    private var inText = false

    static func shapes(in data: Data) throws -> [Shape] {
        let parser = ShapeTextParser()
        try XMLSupport.parse(data, delegate: parser)
        return parser.shapes.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "sp" || elementName == "graphicFrame" {
            if current == nil { current = Shape(placeholderType: nil, text: "") }
            depth += 1
            return
        }
        guard current != nil else { return }
        if elementName == "ph" {
            current?.placeholderType = attributeDict["type"] ?? "body"
        } else if namespaceURI == Self.drawingML {
            switch elementName {
            case "t": inText = true
            case "br": current?.text += "\n"
            default: break
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { current?.text += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "sp" || elementName == "graphicFrame" {
            depth -= 1
            if depth == 0, let shape = current {
                shapes.append(shape)
                current = nil
            }
            return
        }
        guard namespaceURI == Self.drawingML else { return }
        switch elementName {
        case "t": inText = false
        case "p": current?.text += "\n"
        case "tc": current?.text += " | "
        default: break
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
