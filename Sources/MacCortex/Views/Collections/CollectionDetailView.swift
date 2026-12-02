import SwiftUI

/// Eine Mappe: Vorschläge prüfen, aufgenommene und ausgeschlossene Dokumente, Vorschau.
struct CollectionDetailView: View {
    let id: Int64

    @Environment(CollectionsController.self) private var collections
    @State private var tab: CollectionItemStatus = .suggested
    @State private var selection: Set<CollectionItem.ID> = []
    @State private var didChooseInitialTab = false
    @State private var editing: DocumentCollection?
    @State private var editingEmergency: DocumentCollection?
    /// Notfallmappe: nur Dokumente dieser Kategorie (nil = alle, "" = ohne Kategorie).
    @State private var categoryFilter: String?
    @State private var deleting: DocumentCollection?
    /// Reiter, dessen Dokumente nach Rückfrage alle zurück zu den Vorschlägen sollen.
    @State private var confirmingBulk: CollectionItemStatus?
    @AppStorage("collectionPreviewVisible") private var previewVisible = true
    @FocusState private var listFocused: Bool
    @State private var mode: Mode = .documents
    /// In der Übersicht angeklicktes Dokument (Vorschau).
    @State private var overviewPreviewPath: String?

    /// Dokumentliste mit den drei Reitern – oder die Übersicht mit Zusammenfassung und Beschreibungen.
    /// Notfallmappen beginnen mit der Checkliste ihrer Kategorien.
    private enum Mode: Hashable {
        case checklist, documents, overview
    }

    private var collection: DocumentCollection? {
        collections.openCollection?.id == id ? collections.openCollection : nil
    }

    private var isEmergency: Bool { collection?.kind == .emergency }

    /// Dokumente des Reiters. In der Notfallmappe nach Kategorien geordnet (für die Abschnitte).
    private var visibleItems: [CollectionItem] {
        guard collection != nil else { return [] }
        let list = collections.items(tab, category: categoryFilter)
        guard showsSections else { return list }
        let order = categoryOrder
        return list.enumerated()
            .sorted { lhs, rhs in
                (order[lhs.element.category ?? ""] ?? Int.max, lhs.offset) < (order[rhs.element.category ?? ""] ?? Int.max, rhs.offset)
            }
            .map(\.element)
    }

    /// Reihenfolge der Abschnitte: je Hauptkategorie erst die Unterkategorien, dann „Allgemein“.
    private var categoryOrder: [String: Int] {
        let categories = collections.categories
        let keys = categories.topLevel.flatMap { parent in categories.children(of: parent.key).map(\.key) + [parent.key] }
        return Dictionary(keys.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Abschnitte: ohne Filter oder gefiltert auf eine Hauptkategorie mit Unterkategorien.
    private var showsSections: Bool {
        guard isEmergency else { return false }
        guard let categoryFilter else { return true }
        return !collections.categories.children(of: categoryFilter).isEmpty
    }

    /// Abschnitte je (Unter-)Kategorie – nur in der Notfallmappe.
    private var sections: [(key: String, title: String, items: [CollectionItem])]? {
        guard showsSections else { return nil }
        var result: [(key: String, title: String, items: [CollectionItem])] = []
        for item in visibleItems {
            let key = item.category.flatMap { categoryOrder[$0] != nil ? $0 : nil } ?? ""
            if result.last?.key == key {
                result[result.count - 1].items.append(item)
            } else {
                result.append((key, categoryTitle(key), [item]))
            }
        }
        return result
    }

    /// „Versicherungen › Haftpflicht“, „Versicherungen › Allgemein“ oder nur „Steuern“.
    private func categoryTitle(_ key: String) -> String {
        let categories = collections.categories
        guard let category = categories.category(key) else { return "Ohne Kategorie" }
        if category.parentKey == nil, !categories.children(of: key).isEmpty {
            return "\(category.title) › \(EmergencyCategories.generalTitle)"
        }
        return categories.pathTitle(of: key) ?? category.title
    }

    private var terms: [String] {
        SnippetBuilder.terms(in: collection?.topic ?? "")
    }

    /// Hervorhebung: in der Notfallmappe die Suchbegriffe der Kategorie des Dokuments.
    private func terms(for item: CollectionItem) -> [String] {
        guard isEmergency else { return terms }
        let categoryTerms = collections.categories.first { $0.key == item.category }?.terms ?? ""
        return SnippetBuilder.terms(in: categoryTerms)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Kopfzeile in beiden Ansichten gleich breit – sonst springt der Umschalter beim Wechsel.
            topBar
                .frame(maxWidth: ContentWidth.list)
                .frame(maxWidth: .infinity)
            switch mode {
            case .checklist:
                Divider()
                    .padding(.top, 12)
                if collection == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmergencyChecklistView(id: id) { category, tab in
                        categoryFilter = category
                        self.tab = tab
                        didChooseInitialTab = true
                        mode = .documents
                    } onEditCategories: {
                        editingEmergency = collection
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .documents:
                header
                    .frame(maxWidth: ContentWidth.list)
                    .frame(maxWidth: .infinity)
                Divider()
                content
                    .frame(maxWidth: ContentWidth.list, maxHeight: .infinity)
                    .frame(maxWidth: .infinity)
            case .overview:
                Divider()
                    .padding(.top, 12)
                if collection == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isEmergency {
                    EmergencyOverviewView(id: id, previewedPath: previewVisible ? overviewPreviewPath : nil) { path in
                        overviewPreviewPath = path
                        withAnimation { previewVisible = true }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    CollectionOverviewView(id: id, previewedPath: previewVisible ? overviewPreviewPath : nil) { path in
                        overviewPreviewPath = path
                        withAnimation { previewVisible = true }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(collection?.name ?? "Mappe")
        .task(id: id) {
            didChooseInitialTab = false
            selection = []
            overviewPreviewPath = nil
            categoryFilter = nil
            let knownKind = collections.summaries.first { $0.id == id }?.collection.kind
            mode = knownKind == .emergency ? .checklist : .documents
            await collections.open(id)
            if collections.openCollection?.id == id, collections.openCollection?.kind == .emergency, knownKind == nil {
                mode = .checklist
            }
        }
        .onChange(of: collections.items) { chooseInitialTabIfNeeded() }
        .onChange(of: tab) { selection = [] }
        .onChange(of: categoryFilter) { selection = [] }
        .inspector(isPresented: $previewVisible) {
            DocumentPreview(
                target: previewTarget,
                placeholder: mode == .documents && selection.count > 1
                    ? "\(selection.count) Dokumente ausgewählt."
                    : "Wähle ein Dokument, um es hier anzusehen.",
                headerAccessory: mode == .documents ? previewFolderMenu : nil
            )
                .inspectorColumnWidth(min: 280, ideal: 380, max: 800)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    if isEmergency {
                        Button("Bearbeiten …") { editingEmergency = collection }
                    } else {
                        Button("Bearbeiten …") { editing = collection }
                    }
                    Divider()
                    Button("Mappe löschen …", role: .destructive) { deleting = collection }
                } label: {
                    Label("Mehr", systemImage: "ellipsis.circle")
                }
                .help("Mappe bearbeiten oder löschen")
                .disabled(collection == nil)

                Button {
                    withAnimation { previewVisible.toggle() }
                } label: {
                    Label("Vorschau", systemImage: "sidebar.trailing")
                }
                .help(previewVisible ? "Vorschau ausblenden (Leertaste)" : "Vorschau einblenden (Leertaste)")
            }
        }
        .sheet(item: $editing) { collection in
            CollectionEditorSheet(
                mode: .edit, initialName: collection.name, initialTopic: collection.topic,
                initialSearchFolders: collections.searchFolders
            ) { name, topic, folders in
                Task { await collections.update(collection.id, name: name, topic: topic, searchFolders: folders) }
            }
        }
        .sheet(item: $editingEmergency) { collection in
            EmergencyCollectionSheet(
                mode: .edit, initialName: collection.name, initialCategories: collections.categories,
                initialSearchFolders: collections.searchFolders
            ) { name, categories, folders in
                Task {
                    await collections.updateEmergency(collection.id, name: name, categories: categories, searchFolders: folders)
                }
            }
        }
        .collectionDeleteConfirmation(item: $deleting) { collection in
            Task { await collections.delete(collection.id) }
        }
        .confirmationDialog(
            bulkConfirmationTitle(for: confirmingBulk ?? .accepted),
            isPresented: Binding(get: { confirmingBulk != nil }, set: { if !$0 { confirmingBulk = nil } }),
            presenting: confirmingBulk
        ) { source in
            Button(source == .accepted ? "Herausnehmen" : "Wieder vorschlagen") {
                Task { await collections.moveAll(from: source, to: .suggested, category: categoryFilter, in: id) }
            }
        } message: { _ in
            Text("Sie erscheinen wieder unter „Vorschläge“. Deine Dateien bleiben unverändert.")
        }
    }

    // MARK: Kopf

    /// Thema der Mappe und Umschalter „Dokumente | Übersicht“ – in beiden Ansichten an derselben Stelle.
    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            if let collection {
                if collection.kind == .emergency {
                    Label("Wichtige persönliche Unterlagen nach Kategorien", systemImage: "cross.case")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Label {
                        Text(collection.topic)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    } icon: {
                        Image(systemName: "text.magnifyingglass")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            Picker("Ansicht", selection: $mode) {
                if isEmergency {
                    Text("Checkliste").tag(Mode.checklist)
                }
                Text("Dokumente").tag(Mode.documents)
                Text("Übersicht").tag(Mode.overview)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Zwischen Dokumentliste und Übersicht wechseln")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Picker("Ansicht", selection: $tab) {
                    Text("Vorschläge \(collections.items(.suggested, category: categoryFilter).count)").tag(CollectionItemStatus.suggested)
                    Text("In der Mappe \(collections.items(.accepted, category: categoryFilter).count)").tag(CollectionItemStatus.accepted)
                    Text("Ausgeschlossen \(collections.items(.rejected, category: categoryFilter).count)").tag(CollectionItemStatus.rejected)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                if isEmergency {
                    categoryPicker
                }

                Spacer(minLength: 8)

                // Bei schmalem Fenster (Vorschau offen) wird „Aktualisieren“ zum Symbol, statt Texte abzuschneiden.
                ViewThatFits(in: .horizontal) {
                    headerButtons(compact: false)
                    headerButtons(compact: true)
                }
            }

            statusLine
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    /// Notfallmappe: Dokumente einer Kategorie – oder alle, nach Kategorien gegliedert.
    /// Hauptkategorien mit Unterkategorien öffnen ein Untermenü („Alle in …“ und die Unterkategorien).
    private var categoryPicker: some View {
        let categories = collections.categories
        let label = switch categoryFilter {
        case nil: "Alle Kategorien"
        case "": "Ohne Kategorie"
        case let key?: categories.pathTitle(of: key) ?? "Alle Kategorien"
        }
        return Menu(label) {
            filterButton("Alle Kategorien", key: nil)
            Divider()
            ForEach(categories.topLevel) { parent in
                let children = categories.children(of: parent.key)
                if children.isEmpty {
                    filterButton(parent.title, key: parent.key)
                } else {
                    Menu(parent.title) {
                        filterButton("Alle in „\(parent.title)“", key: parent.key)
                        Divider()
                        ForEach(children) { child in
                            filterButton(child.title, key: child.key)
                        }
                    }
                }
            }
            if collections.hasUncategorizedItems {
                Divider()
                filterButton("Ohne Kategorie", key: "")
            }
        }
        .fixedSize()
        .help("Dokumente nach Kategorie filtern")
        .help("Nur Dokumente einer Kategorie zeigen")
    }

    private func headerButtons(compact: Bool) -> some View {
        HStack(spacing: 12) {
            if !visibleItems.isEmpty {
                bulkButton
                    .fixedSize()
            }
            Button {
                collections.refresh(id)
            } label: {
                if compact {
                    Image(systemName: "arrow.clockwise")
                } else {
                    Label("Aktualisieren", systemImage: "arrow.clockwise")
                }
            }
            .fixedSize()
            .help("Nach neuen passenden Dokumenten suchen")
            .accessibilityLabel("Aktualisieren")
            .disabled(collections.isSearching(id) || collection == nil)
        }
    }

    /// Ein Sammel-Knopf je Reiter. Zurück zu den Vorschlägen nur nach Rückfrage – das macht viel Sortierarbeit rückgängig.
    @ViewBuilder
    private var bulkButton: some View {
        switch tab {
        case .suggested:
            Button("Alle übernehmen") {
                Task { await collections.moveAll(from: .suggested, to: .accepted, category: categoryFilter, in: id) }
            }
            .help("Alle offenen Vorschläge in die Mappe aufnehmen")
        case .accepted:
            Button("Alle herausnehmen") { confirmingBulk = .accepted }
                .help("Alle Dokumente zurück zu den Vorschlägen – deine Dateien bleiben unverändert")
        case .rejected:
            Button("Alle wieder vorschlagen") { confirmingBulk = .rejected }
                .help("Ausschluss für alle aufheben – sie erscheinen wieder als Vorschläge")
        }
    }

    private func bulkConfirmationTitle(for source: CollectionItemStatus) -> String {
        let count = collections.items(source, category: categoryFilter).count
        let documents = count == 1 ? "1 Dokument" : "\(count) Dokumente"
        return source == .accepted
            ? "\(documents) aus der Mappe herausnehmen?"
            : "\(documents) wieder vorschlagen?"
    }

    @ViewBuilder
    private var statusLine: some View {
        switch collections.activity(for: id) {
        case .searching:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(searchingText)
                Button("Abbrechen") { collections.cancelRefresh(id) }
                    .buttonStyle(.link)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        case .failed(let message):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                Text(message)
                    .lineLimit(2)
                Button("Erneut versuchen") { collections.refresh(id) }
                    .buttonStyle(.link)
            }
            .font(.caption)
        case .idle:
            HStack(spacing: 6) {
                if let exclusion = collections.lastFolderExclusion[id] {
                    // Mit Rückgängig-Link: die Tastenhinweise treten zurück, damit nichts abgeschnitten wird.
                    Text(exclusionText(exclusion))
                        .foregroundStyle(.secondary)
                    Button("Rückgängig") {
                        Task { await collections.includeFolder(exclusion.folder, in: id) }
                    }
                    .buttonStyle(.link)
                } else {
                    if !collections.searchFolders.isEmpty {
                        SearchScopeHint(folders: collections.searchFolders)
                            .layoutPriority(-1)
                        Text("·")
                            .foregroundStyle(.secondary)
                    }
                    Text(statusText)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .lineLimit(1)
        }
    }

    private var searchingText: String {
        if let progress = collections.searchProgress[id], progress.total > 0 {
            return "Durchsuche Kategorien … \(min(progress.done + 1, progress.total)) von \(progress.total)"
        }
        return "Suche passende Dokumente …"
    }

    private func exclusionText(_ exclusion: (folder: String, hidden: Int)) -> String {
        let name = CollectionFolders.displayName(exclusion.folder)
        return switch exclusion.hidden {
        case 0: "Ordner „\(name)“ ausgeschlossen"
        case 1: "1 Vorschlag aus „\(name)“ ausgeblendet"
        default: "\(exclusion.hidden) Vorschläge aus „\(name)“ ausgeblendet"
        }
    }

    private var statusText: String {
        var parts: [String] = []
        if let result = collections.lastRefreshResult[id] {
            let found: String = switch result.added {
            case 0: "Keine neuen passenden Dokumente gefunden"
            case 1: "1 neuer Vorschlag gefunden"
            default: "\(result.added) neue Vorschläge gefunden"
            }
            parts.append(found)
        }
        if let date = collection?.lastRefresh {
            parts.append("aktualisiert " + date.formatted(.relative(presentation: .named)))
        }
        if selection.count > 1 {
            // Mehrfachauswahl: nur die Aktionen nennen, die in diesem Reiter wirken.
            var hint = "\(selection.count) ausgewählt"
            if tab != .accepted { hint += " · ⏎ aufnehmen" }
            if tab != .rejected { hint += " · ⌫ ausschließen" }
            parts.append(hint)
        } else if tab == .suggested, !visibleItems.isEmpty {
            parts.append("⏎ aufnehmen · ⌫ ausschließen · Leertaste Vorschau")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Inhalt

    @ViewBuilder
    private var content: some View {
        if collection == nil {
            ProgressView()
        } else if collections.isSearching(id) && collections.items.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text("MacCortex sucht passende Dokumente …")
                    .foregroundStyle(.secondary)
            }
        } else if tab == .rejected, !collections.excludedFolders.isEmpty {
            VStack(spacing: 0) {
                excludedFoldersSection
                Divider()
                if visibleItems.isEmpty {
                    Text("Keine einzeln ausgeschlossenen Dokumente.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    itemList
                }
            }
        } else if visibleItems.isEmpty {
            emptyState
        } else {
            itemList
        }
    }

    /// Ordner-Regeln der Mappe – mit „Wieder zulassen“ jederzeit rückgängig zu machen.
    private var excludedFoldersSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Ausgeschlossene Ordner")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(collections.excludedFolders, id: \.self) { folder in
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.minus")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(CollectionFolders.displayName(folder))
                            .font(.callout.weight(.medium))
                        Text(folderDetails(folder))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .help(CollectionFolders.displayPath(folder))
                    Spacer(minLength: 8)
                    Button("Wieder zulassen") {
                        Task { await collections.includeFolder(folder, in: id) }
                    }
                    .help("Vorschläge aus diesem Ordner wieder anzeigen")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func folderDetails(_ folder: String) -> String {
        let count = collections.suggestionCount(in: folder)
        let hidden = count == 1 ? "1 Vorschlag ausgeblendet" : "\(count) Vorschläge ausgeblendet"
        return hidden + " · " + CollectionFolders.displayPath(folder)
    }

    // MARK: Ordner ausschließen

    /// Untermenü mit dem Ordner des Dokuments und bis zu zwei übergeordneten Ordnern.
    @ViewBuilder
    private func excludeFolderButtons(for item: CollectionItem) -> some View {
        ForEach(CollectionFolders.ancestors(of: item.path), id: \.self) { folder in
            let count = collections.suggestionCount(in: folder)
            Button("„\(CollectionFolders.displayName(folder))“ – \(count == 1 ? "1 Vorschlag" : "\(count) Vorschläge")") {
                selection = []
                Task { await collections.excludeFolder(folder, in: id) }
            }
        }
    }

    /// Im Vorschau-Kopf: nur bei Vorschlägen, dort wirkt der Ausschluss.
    private var previewFolderMenu: AnyView? {
        guard tab == .suggested, selection.count == 1,
              let item = visibleItems.first(where: { $0.id == selection.first }),
              !CollectionFolders.ancestors(of: item.path).isEmpty
        else { return nil }
        return AnyView(
            Menu {
                Section("Vorschläge aus diesem Ordner ausblenden") {
                    excludeFolderButtons(for: item)
                }
            } label: {
                Image(systemName: "folder.badge.minus")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Ordner ausschließen")
            .accessibilityLabel("Ordner ausschließen")
        )
    }

    @ViewBuilder
    private var emptyState: some View {
        switch tab {
        case .suggested:
            let nothingAccepted = collections.items(.accepted, category: categoryFilter).isEmpty
            ContentUnavailableView {
                Label("Keine offenen Vorschläge", systemImage: "checkmark.circle")
            } description: {
                Text(!nothingAccepted
                     ? "Alles geprüft. „Aktualisieren“ sucht später nach neuen passenden Dokumenten."
                     : isEmergency
                        ? "MacCortex hat hier nichts Passendes gefunden. Ergänze die Suchbegriffe der Kategorie – oder setze sie in der Checkliste auf „Trifft nicht zu“."
                        : "MacCortex hat zu diesem Thema nichts Passendes gefunden. Versuch es mit anderen oder weiteren Begriffen.")
            } actions: {
                if nothingAccepted {
                    if isEmergency {
                        Button("Kategorien bearbeiten …") { editingEmergency = collection }
                    } else {
                        Button("Thema bearbeiten …") { editing = collection }
                    }
                }
            }
        case .accepted:
            ContentUnavailableView(
                "Noch nichts in der Mappe",
                systemImage: "folder",
                description: Text("Nimm Vorschläge mit ✓ oder ⏎ auf.")
            )
        case .rejected:
            ContentUnavailableView(
                "Nichts ausgeschlossen",
                systemImage: "xmark.circle",
                description: Text("Ausgeschlossene Dokumente tauchen auch nach einer Aktualisierung nicht wieder als Vorschlag auf.")
            )
        }
    }

    private var itemList: some View {
        List(selection: $selection) {
            if let sections {
                ForEach(sections, id: \.key) { section in
                    Section(section.title) {
                        ForEach(section.items) { itemRow($0) }
                    }
                }
            } else {
                ForEach(visibleItems) { itemRow($0) }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .focused($listFocused)
        .contextMenu(forSelectionType: CollectionItem.ID.self) { ids in
            contextMenu(for: ids)
        } primaryAction: { ids in
            // Doppelklick öffnet das Dokument.
            for item in visibleItems where ids.contains(item.id) { collections.openFile(item) }
        }
        .onKeyPress(.return) {
            guard tab != .accepted, !selection.isEmpty else { return .ignored }
            decide(.accepted, paths: Array(selection))
            return .handled
        }
        // ⌫ fängt die Liste selbst ab – unter macOS kommt es nur über den Löschbefehl an.
        .onDeleteCommand {
            guard tab != .rejected, !selection.isEmpty else { return }
            decide(.rejected, paths: Array(selection))
        }
        .onKeyPress(.space) {
            withAnimation { previewVisible.toggle() }
            return .handled
        }
    }

    private func itemRow(_ item: CollectionItem) -> some View {
        CollectionItemRow(
            item: item,
            terms: terms(for: item),
            isMissing: collections.missingPaths.contains(item.path),
            selectionCount: selection.contains(item.id) ? selection.count : 1,
            onDecide: { status in decide(status, paths: targets(for: item)) },
            onReveal: { collections.revealInFinder(item) }
        )
        .tag(item.id)
    }

    private func filterButton(_ title: String, key: String?) -> some View {
        Button {
            categoryFilter = key
        } label: {
            if categoryFilter == key {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    /// Notfallmappe: Dokumente einer anderen Kategorie zuordnen (Häkchen bei der aktuellen, wenn alle gleich sind).
    /// Hauptkategorien mit Unterkategorien als Untermenü: „Allgemein“ und die Unterkategorien.
    @ViewBuilder
    private func categoryMenu(for ids: Set<CollectionItem.ID>) -> some View {
        let current = Set(visibleItems.filter { ids.contains($0.id) }.map { $0.category ?? "" })
        let categories = collections.categories
        Menu("Kategorie") {
            ForEach(categories.topLevel) { parent in
                let children = categories.children(of: parent.key)
                if children.isEmpty {
                    assignButton(parent.title, key: parent.key, ids: ids, current: current)
                } else {
                    Menu(parent.title) {
                        assignButton(EmergencyCategories.generalTitle, key: parent.key, ids: ids, current: current)
                        Divider()
                        ForEach(children) { child in
                            assignButton(child.title, key: child.key, ids: ids, current: current)
                        }
                    }
                }
            }
        }
    }

    private func assignButton(_ title: String, key: String, ids: Set<CollectionItem.ID>, current: Set<String>) -> some View {
        Button {
            Task { await collections.setCategory(key, paths: Array(ids), in: id) }
        } label: {
            if current == [key] {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<CollectionItem.ID>) -> some View {
        let paths = Array(ids)
        if tab != .accepted {
            Button("In die Mappe aufnehmen") { decide(.accepted, paths: paths) }
        }
        if tab != .rejected {
            Button("Ausschließen") { decide(.rejected, paths: paths) }
        }
        if tab != .suggested {
            Button("Zurück zu den Vorschlägen") { decide(.suggested, paths: paths) }
        }
        if isEmergency, !ids.isEmpty {
            categoryMenu(for: ids)
        }
        if tab == .suggested, ids.count == 1, let item = visibleItems.first(where: { $0.id == ids.first }),
           !CollectionFolders.ancestors(of: item.path).isEmpty {
            Menu("Ordner ausschließen") {
                Section("Vorschläge aus diesem Ordner ausblenden") {
                    excludeFolderButtons(for: item)
                }
            }
        }
        if ids.count == 1, let item = visibleItems.first(where: { $0.id == ids.first }) {
            Divider()
            Button("Öffnen") { collections.openFile(item) }
            Button("Im Finder anzeigen") { collections.revealInFinder(item) }
            Button("Pfad kopieren") { collections.copyPath(item) }
        }
    }

    // MARK: Aktionen

    /// Gehört die Zeile zu einer Mehrfachauswahl, wirken ✓ und ✕ auf alle markierten Dokumente.
    private func targets(for item: CollectionItem) -> [String] {
        selection.contains(item.id) && selection.count > 1 ? Array(selection) : [item.path]
    }

    /// Entscheidung setzen und die Auswahl auf das nächste Dokument weiterschieben – so lässt sich zügig prüfen.
    private func decide(_ status: CollectionItemStatus, paths: [String]) {
        let changed = Set(paths)
        let list = visibleItems
        let lastIndex = list.lastIndex { changed.contains($0.id) } ?? -1
        let next = list.dropFirst(lastIndex + 1).first { !changed.contains($0.id) }
            ?? list.prefix(max(lastIndex, 0)).last { !changed.contains($0.id) }
        Task {
            await collections.setStatus(status, paths: paths, in: id)
            selection = next.map { [$0.id] } ?? []
            listFocused = true
        }
    }

    /// Beim ersten Laden: Gibt es nichts zu prüfen, aber schon Dokumente in der Mappe, direkt diese zeigen.
    private func chooseInitialTabIfNeeded() {
        guard !didChooseInitialTab, mode != .checklist, collection != nil, !collections.items.isEmpty else { return }
        didChooseInitialTab = true
        tab = collections.items(.suggested).isEmpty && !collections.items(.accepted).isEmpty ? .accepted : .suggested
    }

    private var previewTarget: PreviewTarget? {
        let item: CollectionItem?
        switch mode {
        case .checklist:
            item = nil
        case .documents:
            item = selection.count == 1 ? visibleItems.first { $0.id == selection.first } : nil
        case .overview:
            item = collections.overviewItems.first { $0.path == overviewPreviewPath }
        }
        guard let item, !collections.missingPaths.contains(item.path) else { return nil }
        return PreviewTarget(path: item.path, location: item.location, passageText: item.passage, terms: terms(for: item))
    }
}
