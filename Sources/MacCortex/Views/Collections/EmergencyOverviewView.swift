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
                    Text("Add papers to the collection under “Documents” – then MacCortex takes provider, numbers and contact from them. Details without a document, e.g. your family doctor or tax advisor, you create with “Add Entry”.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(sections) { section in
                        categorySection(section)
                    }
                }
                Label(
                    "Automatically taken details come from your documents – please review and tick them. The categories are a suggestion, not legal advice.",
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
            CollectionExportSheet(collectionID: id, name: collections.openCollection?.name ?? EmergencyCategories.defaultName)
        }
        .confirmationDialog(
            String(localized: "Delete “\(deleting?.displayTitle ?? "")”?"),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { entry in
            Button("Delete", role: .destructive) {
                Task { await collections.deleteEntry(entry.id, in: id) }
            }
        } message: { entry in
            Text(entry.isUntouched
                 ? String(localized: "Your documents remain unchanged. “Read Again” may bring the entry back.")
                 : String(localized: "Your documents remain unchanged."))
        }
        .confirmationDialog("Read all documents again?", isPresented: $confirmsReextract) {
            Button("Read Again") { Task { await collections.reextractEntries(in: id) } }
        } message: {
            Text("Automatic entries you have neither edited nor checked will be replaced. Deleted automatic entries may come back.")
        }
    }

    // MARK: Aktionen

    private var actionBar: some View {
        HStack(spacing: 10) {
            if let job, job.kind == .entries {
                ProgressView(value: Double(job.done), total: Double(max(job.total, 1)))
                    .frame(width: 120)
                Text("Reading details … \(min(job.done + 1, job.total)) of \(job.total)")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Button("Cancel") { collections.cancelTextJob(id) }
            } else if !collections.pendingExtraction.isEmpty {
                let pending = collections.pendingExtraction.count
                Button {
                    collections.extractEntries(in: id)
                } label: {
                    Label(
                        pending == 1 ? String(localized: "Take Details (1 document)") : String(localized: "Take Details (\(pending) documents)"),
                        systemImage: "text.viewfinder"
                    )
                }
                .buttonStyle(.borderedProminent)
                .disabled(job != nil || collections.chatModelProblem != nil)
                .help("Your local language model reads provider, numbers and contact from each added document. Numbers, contact and amounts are only taken if they appear verbatim in the document.")
            } else if !documents.isEmpty {
                Label("All documents read", systemImage: "checkmark")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button {
                editing = EmergencyEntry()
            } label: {
                Label("Add Entry", systemImage: "plus")
            }
            .help("Details without a document, e.g. family doctor, tax advisor or employer")

            Button {
                exporting = true
            } label: {
                Label("Export …", systemImage: "square.and.arrow.up")
            }
            .disabled(documents.isEmpty)
            .help("Save the emergency folder encrypted, with overview and documents in folders per category")

            Menu {
                Button("View as PDF") { showPDF() }
                    .disabled(rendersPDF || (documents.isEmpty && collections.entries.isEmpty))
                Divider()
                Button("Read All Documents Again …") { confirmsReextract = true }
                    .disabled(documents.isEmpty || job != nil || collections.chatModelProblem != nil)
            } label: {
                Label("More", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More Actions")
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
            Label("Choose a chat model at the top right to take details.", systemImage: "exclamationmark.triangle")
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
                Text("Important Notes")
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
                    .help("Edit notes")
                    .accessibilityLabel("Edit important notes")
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
                        Button("Cancel") { editingNotes = false }
                            .keyboardShortcut(.cancelAction)
                        Button("Save") {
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
                Text("For example: Where is the original will? Whom should your family call first?")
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
            result.append(Section(key: "", title: String(localized: "No Category"), symbol: "tray", groups: [other]))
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
                            Text(EmergencyOverviewRenderer.documentsLabel(group.entries.isEmpty))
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
                    Text("not checked")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .foregroundStyle(.orange)
                        .overlay(Capsule().strokeBorder(Color.orange.opacity(0.5)))
                        .help("Taken automatically from the document – please review.")
                }
                Spacer(minLength: 8)
                Toggle("Checked", isOn: Binding(
                    get: { entry.isChecked },
                    set: { checked in Task { await collections.setChecked(checked, entry: entry.id, in: id) } }
                ))
                .toggleStyle(.checkbox)
                .help("Details are correct – goes into the overview like this")
                Menu {
                    entryActions(entry)
                } label: {
                    Label("Actions", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Edit or delete entry")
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
                Text("No details yet")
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
        Button("Edit …") { editing = entry }
        Button(entry.isChecked ? String(localized: "Mark as Not Checked") : String(localized: "Mark as Checked")) {
            Task { await collections.setChecked(!entry.isChecked, entry: entry.id, in: id) }
        }
        Divider()
        Button("Delete …", role: .destructive) { deleting = entry }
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
        .help("Show in Preview")
    }
}
