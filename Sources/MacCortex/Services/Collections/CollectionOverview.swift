import Foundation

/// Inhalt der Übersichtsdatei einer Mappe – unabhängig vom Ausgabeformat (HTML, Markdown, PDF).
///
/// Enthält bewusst keine ursprünglichen Ordnerpfade: Die Übersicht wird weitergegeben.
struct CollectionOverview: Sendable, Equatable {
    struct Document: Sendable, Equatable {
        /// 1-basiert, entspricht den Verweisen [n] der Zusammenfassung.
        let number: Int
        let fileName: String
        /// Pfad der Kopie im Paket, relativ zur Übersicht, z. B. „Dokumente/Angebot.pdf“.
        let packagePath: String
        let description: String?
    }

    struct Summary: Sendable, Equatable {
        /// Mit Verweisen [n] passend zu `documents`; „[?]“ für Dokumente, die nicht mehr in der Mappe sind.
        let text: String
        /// Vom lokalen Sprachmodell geschrieben und nicht bearbeitet.
        let isGenerated: Bool
    }

    let title: String
    let topic: String
    let createdAt: Date
    let summary: Summary?
    let documents: [Document]
    /// Mindestens ein Text stammt unverändert vom Sprachmodell.
    let hasGeneratedText: Bool

    /// Ordner im Paket, in den die Dokumente kopiert werden.
    static var documentsFolder: String { String(localized: "Documents") }

    /// Baut die Übersicht aus der Mappe und ihren aufgenommenen Dokumenten (in Anzeigereihenfolge).
    static func make(collection: DocumentCollection, items: [CollectionItem], createdAt: Date = .now) -> CollectionOverview {
        // Dateinamen in zusammengesetzter Form (NFC) – macOS liefert sie oft zerlegt, andere Systeme erwarten NFC.
        let fileNames = items.map { $0.fileName.precomposedStringWithCanonicalMapping }
        let names = packageFileNames(for: fileNames)
        let documents = items.enumerated().map { offset, item in
            let description = item.description?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Document(
                number: offset + 1,
                fileName: fileNames[offset],
                packagePath: documentsFolder + "/" + names[offset],
                description: description?.isEmpty == false ? description : nil
            )
        }

        var summary: Summary?
        if collection.includeSummary, let stored = collection.summary, !items.isEmpty {
            let text = CollectionPrompt.renumbered(stored, order: items.map(\.path)).text
            if !text.isEmpty { summary = Summary(text: text, isGenerated: !stored.isEdited) }
        }

        let generatedDescriptions = items.contains { !($0.description ?? "").isEmpty && !$0.descriptionEdited }
        return CollectionOverview(
            title: collection.name,
            topic: collection.topic,
            createdAt: createdAt,
            summary: summary,
            documents: documents,
            hasGeneratedText: generatedDescriptions || summary?.isGenerated == true
        )
    }

    /// Eindeutige Dateinamen für den Paketordner. Gleiche Namen (ohne Rücksicht auf Groß-/Kleinschreibung,
    /// wie im Finder) werden durchgezählt: „Angebot.pdf“, „Angebot (2).pdf“.
    static func packageFileNames(for fileNames: [String]) -> [String] {
        var used = Set<String>()
        return fileNames.map { original in
            let name = original.isEmpty ? String(localized: "Document") : original
            var candidate = name
            var counter = 2
            while used.contains(candidate.lowercased()) {
                let ext = (name as NSString).pathExtension
                let stem = (name as NSString).deletingPathExtension
                candidate = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
                counter += 1
            }
            used.insert(candidate.lowercased())
            return candidate
        }
    }
}
