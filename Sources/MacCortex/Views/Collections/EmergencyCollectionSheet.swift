import SwiftUI

/// Anlegen oder Bearbeiten einer Notfallmappe: Name und Kategorien (abhaken, Suchbegriffe anpassen, eigene hinzufügen).
struct EmergencyCollectionSheet: View {
    enum Mode {
        case create
        case edit
    }

    let mode: Mode
    var initialName = EmergencyCategories.defaultName
    var initialCategories = EmergencyCategories.defaults
    let onSave: (_ name: String, _ categories: [EmergencyCategory]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var categories: [EmergencyCategory] = []
    @State private var expanded: Set<String> = []
    @FocusState private var focusedTitle: String?

    private var canSave: Bool {
        categories.contains(where: \.isApplicable)
            && categories.allSatisfy { !$0.title.trimmed.isEmpty && (!$0.isApplicable || !$0.terms.trimmed.isEmpty) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(mode == .create ? "Neue Notfallmappe" : "Notfallmappe bearbeiten")
                    .font(.title2.weight(.semibold))
                Text("Sammelt wichtige persönliche Unterlagen nach Kategorien – damit Angehörige im Ernstfall finden, was sie brauchen. MacCortex schlägt vor, du entscheidest.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                    .font(.headline)
                TextField(EmergencyCategories.defaultName, text: $name)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Kategorien")
                    .font(.headline)
                Text("Abgehakte Kategorien werden durchsucht. Klapp eine Kategorie auf, um ihre Suchbegriffe anzupassen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ScrollView {
                    VStack(spacing: 0) {
                        ForEach($categories) { $category in
                            categoryRow($category)
                            if category.id != categories.last?.id {
                                Divider()
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .frame(minHeight: 300, maxHeight: 420)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))

                Button {
                    addCustomCategory()
                } label: {
                    Label("Eigene Kategorie", systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }

            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(mode == .create ? "Dokumente suchen" : "Sichern") {
                    onSave(name, cleaned(categories))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
            }
        }
        .padding(24)
        .frame(width: 540)
        .onAppear {
            name = initialName
            categories = initialCategories
        }
    }

    // MARK: Zeile

    private func categoryRow(_ category: Binding<EmergencyCategory>) -> some View {
        let key = category.wrappedValue.key
        let isExpanded = expanded.contains(key)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Toggle(isOn: category.isApplicable) {
                    Label {
                        Text(category.wrappedValue.title.trimmed.isEmpty ? "Neue Kategorie" : category.wrappedValue.title)
                            .foregroundStyle(category.wrappedValue.isApplicable ? .primary : .secondary)
                    } icon: {
                        Image(systemName: category.wrappedValue.symbol)
                            .foregroundStyle(category.wrappedValue.isApplicable ? Color.accentColor : .secondary)
                            .frame(width: 20)
                    }
                }
                .toggleStyle(.checkbox)
                .help(category.wrappedValue.isApplicable ? "Wird durchsucht" : "Trifft nicht zu – wird nicht durchsucht")

                Spacer(minLength: 8)

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { toggleExpanded(key) }
                } label: {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(isExpanded ? "Zuklappen" : "Suchbegriffe anzeigen")
                .accessibilityLabel(isExpanded ? "Zuklappen" : "Suchbegriffe von „\(category.wrappedValue.title)“ anzeigen")
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Name der Kategorie", text: category.title)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedTitle, equals: key)
                    TextField("Suchbegriffe, mit Komma getrennt", text: category.terms, axis: .vertical)
                        .lineLimit(2...5)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Text("Konkrete Dokumentarten finden am besten, z. B. „Hausratversicherung, Versicherungsschein“.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        if category.wrappedValue.isBuiltIn {
                            if let original = EmergencyCategories.defaults.first(where: { $0.key == key }),
                               original.terms != category.wrappedValue.terms || original.title != category.wrappedValue.title {
                                Button("Vorgabe wiederherstellen") {
                                    category.wrappedValue.title = original.title
                                    category.wrappedValue.terms = original.terms
                                }
                                .buttonStyle(.link)
                                .font(.caption)
                            }
                        } else {
                            Button("Entfernen", role: .destructive) {
                                withAnimation { categories.removeAll { $0.key == key } }
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        }
                    }
                }
                .padding(.leading, 30)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 8)
    }

    private func toggleExpanded(_ key: String) {
        if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
    }

    private func addCustomCategory() {
        let category = EmergencyCategories.custom(title: "", terms: "")
        withAnimation {
            categories.append(category)
            expanded.insert(category.key)
        }
        DispatchQueue.main.async { focusedTitle = category.key }
    }

    private func cleaned(_ categories: [EmergencyCategory]) -> [EmergencyCategory] {
        categories.map { category in
            var category = category
            category.title = category.title.trimmed
            category.terms = category.terms.trimmed
            return category
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
