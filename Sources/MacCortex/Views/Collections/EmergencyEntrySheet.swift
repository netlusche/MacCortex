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
                Text(isNew ? "Eintrag hinzufügen" : "Eintrag bearbeiten")
                    .font(.title2.weight(.semibold))
                Text(entry.origin == .automatic
                     ? "Automatisch aus deinen Dokumenten übernommen – bitte prüfen. Deine Änderungen werden nie automatisch überschrieben."
                     : "Angaben, die Angehörige im Notfall brauchen. Leere Felder erscheinen nicht in der Übersicht.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Picker("Kategorie", selection: $draft.category) {
                        Text("Ohne Kategorie").tag(String?.none)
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
                                Text(group.rawValue)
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
                Toggle("Geprüft", isOn: $draft.isChecked)
                    .toggleStyle(.checkbox)
                    .help("Die Angaben stimmen")
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Hinzufügen" : "Sichern") {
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
            Text("Dokumente")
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
                    .help("Verknüpfung lösen – das Dokument bleibt in der Mappe")
                    .accessibilityLabel("Verknüpfung mit \(URL(fileURLWithPath: path).lastPathComponent) lösen")
                }
                .font(.callout)
            }
        }
    }
}
