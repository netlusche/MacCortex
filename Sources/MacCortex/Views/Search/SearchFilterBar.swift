import SwiftUI

/// Drei ruhige Kapseln unter dem Suchfeld: Dateityp, Ordner, Zeitraum (Änderungsdatum).
/// Grau = keine Einschränkung, Akzentfarbe mit ✕ = Filter aktiv.
struct SearchFilterBar: View {
    @Environment(SearchController.self) private var search
    @Environment(AppSettings.self) private var settings
    @Environment(MediaController.self) private var media
    @State private var customPeriodShown = false

    /// Eingelesene Ordner und Mediatheken – in beiden kann gefiltert werden.
    private var searchableRoots: [String] {
        ScopeFolders.indexedRoots(settings) + media.libraries.map { CollectionFolders.normalized($0.library.rootPath) }
    }

    private var filter: SearchFilter { search.filter }

    var body: some View {
        HStack(spacing: 6) {
            kindChip
            folderChip
            periodChip
                .popover(isPresented: $customPeriodShown, arrowEdge: .bottom) {
                    CustomPeriodForm(initial: filter.period) { period in
                        customPeriodShown = false
                        if let period { search.filter.period = period }
                    }
                }
        }
    }

    // MARK: Dateityp

    private var kindChip: some View {
        ScopeChip(
            title: filter.kind?.title ?? String(localized: "All Types"),
            systemImage: filter.kind?.systemImage ?? "doc.on.doc",
            isActive: filter.kind != nil,
            help: filter.kind == nil
                ? String(localized: "Only search certain file types.")
                : String(localized: "Only searches: \(filter.kind!.title)"),
            clearHelp: String(localized: "Search all file types again"),
            onClear: { search.filter.kind = nil }
        ) {
            CheckedMenuButton(title: String(localized: "All Types"), isChecked: filter.kind == nil) {
                search.filter.kind = nil
            }
            Divider()
            ForEach(availableKinds, id: \.self) { group in
                CheckedMenuButton(title: menuTitle(group), isChecked: filter.kind == group) {
                    search.filter.kind = group
                }
            }
        }
    }

    /// Nur Gruppen, die im Index vorkommen (plus die gewählte); solange nichts gezählt ist, alle.
    private var availableKinds: [SearchKindGroup] {
        guard !search.kindCounts.isEmpty else { return SearchKindGroup.allCases }
        return SearchKindGroup.allCases.filter { (search.kindCounts[$0] ?? 0) > 0 || $0 == filter.kind }
    }

    private func menuTitle(_ group: SearchKindGroup) -> String {
        group.detail.isEmpty ? group.title : "\(group.title) (\(group.detail))"
    }

    // MARK: Ordner

    private var folderChip: some View {
        ScopeChip(
            title: filter.foldersTitle ?? String(localized: "All Folders"),
            systemImage: "folder",
            isActive: !filter.folders.isEmpty,
            help: filter.folders.isEmpty
                ? String(localized: "Limit the search to folders from your index.")
                : String(localized: "Only searches in: \(filter.folders.map(CollectionFolders.displayPath).joined(separator: ", "))"),
            clearHelp: String(localized: "Search all folders again"),
            onClear: { search.filter.folders = [] }
        ) {
            CheckedMenuButton(title: String(localized: "All Folders"), isChecked: filter.folders.isEmpty) {
                search.filter.folders = []
            }
            if filter.folders.count > 1 {
                Divider()
                SelectedFoldersSection(
                    folders: filter.folders,
                    onRemove: { search.removeFolder($0) },
                    onOnly: { search.setFolders([$0]) }
                )
                Divider()
            }
            let roots = ScopeFolders.indexedRoots(settings)
            if roots.count > 1 {
                Section("Indexed Folders") {
                    ForEach(roots, id: \.self) { root in
                        CheckedMenuButton(title: CollectionFolders.displayName(root), isChecked: filter.folders == [root]) {
                            search.setFolders([root])
                        }
                    }
                }
            }
            if !media.libraries.isEmpty {
                Section("Media Libraries") {
                    ForEach(media.libraries) { row in
                        let root = CollectionFolders.normalized(row.library.rootPath)
                        CheckedMenuButton(title: row.library.name, isChecked: filter.folders == [root]) {
                            search.setFolders([root])
                        }
                    }
                }
            }
            let recent = recentFolders.filter { $0 != filter.folders && !($0.count == 1 && roots.contains($0[0])) }
            if !recent.isEmpty {
                Section("Recently Used") {
                    ForEach(recent, id: \.self) { folders in
                        Button {
                            search.setFolders(folders)
                        } label: {
                            Label(ChatScope.folders(folders).title, systemImage: "folder")
                        }
                    }
                }
            }
            Divider()
            // Ein Eintrag für den Finder-Dialog: ohne Auswahl „wählen“, sonst „hinzufügen“ (ergänzt die Auswahl).
            if filter.folders.isEmpty {
                Button("Choose Folders …", action: chooseFolders)
            } else {
                Button("Add Folders …", action: addFolders)
            }
        }
    }

    /// Zuletzt benutzte Ordner – gemeinsam mit dem Chat (dessen Mappen bleiben hier außen vor).
    private var recentFolders: [[String]] {
        settings.recentChatScopes.compactMap { scope in
            guard case .folders(let folders) = scope else { return nil }
            return folders
        }
    }

    private func addFolders() {
        guard let choice = ScopeFolders.choose(
            message: String(localized: "Choose folders to add to the selection."),
            roots: searchableRoots
        ) else { return }
        search.addFolders(choice.accepted, rejected: choice.rejected)
    }

    private func chooseFolders() {
        guard let choice = ScopeFolders.choose(
            message: String(localized: "Choose folders from your index to search."),
            roots: searchableRoots
        ) else { return }
        if !choice.accepted.isEmpty { search.setFolders(choice.accepted) }
        // Nach dem Setzen – eine Filteränderung räumt den Hinweis sonst gleich wieder weg.
        search.folderNotice = choice.rejected.isEmpty ? nil : ScopeFolders.rejectedMessage(choice.rejected)
    }

    // MARK: Zeitraum

    private var periodChip: some View {
        ScopeChip(
            title: filter.period?.title ?? String(localized: "Any Time"),
            systemImage: "calendar",
            isActive: filter.period != nil,
            help: filter.period == nil
                ? String(localized: "Only search files modified in a certain period.")
                : String(localized: "Only searches files modified: \(filter.period!.title)"),
            clearHelp: String(localized: "Search any time again"),
            onClear: { search.filter.period = nil }
        ) {
            CheckedMenuButton(title: String(localized: "Any Time"), isChecked: filter.period == nil) {
                search.filter.period = nil
            }
            Divider()
            ForEach(SearchPeriod.presets, id: \.self) { period in
                CheckedMenuButton(title: period.title, isChecked: filter.period == period) {
                    search.filter.period = period
                }
            }
            Divider()
            CheckedMenuButton(title: String(localized: "Custom Range …"), isChecked: filter.period?.isCustom == true) {
                customPeriodShown = true
            }
        }
    }
}

/// Eigener Zeitraum: zwei Tage, beide einschließlich.
private struct CustomPeriodForm: View {
    let onDone: (SearchPeriod?) -> Void
    @State private var from: Date
    @State private var to: Date

    init(initial: SearchPeriod?, onDone: @escaping (SearchPeriod?) -> Void) {
        self.onDone = onDone
        let range = initial?.range()
        let today = Date()
        _from = State(initialValue: range?.from ?? Calendar.current.date(byAdding: .month, value: -1, to: today) ?? today)
        // Ende ist ausschließlich – für die Anzeige den Vortag nehmen.
        _to = State(initialValue: range?.to.flatMap { Calendar.current.date(byAdding: .day, value: -1, to: $0) } ?? today)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Modified between")
                .font(.headline)
            Form {
                DatePicker("From", selection: $from, displayedComponents: .date)
                DatePicker("To", selection: $to, displayedComponents: .date)
            }
            HStack {
                Spacer()
                Button("Cancel") { onDone(nil) }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") { onDone(.custom(from: from, to: to)) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 280)
    }
}
