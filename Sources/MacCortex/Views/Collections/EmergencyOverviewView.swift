import AppKit
import SwiftUI

/// Übersicht einer Notfallmappe: „Wichtige Hinweise“ und je Kategorie die Einträge (Anbieter, Nummern, Kontakt)
/// mit ihren Dokumenten. Das Sprachmodell füllt vor, der Nutzer prüft, ergänzt und hakt ab.
struct EmergencyOverviewView: View {
    let id: Int64
    /// Dokument, das gerade in der Vorschau zu sehen ist.
    var previewedPath: String?
    let onPreview: (String) -> Void

    @Environment(CollectionsController.self) private var collections
    @State private var editingNotes = false
    @State private var notesDraft = ""
    @State private var editing: EmergencyEntry?
    @State private var deleting: EmergencyEntry?
    @State private var confirmsReextract = false

    private var collection: DocumentCollection? { collections.openCollection }
    private var job: CollectionsController.TextJob? { collections.textJobs[id] }
    private var documents: [CollectionItem] { collections.overviewItems }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                actionBar
                notices
                notesSection
                if sections.isEmpty {
                    Text("Nimm unter „Dokumente“ Unterlagen in die Mappe auf – dann übernimmt MacCortex daraus Anbieter, Nummern und Kontakt. Angaben ohne Dokument, z. B. Hausarzt oder Steuerberater, legst du mit „Eintrag hinzufügen“ an.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(sections) { section in
                        categorySection(section)
                    }
                }
                Label(
                    "Automatisch übernommene Angaben stammen aus deinen Dokumenten – bitte prüfen und abhaken. Die Kategorien sind ein Vorschlag, keine Rechtsberatung.",
                    systemImage: "info.circle"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: ContentWidth.reading, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .sheet(item: $editing) { entry in
            EmergencyEntrySheet(entry: entry, categories: collections.categories) { saved in
                Task { await collections.saveEntry(saved, in: id) }
            }
        }
        .confirmationDialog(
            "„\(deleting?.displayTitle ?? "")“ löschen?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { entry in
            Button("Löschen", role: .destructive) {
                Task { await collections.deleteEntry(entry.id, in: id) }
            }
        } message: { entry in
            Text(entry.isUntouched
                 ? "Deine Dokumente bleiben unverändert. Beim „Neu auslesen“ kann der Eintrag wieder entstehen."
                 : "Deine Dokumente bleiben unverändert.")
        }
        .confirmationDialog("Alle Dokumente neu auslesen?", isPresented: $confirmsReextract) {
            Button("Neu auslesen") { Task { await collections.reextractEntries(in: id) } }
        } message: {
            Text("Automatisch übernommene Einträge, die du weder bearbeitet noch geprüft hast, werden ersetzt. Gelöschte automatische Einträge können wiederkommen.")
        }
    }

    // MARK: Aktionen

    private var actionBar: some View {
        HStack(spacing: 10) {
            if let job, job.kind == .entries {
                ProgressView(value: Double(job.done), total: Double(max(job.total, 1)))
                    .frame(width: 120)
                Text("Lese Angaben aus … \(min(job.done + 1, job.total)) von \(job.total)")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button("Abbrechen") { collections.cancelTextJob(id) }
            } else if !collections.pendingExtraction.isEmpty {
                let pending = collections.pendingExtraction.count
                Button {
                    collections.extractEntries(in: id)
                } label: {
                    Label(
                        pending == 1 ? "Angaben übernehmen (1 Dokument)" : "Angaben übernehmen (\(pending) Dokumente)",
                        systemImage: "text.viewfinder"
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(job != nil || collections.chatModelProblem != nil)
                .help("Dein lokales Sprachmodell liest Anbieter, Nummern und Kontakt aus jedem aufgenommenen Dokument. Nummern, Kontakt und Beträge werden nur übernommen, wenn sie wörtlich im Dokument stehen.")
            } else if !documents.isEmpty {
                Label("Alle Dokumente ausgelesen", systemImage: "checkmark")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button {
                editing = EmergencyEntry()
            } label: {
                Label("Eintrag hinzufügen", systemImage: "plus")
            }
            .help("Angaben ohne Dokument, z. B. Hausarzt, Steuerberater oder Arbeitgeber")

            Menu {
                Button("Alle Dokumente neu auslesen …") { confirmsReextract = true }
                    .disabled(documents.isEmpty || job != nil || collections.chatModelProblem != nil)
            } label: {
                Label("Mehr", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Weitere Aktionen")
        }
    }

    @ViewBuilder
    private var notices: some View {
        if collections.chatModelProblem != nil, !documents.isEmpty {
            Label("Zum Übernehmen der Angaben oben rechts ein Chat-Modell wählen.", systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.orange)
        }
        if let error = collections.textErrors[id] {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
        }
    }

    // MARK: Wichtige Hinweise

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Wichtige Hinweise")
                    .font(.title3.weight(.semibold))
                Spacer(minLength: 8)
                if !editingNotes {
                    Button {
                        notesDraft = collection?.notes ?? ""
                        editingNotes = true
                    } label: {
                        Image(systemName: "pencil")
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help("Hinweise bearbeiten")
                    .accessibilityLabel("Wichtige Hinweise bearbeiten")
                }
            }

            if editingNotes {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: $notesDraft)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(minHeight: 90)
                        .background(.background, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.tertiary))
                    HStack {
                        Spacer()
                        Button("Abbrechen") { editingNotes = false }
                            .keyboardShortcut(.cancelAction)
                        Button("Sichern") {
                            let text = notesDraft
                            editingNotes = false
                            Task { await collections.saveNotes(text, in: id) }
                        }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut("s", modifiers: .command)
                    }
                    .controlSize(.small)
                }
            } else if let notes = collection?.notes, !notes.isEmpty {
                Text(notes)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Zum Beispiel: Wo liegt das Original-Testament? Wen sollen Angehörige zuerst anrufen?")
                    .italic()
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Kategorien

    private struct Section: Identifiable {
        /// Schlüssel der Kategorie; "" = ohne Kategorie.
        let key: String
        let title: String
        let symbol: String
        let entries: [EmergencyEntry]
        /// Aufgenommene Dokumente, die zu keinem Eintrag gehören.
        let documents: [CollectionItem]

        var id: String { key }
    }

    /// Ein Abschnitt je Hauptkategorie (Unterkategorien eingeschlossen) – darin erst die Unterkategorien
    /// in ihrer Reihenfolge, dann „Allgemein“. Die Unterkategorie steht klein auf der Karte.
    private var sections: [Section] {
        let categories = collections.categories
        let linked = Set(collections.entries.flatMap(\.documents))
        let unlinked = documents.filter { !linked.contains($0.path) }
        let keys = Set(categories.map(\.key))
        let order = Dictionary(
            categories.topLevel.flatMap { parent in categories.children(of: parent.key).map(\.key) + [parent.key] }
                .enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        func rank(_ key: String?) -> Int { key.flatMap { order[$0] } ?? Int.max }
        var result = categories.topLevel.compactMap { category -> Section? in
            let family = categories.family(of: category.key)
            let entries = collections.entries.enumerated()
                .filter { $0.element.category.map(family.contains) ?? false }
                .sorted { (rank($0.element.category), $0.offset) < (rank($1.element.category), $1.offset) }
                .map(\.element)
            let documents = unlinked.enumerated()
                .filter { $0.element.category.map(family.contains) ?? false }
                .sorted { (rank($0.element.category), $0.offset) < (rank($1.element.category), $1.offset) }
                .map(\.element)
            guard !entries.isEmpty || !documents.isEmpty else { return nil }
            return Section(
                key: category.key, title: category.title, symbol: category.symbol, entries: entries, documents: documents
            )
        }
        let otherEntries = collections.entries.filter { $0.category.map { !keys.contains($0) } ?? true }
        let otherDocuments = unlinked.filter { $0.category.map { !keys.contains($0) } ?? true }
        if !otherEntries.isEmpty || !otherDocuments.isEmpty {
            result.append(Section(
                key: "", title: "Ohne Kategorie", symbol: "tray", entries: otherEntries, documents: otherDocuments
            ))
        }
        return result
    }

    private func categorySection(_ section: Section) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(section.title, systemImage: section.symbol)
                .font(.title3.weight(.semibold))

            ForEach(section.entries) { entry in
                entryCard(entry)
            }

            if !section.documents.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(section.entries.isEmpty ? "Dokumente" : "Weitere Dokumente")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    ForEach(section.documents) { item in
                        documentLink(item.path)
                    }
                }
                .padding(.leading, 2)
            }
        }
    }

    // MARK: Eintrag

    private func entryCard(_ entry: EmergencyEntry) -> some View {
        let shown = EmergencyField.allCases.filter {
            $0 != .title && $0 != .provider && !entry.fields[keyPath: $0.keyPath].isBlank
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.displayTitle)
                    .font(.headline)
                    .textSelection(.enabled)
                if let subcategory = collections.categories.category(entry.category), subcategory.isSubcategory {
                    Text(subcategory.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Unterkategorie")
                }
                if entry.origin == .automatic, !entry.isChecked {
                    Text("nicht geprüft")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .foregroundStyle(.orange)
                        .overlay(Capsule().strokeBorder(Color.orange.opacity(0.5)))
                        .help("Automatisch aus dem Dokument übernommen – bitte prüfen.")
                }
                Spacer(minLength: 8)
                Toggle("Geprüft", isOn: Binding(
                    get: { entry.isChecked },
                    set: { checked in Task { await collections.setChecked(checked, entry: entry.id, in: id) } }
                ))
                .toggleStyle(.checkbox)
                .help("Angaben stimmen – kommt so in die Übersicht")
                Menu {
                    entryActions(entry)
                } label: {
                    Label("Aktionen", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Eintrag bearbeiten oder löschen")
            }

            if !shown.isEmpty {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 5) {
                    ForEach(shown, id: \.self) { field in
                        GridRow {
                            Text(field.label)
                                .foregroundStyle(.secondary)
                            Text(entry.fields[keyPath: field.keyPath])
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .font(.callout)
            } else if entry.origin == .manual, entry.fields.isEmpty {
                Text("Noch keine Angaben")
                    .font(.callout)
                    .italic()
                    .foregroundStyle(.tertiary)
            }

            if !entry.documents.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(entry.documents, id: \.self) { path in
                        documentLink(path)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
        .contextMenu { entryActions(entry) }
    }

    @ViewBuilder
    private func entryActions(_ entry: EmergencyEntry) -> some View {
        Button("Bearbeiten …") { editing = entry }
        Button(entry.isChecked ? "Als nicht geprüft markieren" : "Als geprüft markieren") {
            Task { await collections.setChecked(!entry.isChecked, entry: entry.id, in: id) }
        }
        Divider()
        Button("Löschen …", role: .destructive) { deleting = entry }
    }

    private func documentLink(_ path: String) -> some View {
        Button {
            onPreview(path)
        } label: {
            HStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable()
                    .frame(width: 16, height: 16)
                Text(URL(fileURLWithPath: path).lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.callout)
        .foregroundStyle(previewedPath == path ? Color.accentColor : Color.primary)
        .help("In der Vorschau zeigen")
    }
}
