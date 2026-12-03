import Foundation

/// Kleine Helfer für die XML-Teile von Office- und OpenDocument-Dateien.
enum XMLSupport {
    /// Attribut über den lokalen Namen finden (Präfixe wie `r:` oder `table:` werden ignoriert).
    /// `prefixed: true` verlangt ein Präfix – nötig, wo `id` und `r:id` nebeneinander stehen.
    static func attribute(_ attributes: [String: String], _ localName: String, prefixed: Bool = false) -> String? {
        if !prefixed, let value = attributes[localName] { return value }
        return attributes.first { $0.key.hasSuffix(":" + localName) }?.value
    }

    /// Parst die Daten mit `delegate`; Namespaces werden aufgelöst (`elementName` = lokaler Name).
    static func parse(_ data: Data, delegate: XMLParserDelegate) throws {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else {
            throw ExtractionError.corrupt(parser.parserError?.localizedDescription ?? String(localized: "Invalid XML"))
        }
    }

    /// Löst ein Relationship-Ziel relativ zum Ordner des Quell-Parts auf.
    static func resolve(target: String, relativeTo partPath: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var components = partPath.split(separator: "/").map(String.init)
        components.removeLast()
        for component in target.split(separator: "/") {
            switch component {
            case "..": if !components.isEmpty { components.removeLast() }
            case ".": continue
            default: components.append(String(component))
            }
        }
        return components.joined(separator: "/")
    }

    /// `ppt/slides/slide1.xml` → `ppt/slides/_rels/slide1.xml.rels`
    static func relationshipsPath(for partPath: String) -> String {
        var components = partPath.split(separator: "/").map(String.init)
        let file = components.removeLast()
        return (components + ["_rels", file + ".rels"]).joined(separator: "/")
    }

    struct Relationship {
        let type: String
        let target: String
    }

    /// Liest eine `.rels`-Datei; Schlüssel ist die Relationship-ID.
    static func relationships(in zip: ZipArchive, for partPath: String) throws -> [String: Relationship] {
        let path = relationshipsPath(for: partPath)
        guard zip.contains(path) else { return [:] }
        let delegate = RelationshipsParser()
        try parse(try zip.data(for: path), delegate: delegate)
        return delegate.relationships
    }

    private final class RelationshipsParser: NSObject, XMLParserDelegate {
        var relationships: [String: Relationship] = [:]

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            guard elementName == "Relationship",
                  let id = attributeDict["Id"], let target = attributeDict["Target"] else { return }
            relationships[id] = Relationship(type: attributeDict["Type"] ?? "", target: target)
        }
    }
}
