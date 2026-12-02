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
    var initialSearchFolders: [String] = []
    /// `searchFolders`: leer = ganzer Index.
    let onSave: (_ name: String, _ categories: [EmergencyCategory], _ searchFolders: [String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var categories: [EmergencyCategory] = []
    @State private var expanded: Set<String> = []
    @State private var isRestricted = false
    @State private var searchFolders: [String] = []
    @FocusState private var focusedTitle: String?

    private var canSave: Bool {
        categories.topLevel.contains(where: \.isApplicable)
            && categories.allSatisfy { !$0.title.trimmed.isEmpty && (!categories.isActive($0) || !$0.terms.trimmed.isEmpty) }
            && !(isRestricted && searchFolders.isEmpty)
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
                Text("Abgehakte Kategorien werden durchsucht. Klapp eine Kategorie auf, um ihre Suchbegriffe und Unterkategorien anzupassen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(categories.topLevel) { category in
                            categoryRow(category.key)
                            if category.id != categories.topLevel.last?.id {
                                Divider()
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .frame(minHeight: 240, maxHeight: 360)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))

                Button {
                    addCustomCategory()
                } label: {
                    Label("Eigene Kategorie", systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }

            SearchScopeSection(isRestricted: $isRestricted, folders: $searchFolders)

            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(mode == .create ? "Dokumente suchen" : "Sichern") {
                    onSave(name, cleaned(categories), isRestricted ? searchFolders : [])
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
            searchFolders = initialSearchFolders
            isRestricted = !initialSearchFolders.isEmpty
        }
    }

    // MARK: Zeile

    /// Bindung an eine Kategorie über ihren Schlüssel (die Liste ist flach, angezeigt wird sie als Baum).
    private func binding(_ key: String) -> Binding<EmergencyCategory> {
        Binding(
            get: { categories.first { $0.key == key } ?? EmergencyCategory(key: key, title: "", symbol: "", terms: "") },
            set: { updated in
                if let index = categories.firstIndex(where: { $0.key == key }) { categories[index] = updated }
            }
        )
    }

    private func categoryRow(_ key: String) -> some View {
        let category = binding(key)
        let value = category.wrappedValue
        let isExpanded = expanded.contains(key)
        let children = categories.children(of: key)
        let isActive = categories.isActive(value)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Toggle(isOn: category.isApplicable) {
                    Label {
                        HStack(spacing: 6) {
                            Text(value.title.trimmed.isEmpty
                                 ? (value.isSubcategory ? "Neue Unterkategorie" : "Neue Kategorie")
                                 : value.title)
                                .foregroundStyle(isActive ? .primary : .secondary)
                            if !value.isSubcategory, !children.isEmpty, !isExpanded {
                                Text(children.count == 1 ? "1 Unterkategorie" : "\(children.count) Unterkategorien")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if !value.searchFolders.isEmpty, !isExpanded {
                                Image(systemName: "scope")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .help("Eigener Suchbereich: "
                                          + value.searchFolders.map(CollectionFolders.displayPath).joined(separator: ", "))
                            }
                        }
                    } icon: {
                        if !value.isSubcategory {
                            Image(systemName: value.symbol)
                                .foregroundStyle(isActive ? Color.accentColor : .secondary)
                                .frame(width: 20)
                        }
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(value.isSubcategory && !(categories.category(value.parentKey)?.isApplicable ?? true))
                .help(isActive ? "Wird durchsucht" : "Trifft nicht zu – wird nicht durchsucht")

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
                .help(isExpanded ? "Zuklappen" : (value.isSubcategory ? "Suchbegriffe anzeigen" : "Suchbegriffe und Unterkategorien anzeigen"))
                .accessibilityLabel(isExpanded ? "Zuklappen" : "„\(value.title)“ aufklappen")
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(value.isSubcategory ? "Name der Unterkategorie" : "Name der Kategorie", text: category.title)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedTitle, equals: key)
                    TextField("Suchbegriffe, mit Komma getrennt", text: category.terms, axis: .vertical)
                        .lineLimit(2...5)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Text(value.isSubcategory || children.isEmpty
                             ? "Konkrete Dokumentarten finden am besten, z. B. „Hausratversicherung, Versicherungsschein“."
                             : "Allgemeine Begriffe – was zu keiner Unterkategorie passt, landet unter „\(EmergencyCategories.generalTitle)“.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        rowActions(category)
                    }
                    CategoryScopeControl(
                        folders: category.searchFolders,
                        inheritedTitle: categories.category(value.parentKey).map { "Wie „\($0.title)“" } ?? "Wie die Mappe"
                    )
                    if !value.isSubcategory {
                        subcategories(of: value, children: children)
                    }
                }
                .padding(.leading, value.isSubcategory ? 22 : 30)
                .transition(.opacity)
            }
        }
        .padding(.vertical, value.isSubcategory ? 5 : 8)
    }

    /// „Vorgabe wiederherstellen“ (Vorgaben) bzw. „Entfernen“ (eigene – samt ihren Unterkategorien).
    @ViewBuilder
    private func rowActions(_ category: Binding<EmergencyCategory>) -> some View {
        let value = category.wrappedValue
        if value.isBuiltIn {
            if let original = EmergencyCategories.defaults.first(where: { $0.key == value.key }),
               original.terms != value.terms || original.title != value.title {
                Button("Vorgabe wiederherstellen") {
                    category.wrappedValue.title = original.title
                    category.wrappedValue.terms = original.terms
                }
                .buttonStyle(.link)
                .font(.caption)
            }
        } else {
            Button("Entfernen", role: .destructive) {
                withAnimation { categories.removeAll { $0.key == value.key || $0.parentKey == value.key } }
            }
            .buttonStyle(.link)
            .font(.caption)
        }
    }

    /// Unterkategorien einer aufgeklappten Hauptkategorie – eingerückt, mit „+ Unterkategorie“.
    private func subcategories(of parent: EmergencyCategory, children: [EmergencyCategory]) -> some View {
        let missing = EmergencyCategories.missingSubcategories(of: parent, in: categories)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Unterkategorien")
                .font(.subheadline.weight(.medium))
                .padding(.top, 6)
            if !children.isEmpty {
                VStack(spacing: 0) {
                    ForEach(children) { child in
                        // AnyView: Zeile und Unterkategorien verweisen aufeinander (nur eine Ebene tief).
                        AnyView(categoryRow(child.key))
                        if child.id != children.last?.id {
                            Divider()
                        }
                    }
                }
                .padding(.horizontal, 10)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
            }
            HStack(spacing: 14) {
                Button {
                    addSubcategory(to: parent.key)
                } label: {
                    Label("Unterkategorie", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                if !missing.isEmpty {
                    Button("Vorgeschlagene Unterkategorien übernehmen") {
                        withAnimation {
                            categories = EmergencyCategories.addingDefaultSubcategories(of: parent.key, to: categories)
                        }
                    }
                    .buttonStyle(.link)
                    .help(missing.map(\.title).joined(separator: ", "))
                }
            }
            .font(.callout)
            .padding(.top, 2)
        }
    }

    private func toggleExpanded(_ key: String) {
        if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
    }

    private func addSubcategory(to parentKey: String) {
        let category = EmergencyCategories.custom(title: "", terms: "", parentKey: parentKey)
        withAnimation {
            let insertAt = (categories.lastIndex { $0.parentKey == parentKey }
                ?? categories.firstIndex { $0.key == parentKey } ?? categories.count - 1) + 1
            categories.insert(category, at: insertAt)
            expanded.insert(category.key)
        }
        DispatchQueue.main.async { focusedTitle = category.key }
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
