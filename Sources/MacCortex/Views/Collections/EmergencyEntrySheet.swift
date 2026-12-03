import SwiftUI

/// Eintrag der Notfallmappe anlegen oder bearbeiten: Kategorie, Angaben, Dokumente, „Geprüft“.
struct EmergencyEntrySheet: View {
    let entry: EmergencyEntry
    let categories: [EmergencyCategory]
    let onSave: (EmergencyEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft = EmergencyEntry()

    private var isNew: Bool { entry.id == 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isNew ? String(localized: "Add Entry") : String(localized: "Edit Entry"))
                    .font(.title2.weight(.semibold))
                Text(entry.origin == .automatic
                     ? String(localized: "Taken automatically from your documents – please review. Your changes are never overwritten automatically.")
                     : String(localized: "Details your family needs in an emergency. Empty fields don’t appear in the overview."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("Category", selection: $draft.category) {
                        Text("No Category").tag(String?.none)
                        Divider()
                        // Unterkategorien mit Pfad („Versicherungen › Haftpflicht“), damit klar bleibt, wohin es gehört.
                        ForEach(categories) { category in
                            Text(categories.pathTitle(of: category.key) ?? category.title).tag(Optional(category.key))
                        }
                    }
                    .fixedSize()

                    // Ein gemeinsames Raster: Beschriftungen und Felder stehen in allen Gruppen bündig.
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 8) {
                        ForEach(EmergencyField.Group.allCases, id: \.self) { group in
                            GridRow {
                                Text(group.title)
                                    .font(.headline)
                                    .padding(.top, group == EmergencyField.Group.allCases.first ? 0 : 10)
                                    .gridCellColumns(2)
                            }
                            ForEach(EmergencyField.allCases.filter { $0.group == group }, id: \.self) { field in
                                GridRow {
                                    Text(field.label)
                                        .foregroundStyle(.secondary)
                                        .gridColumnAlignment(.trailing)
                                    fieldInput(field)
                                }
                            }
                        }
                    }

                    if !draft.documents.isEmpty {
                        documentsSection
                    }
                }
                .padding(.trailing, 12)
            }
            .frame(minHeight: 320, maxHeight: 520)

            HStack {
                Toggle("Checked", isOn: $draft.isChecked)
                    .toggleStyle(.checkbox)
                    .help("The details are correct")
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? String(localized: "Add") : String(localized: "Save")) {
                    onSave(saved)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(isNew && draft.fields.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear { draft = entry }
    }

    /// Was gesichert wird. Jede Änderung gilt als „bearbeitet“ – dann füllt das Auslesen nichts mehr nach.
    private var saved: EmergencyEntry {
        var result = draft
        result.fields = draft.fields.trimmed
        if result.fields != entry.fields || result.category != entry.category || result.documents != entry.documents {
            result.isEdited = true
        }
        return result
    }

    @ViewBuilder
    private func fieldInput(_ field: EmergencyField) -> some View {
        let text = Binding(
            get: { draft.fields[keyPath: field.keyPath] },
            set: { draft.fields[keyPath: field.keyPath] = $0 }
        )
        if field.isMultiline {
            // Mehrzeilig: mit eigenem Rahmen – der Systemrahmen (.roundedBorder) bleibt unter macOS einzeilig.
            TextField(field.placeholder, text: text, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.plain)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .frame(minHeight: 54, alignment: .topLeading)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.tertiary))
        } else {
            TextField(field.placeholder, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var documentsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Documents")
                .font(.headline)
            ForEach(draft.documents, id: \.self) { path in
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                        .resizable()
                        .frame(width: 16, height: 16)
                    Text(URL(fileURLWithPath: path).lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button {
                        draft.documents.removeAll { $0 == path }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Unlink – the document stays in the collection")
                    .accessibilityLabel("Unlink \(URL(fileURLWithPath: path).lastPathComponent)")
                }
                .font(.callout)
            }
        }
    }
}
