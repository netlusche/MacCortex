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
    @State private var pdf: OverviewPDF?
    @State private var rendersPDF = false
    @State private var pdfError: String?
    @State private var exporting = false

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
        .sheet(item: $pdf) { pdf in
            OverviewPDFSheet(pdf: pdf)
        }
        .sheet(isPresented: $exporting) {
            CollectionExportSheet(collectionID: id, name: collections.openCollection?.name ?? "Notfallmappe")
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

            Button {
                exporting = true
            } label: {
                Label("Exportieren …", systemImage: "square.and.arrow.up")
            }
            .disabled(documents.isEmpty)
            .help("Notfallmappe mit Übersicht und Dokumenten in Ordnern je Kategorie verschlüsselt sichern")

            Menu {
                Button("Als PDF ansehen") { showPDF() }
                    .disabled(rendersPDF || (documents.isEmpty && collections.entries.isEmpty))
                Divider()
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

    /// Die Übersicht als PDF – so, wie sie in den Export kommt.
    private func showPDF() {
        rendersPDF = true
        pdfError = nil
        Task {
            defer { rendersPDF = false }
            do {
                pdf = OverviewPDF(url: try await collections.overviewPDF(for: id))
            } catch {
                pdfError = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var notices: some View {
        if let pdfError {
            Label(pdfError, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
        }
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
        /// Bei Unterkategorien je eine Gruppe mit Zwischenüberschrift (zuletzt „Allgemein“), sonst eine ohne.
        let groups: [SubGroup]

        var id: String { key }
    }

    private struct SubGroup: Identifiable {
        let key: String
        /// Zwischenüberschrift – nil, wenn die Hauptkategorie keine Unterkategorien hat.
        let title: String?
        let entries: [EmergencyEntry]
        /// Aufgenommene Dokumente, die zu keinem Eintrag gehören.
        let documents: [CollectionItem]

        var id: String { key }
        var isEmpty: Bool { entries.isEmpty && documents.isEmpty }
    }

    /// Ein Abschnitt je Hauptkategorie; hat sie Unterkategorien, darin je Unterkategorie eine Zwischenüberschrift
    /// in ihrer Reihenfolge, zuletzt „Allgemein“ für das, was direkt in der Hauptkategorie liegt.
    private var sections: [Section] {
        let categories = collections.categories
        let linked = Set(collections.entries.flatMap(\.documents))
        let unlinked = documents.filter { !linked.contains($0.path) }
        let keys = Set(categories.map(\.key))
        func group(_ key: String, title: String?) -> SubGroup {
            SubGroup(
                key: key, title: title,
                entries: collections.entries.filter { $0.category == key },
                documents: unlinked.filter { $0.category == key }
            )
        }
        var result = categories.topLevel.compactMap { category -> Section? in
            let children = categories.children(of: category.key)
            let groups = children.isEmpty
                ? [group(category.key, title: nil)]
                : children.map { group($0.key, title: $0.title) }
                    + [group(category.key, title: EmergencyCategories.generalTitle)]
            let filled = groups.filter { !$0.isEmpty }
            guard !filled.isEmpty else { return nil }
            return Section(key: category.key, title: category.title, symbol: category.symbol, groups: filled)
        }
        let other = SubGroup(
            key: "", title: nil,
            entries: collections.entries.filter { $0.category.map { !keys.contains($0) } ?? true },
            documents: unlinked.filter { $0.category.map { !keys.contains($0) } ?? true }
        )
        if !other.isEmpty {
            result.append(Section(key: "", title: "Ohne Kategorie", symbol: "tray", groups: [other]))
        }
        return result
    }

    private func categorySection(_ section: Section) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(section.title, systemImage: section.symbol)
                .font(.title3.weight(.semibold))

            ForEach(section.groups) { group in
                VStack(alignment: .leading, spacing: 10) {
                    if let title = group.title {
                        Text(title)
                            .font(.headline)
                            .padding(.top, group.id == section.groups.first?.id ? 0 : 6)
                    }
                    ForEach(group.entries) { entry in
                        entryCard(entry)
                    }
                    if !group.documents.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.entries.isEmpty ? "Dokumente" : "Weitere Dokumente")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                            ForEach(group.documents) { item in
                                documentLink(item.path)
                            }
                        }
                        .padding(.leading, 2)
                    }
                }
                .padding(.leading, group.title == nil ? 0 : 4)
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
