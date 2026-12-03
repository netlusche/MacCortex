import Foundation

/// Inhalt der Notfall-Übersicht im Export – unabhängig vom Ausgabeformat (HTML, Markdown, PDF).
///
/// Dokumente liegen im Paket in nummerierten Ordnern je Kategorie, z. B.
/// „Dokumente/01 Versicherungen/02 Hausrat & Wohngebäude/Police.pdf“. Was direkt in einer Hauptkategorie liegt
/// („Allgemein“), kommt in ihren Ordner. Leere und nicht zutreffende Kategorien bekommen keinen Ordner.
/// Enthält bewusst keine ursprünglichen Ordnerpfade: Die Übersicht wird weitergegeben.
struct EmergencyOverviewDocument: Sendable, Equatable {
    struct Document: Sendable, Equatable {
        let fileName: String
        /// Pfad der Kopie im Paket, relativ zur Übersicht.
        let packagePath: String
    }

    struct Field: Sendable, Equatable {
        let label: String
        let value: String
    }

    struct Entry: Sendable, Equatable {
        let title: String
        let fields: [Field]
        /// Automatisch übernommen und noch nicht als „geprüft“ markiert.
        let isUnchecked: Bool
        let documents: [Document]
    }

    /// Eine Unterkategorie (mit Zwischenüberschrift) oder – ohne Überschrift – die ganze Hauptkategorie.
    struct Group: Sendable, Equatable {
        let title: String?
        let entries: [Entry]
        /// Dokumente, die zu keinem Eintrag gehören.
        let documents: [Document]
    }

    struct Section: Sendable, Equatable {
        let title: String
        let groups: [Group]
    }

    let title: String
    let createdAt: Date
    let notes: String
    let sections: [Section]
    let documentCount: Int
    /// Zutreffende Kategorien ohne Dokumente und Einträge („Versicherungen › Unfall“).
    let missingCategories: [String]
    /// Abgewählte Kategorien („Trifft nicht zu“).
    let notApplicable: [String]

    var uncheckedCount: Int {
        sections.flatMap(\.groups).flatMap(\.entries).filter(\.isUnchecked).count
    }

    var hasAutomaticEntries: Bool { automaticEntryCount > 0 }
    let automaticEntryCount: Int

    static var otherFolderTitle: String { String(localized: "No Category") }

    /// Baut Übersicht und Paketpfade aus Kategorien, aufgenommenen (vorhandenen) Dokumenten und Einträgen.
    /// - Returns: die Übersicht und den Paketpfad je Dokumentpfad (Reihenfolge wie `items`).
    static func make(
        collection: DocumentCollection,
        categories: [EmergencyCategory],
        items: [CollectionItem],
        entries: [EmergencyEntry],
        createdAt: Date = .now
    ) -> (document: EmergencyOverviewDocument, packagePaths: [String: String]) {
        let keys = Set(categories.map(\.key))
        func folderKey(_ item: CollectionItem) -> String? { item.category.flatMap { keys.contains($0) ? $0 : nil } }

        // 1. Ordner je Kategorie mit Dokumenten – durchnummeriert in der Reihenfolge der Checkliste.
        let withDocuments = Set(items.compactMap(folderKey))
        var folders: [String: String] = [:]  // Kategorie → Ordner im Paket
        var number = 0
        for parent in categories.topLevel {
            let children = categories.children(of: parent.key).filter { withDocuments.contains($0.key) }
            guard withDocuments.contains(parent.key) || !children.isEmpty else { continue }
            number += 1
            let parentFolder = CollectionOverview.documentsFolder + "/" + numbered(number, parent.title)
            folders[parent.key] = parentFolder
            for (offset, child) in children.enumerated() {
                folders[child.key] = parentFolder + "/" + numbered(offset + 1, child.title)
            }
        }
        let otherFolder = CollectionOverview.documentsFolder + "/" + numbered(number + 1, otherFolderTitle)

        // 2. Eindeutige Dateinamen je Ordner (NFC, wie bei Themenmappen).
        var byFolder: [String: [CollectionItem]] = [:]
        var folderOrder: [String] = []
        for item in items {
            let folder = folderKey(item).flatMap { folders[$0] } ?? otherFolder
            if byFolder[folder] == nil { folderOrder.append(folder) }
            byFolder[folder, default: []].append(item)
        }
        var packagePaths: [String: String] = [:]
        for folder in folderOrder {
            let group = byFolder[folder] ?? []
            let names = CollectionOverview.packageFileNames(
                for: group.map { $0.fileName.precomposedStringWithCanonicalMapping }
            )
            for (item, name) in zip(group, names) { packagePaths[item.path] = folder + "/" + name }
        }
        func document(_ path: String) -> Document? {
            guard let packagePath = packagePaths[path] else { return nil }
            return Document(fileName: (packagePath as NSString).lastPathComponent, packagePath: packagePath)
        }

        // 3. Einträge und übrige Dokumente je (Unter-)Kategorie.
        let shownEntries = entries.filter { !$0.fields.isEmpty || $0.documents.contains { packagePaths[$0] != nil } }
        let linked = Set(shownEntries.flatMap(\.documents))
        func entry(_ value: EmergencyEntry) -> Entry {
            Entry(
                title: value.displayTitle,
                fields: EmergencyField.allCases.compactMap { field in
                    guard field != .title, field != .provider else { return nil }
                    let text = value.fields[keyPath: field.keyPath].trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? nil : Field(label: field.label, value: text)
                },
                isUnchecked: value.origin == .automatic && !value.isChecked,
                documents: value.documents.compactMap(document)
            )
        }
        func group(title: String?, matches: (String?) -> Bool) -> Group {
            Group(
                title: title,
                entries: shownEntries.filter { matches($0.category) }.map(entry),
                documents: items.filter { !linked.contains($0.path) && matches(folderKey($0)) }
                    .compactMap { document($0.path) }
            )
        }

        var sections: [Section] = []
        var missing: [String] = []
        var notApplicable: [String] = []
        // Aufgenommene Dokumente bleiben sichtbar, auch in einer Kategorie, die inzwischen „nicht zutrifft“.
        for parent in categories.topLevel {
            let children = categories.children(of: parent.key)
            let groups: [Group]
            if children.isEmpty {
                groups = [group(title: nil) { $0 == parent.key }]
            } else {
                groups = children.map { child in group(title: child.title) { $0 == child.key } }
                    + [group(title: EmergencyCategories.generalTitle) { $0 == parent.key }]
            }
            let filled = groups.filter { !$0.entries.isEmpty || !$0.documents.isEmpty }
            if filled.isEmpty {
                if parent.isApplicable { missing.append(parent.title) } else { notApplicable.append(parent.title) }
                continue
            }
            sections.append(Section(title: parent.title, groups: filled))
            guard parent.isApplicable else { continue }
            for child in children where !filled.contains(where: { $0.title == child.title }) {
                let title = categories.pathTitle(of: child.key) ?? child.title
                if child.isApplicable { missing.append(title) } else { notApplicable.append(title) }
            }
        }
        let other = group(title: nil) { key in key.map { !keys.contains($0) } ?? true }
        if !other.entries.isEmpty || !other.documents.isEmpty {
            sections.append(Section(title: otherFolderTitle, groups: [other]))
        }

        let document = EmergencyOverviewDocument(
            title: collection.name,
            createdAt: createdAt,
            notes: collection.notes.trimmingCharacters(in: .whitespacesAndNewlines),
            sections: sections,
            documentCount: items.count,
            missingCategories: missing,
            notApplicable: notApplicable,
            automaticEntryCount: shownEntries.filter { $0.origin == .automatic }.count
        )
        return (document, packagePaths)
    }

    /// „01 Versicherungen“ – Name ohne Zeichen, die in Ordnernamen stören.
    static func numbered(_ number: Int, _ title: String) -> String {
        String(format: "%02d ", number) + folderName(title)
    }

    static func folderName(_ title: String) -> String {
        let cleaned = CollectionsController.fileSafeName(title)
        return String(cleaned.prefix(60)).trimmingCharacters(in: .whitespaces)
    }
}
