import Foundation

/// Art einer Mappe.
enum CollectionKind: String, Sendable {
    /// Themenmappe: ein frei gewähltes Thema.
    case topic
    /// Notfallmappe: wichtige persönliche Dokumente, nach Kategorien geordnet.
    case emergency
}

/// Eine Mappe: gesammelte Dokumente zu einem Thema.
struct DocumentCollection: Sendable, Identifiable, Equatable, Hashable {
    let id: Int64
    var name: String
    var kind: CollectionKind
    /// Wonach gesucht wird, z. B. „Agiles Projektmanagement, Scrum, Kanban“.
    var topic: String
    var createdAt: Date
    var updatedAt: Date
    var lastRefresh: Date?
    /// Themen-Zusammenfassung für die Übersicht (automatisch erstellt, bearbeitbar).
    var summary: TopicSummary? = nil
    /// Zusammenfassung in die Übersichtsdatei aufnehmen.
    var includeSummary = true
    /// Notfallmappe: „Wichtige Hinweise“ – z. B. wo das Original-Testament liegt.
    var notes = ""
}

/// Zusammenfassung mit Quellenverweisen [n]. Die Nummern beziehen sich auf `sources` (Pfade, 1-basiert) –
/// so lassen sie sich neu vergeben, wenn sich die Dokumente der Mappe ändern.
struct TopicSummary: Sendable, Equatable, Hashable {
    var text: String
    var sources: [String]
    var isEdited: Bool
    var createdAt: Date
}

/// Entscheidung des Nutzers zu einem Dokument.
enum CollectionItemStatus: String, Sendable, CaseIterable {
    /// Gefunden, noch nicht geprüft.
    case suggested
    /// In der Mappe.
    case accepted
    /// Bewusst ausgeschlossen – taucht auch nach einer Aktualisierung nicht wieder als Vorschlag auf.
    case rejected
}

/// Ein Dokument in einer Mappe (oder ein Vorschlag dafür).
struct CollectionItem: Sendable, Identifiable, Equatable {
    var path: String
    var status: CollectionItemStatus
    /// Beste Bedeutungs-Ähnlichkeit zum Thema.
    var score: Float
    /// Fundstelle der besten Stelle, z. B. „Seite 4“.
    var location: String?
    /// Text der besten Stelle.
    var passage: String
    /// Enthält Begriffe des Themas wörtlich.
    var isKeywordMatch: Bool
    /// Bei der letzten Aktualisierung neu hinzugekommen.
    var isNew: Bool
    var addedAt: Date
    /// Identische Kopien derselben Datei an anderen Orten (gleicher Inhalt).
    var copies: [String] = []
    /// Kurzbeschreibung für die Übersicht (1–2 Sätze).
    var description: String? = nil
    /// Vom Nutzer geschrieben oder geändert – wird nie automatisch überschrieben.
    var descriptionEdited = false
    /// Notfallmappe: Schlüssel der Kategorie (`EmergencyCategory.key`); nil = ohne Kategorie.
    var category: String? = nil
    /// Kategorie vom Nutzer gewählt – eine Aktualisierung ändert sie nicht mehr.
    var categoryEdited = false
    /// Nur über den Ordner- oder Dateinamen gefunden (z. B. „Versicherungen“), nicht über den Inhalt.
    var folderMatch: String? = nil
    /// Notfallmappe: Angaben wurden schon ausgelesen (auch wenn kein Eintrag daraus wurde).
    var entriesExtracted = false

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
    var fileName: String { url.lastPathComponent }
    var folderPath: String { (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
}

/// Mappe mit Zählern – für die Übersichtsliste.
struct CollectionSummary: Sendable, Identifiable, Equatable {
    var collection: DocumentCollection
    var acceptedCount: Int
    var suggestedCount: Int
    var newCount: Int

    var id: Int64 { collection.id }
}

/// Ergebnis einer Suche nach passenden Dokumenten (eines je Datei).
struct CollectionCandidate: Sendable, Equatable {
    let path: String
    let score: Float
    let location: String?
    let passage: String
    let isKeywordMatch: Bool
    /// Identische Kopien (gleicher Datei-Hash) – erscheinen nicht als eigene Vorschläge.
    var copies: [String] = []
    /// Notfallmappe: vorgeschlagene Kategorie.
    var category: String? = nil
    /// Nur über den Ordner- oder Dateinamen gefunden.
    var folderMatch: String? = nil

    var allPaths: [String] { [path] + copies }
}

/// Ein Dokument, das der Nutzer aus Suche oder Chat in eine Mappe aufnimmt.
struct CollectionDocument: Sendable, Equatable {
    let path: String
    /// Identische Kopien (gleicher Datei-Hash) an anderen Orten.
    var copies: [String] = []
    /// Fundstelle, die der Nutzer gerade gesehen hat – wird zum Text des Eintrags.
    var location: String? = nil
    var passage = ""

    var allPaths: [String] { [path] + copies.filter { $0 != path } }
}

/// Ergebnis von „Zu einer Mappe hinzufügen“ – mit dem vorherigen Stand für „Rückgängig“.
struct CollectionAddition: Sendable, Equatable {
    enum Outcome: Sendable, Equatable {
        /// Neu in der Mappe.
        case added
        /// War ein Vorschlag.
        case accepted
        /// War ausgeschlossen.
        case wasRejected
        /// Schon in der Mappe – nur die Kategorie hat sich geändert.
        case recategorized
        /// Schon in der Mappe (in dieser Kategorie) – nichts geändert.
        case alreadyIn
    }

    let collectionID: Int64
    /// Pfad des Eintrags – bei einer identischen Kopie der des vorhandenen Eintrags.
    let itemPath: String
    let outcome: Outcome
    /// Eintrag vor der Änderung; nil = es gab keinen.
    let previous: CollectionItem?
}

/// Ein aufgenommenes Dokument (oder eine seiner Kopien) in einer Mappe – für Häkchen im Menü.
struct CollectionMembership: Sendable, Equatable {
    let collectionID: Int64
    let category: String?
}

/// Was eine Aktualisierung verändert hat.
struct CollectionRefreshResult: Sendable, Equatable {
    var added: Int
    var removedSuggestions: Int
}

/// Ordner-Regeln einer Mappe: Vorschläge aus ausgeschlossenen Ordnern (inkl. Unterordnern) werden ausgeblendet.
enum CollectionFolders {
    /// Ohne abschließenden Schrägstrich.
    static func normalized(_ folder: String) -> String {
        var folder = folder
        while folder.count > 1, folder.hasSuffix("/") { folder.removeLast() }
        return folder
    }

    static func isHidden(_ path: String, by folders: [String]) -> Bool {
        isInside(path, folders)
    }

    /// Liegt die Datei in einem dieser Ordner (samt Unterordnern)?
    static func isInside(_ path: String, _ folders: [String]) -> Bool {
        folders.contains { path.hasPrefix(normalized($0) + "/") }
    }

    /// Ordnerliste ohne Doppelte und ohne Ordner, die schon in einem anderen der Liste liegen.
    static func withoutNested(_ folders: [String]) -> [String] {
        let normalizedFolders = folders.map(normalized)
        var result: [String] = []
        for folder in normalizedFolders where !result.contains(folder) {
            if normalizedFolders.contains(where: { $0 != folder && folder.hasPrefix($0 + "/") }) { continue }
            result.append(folder)
        }
        return result
    }

    /// Ordner zu einer Auswahl hinzufügen (ohne Doppelte, Unterordner gehen im übergeordneten auf).
    /// `covered`: neue Ordner, die schon enthalten waren – mit dem Ordner der Auswahl, der sie enthält.
    static func adding(_ new: [String], to folders: [String]) -> (folders: [String], covered: [(folder: String, by: String)]) {
        let existing = folders.map(normalized)
        var covered: [(folder: String, by: String)] = []
        for folder in new.map(normalized) {
            if let container = existing.first(where: { folder == $0 || folder.hasPrefix($0 + "/") }) {
                covered.append((folder, container))
            }
        }
        return (withoutNested(existing + new), covered)
    }

    /// Ordner aus einer Auswahl entfernen; leer = keine Einschränkung mehr.
    static func removing(_ folder: String, from folders: [String]) -> [String] {
        let folder = normalized(folder)
        return folders.filter { normalized($0) != folder }
    }

    /// Anzeigenamen für eine Liste; gleiche Namen bekommen den übergeordneten Ordner in Klammern.
    static func distinctNames(_ folders: [String]) -> [String: String] {
        let names = folders.map(displayName)
        var result: [String: String] = [:]
        for (folder, name) in zip(folders, names) {
            let isDuplicate = names.filter { $0 == name }.count > 1
            let parent = displayName((normalized(folder) as NSString).deletingLastPathComponent)
            result[folder] = isDuplicate ? "\(name) (\(parent))" : name
        }
        return result
    }

    /// Bis zu `levels` übergeordnete Ordner einer Datei, der nächste zuerst – nie oberhalb des Benutzerordners.
    static func ancestors(of path: String, levels: Int = 3, home: String = NSHomeDirectory()) -> [String] {
        var result: [String] = []
        var folder = (path as NSString).deletingLastPathComponent
        let homeFolder = normalized(home)
        while result.count < levels, folder.count > homeFolder.count, folder.hasPrefix(homeFolder + "/") {
            result.append(folder)
            folder = (folder as NSString).deletingLastPathComponent
        }
        return result
    }

    static func displayName(_ folder: String) -> String {
        let name = (normalized(folder) as NSString).lastPathComponent
        return name == "com~apple~CloudDocs" ? "iCloud Drive" : name
    }

    static func displayPath(_ folder: String) -> String {
        (folder as NSString).abbreviatingWithTildeInPath
    }
}
