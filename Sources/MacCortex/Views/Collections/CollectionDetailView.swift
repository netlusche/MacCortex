import SwiftUI

/// Eine Mappe: Vorschläge prüfen, aufgenommene und ausgeschlossene Dokumente, Vorschau.
struct CollectionDetailView: View {
    let id: Int64

    @Environment(CollectionsController.self) private var collections
    @Environment(ChatController.self) private var chat
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(LargePreviewController.self) private var largePreview
    @Environment(SearchController.self) private var search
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
        guard let category = categories.category(key) else { return String(localized: "No Category") }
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
        .navigationTitle(collection?.name ?? String(localized: "Collection"))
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
        .onChange(of: largePreview.isPresented) { _, shown in
            // Nach der großen Vorschau zurück in die Liste – die Auswahl ist mitgewandert.
            if !shown, mode == .documents, !selection.isEmpty { listFocused = true }
        }
        .onChange(of: tab) { selection = [] }
        .onChange(of: categoryFilter) { selection = [] }
        .inspector(isPresented: $previewVisible) {
            DocumentPreview(
                target: previewTarget,
                placeholder: mode == .documents && selection.count > 1
                    ? "\(selection.count) documents selected."
                    : "Select a document to view it here.",
                headerAccessory: mode == .documents ? previewFolderMenu : nil,
                onEnlarge: showLargePreview,
                onSimilar: { target in
                    search.showSimilar(to: target.path)
                    coordinator.show(.search)
                }
            )
                .inspectorColumnWidth(min: 280, ideal: 380, max: 800)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    guard let collection else { return }
                    chat.startChat(in: .collection(id: collection.id, name: collection.name))
                    coordinator.selection = .chat
                } label: {
                    Label("Ask in Chat", systemImage: "bubble.left.and.text.bubble.right")
                }
                .help("Ask questions about the documents in this collection")
                .disabled(collection == nil || !collections.items.contains { $0.status == .accepted })

                Menu {
                    if isEmergency {
                        Button("Edit …") { editingEmergency = collection }
                    } else {
                        Button("Edit …") { editing = collection }
                    }
                    Divider()
                    Button("Delete Collection …", role: .destructive) { deleting = collection }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .help("Edit or delete collection")
                .disabled(collection == nil)

                Button {
                    withAnimation { previewVisible.toggle() }
                } label: {
                    Label("Preview", systemImage: "sidebar.trailing")
                }
                .help(previewVisible ? String(localized: "Hide Preview (Space)") : String(localized: "Show Preview (Space)"))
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
            Button(source == .accepted ? String(localized: "Take Out") : String(localized: "Suggest Again")) {
                Task { await collections.moveAll(from: source, to: .suggested, category: categoryFilter, in: id) }
            }
        } message: { _ in
            Text("They appear again under “Suggestions”. Your files remain unchanged.")
        }
    }

    // MARK: Kopf

    /// Thema der Mappe und Umschalter „Dokumente | Übersicht“ – in beiden Ansichten an derselben Stelle.
    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            if let collection {
                if collection.kind == .emergency {
                    Label("Important personal papers by category", systemImage: "cross.case")
                        .font(.hint)
                        .foregroundStyle(.secondary)
                } else {
                    Label {
                        Text(collection.topic)
                            .lineLimit(2)
                            .textSelection(.enabled)
                    } icon: {
                        Image(systemName: "text.magnifyingglass")
                    }
                    .font(.hint)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            Picker("View", selection: $mode) {
                if isEmergency {
                    Text("Checklist").tag(Mode.checklist)
                }
                Text("Documents").tag(Mode.documents)
                Text("Overview").tag(Mode.overview)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Switch between document list and overview")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Picker("View", selection: $tab) {
                    Text("Suggestions \(collections.items(.suggested, category: categoryFilter).count)").tag(CollectionItemStatus.suggested)
                    Text("In Collection \(collections.items(.accepted, category: categoryFilter).count)").tag(CollectionItemStatus.accepted)
                    Text("Excluded \(collections.items(.rejected, category: categoryFilter).count)").tag(CollectionItemStatus.rejected)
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
        case nil: String(localized: "All Categories")
        case "": String(localized: "No Category")
        case let key?: categories.pathTitle(of: key) ?? String(localized: "All Categories")
        }
        return Menu(label) {
            filterButton(String(localized: "All Categories"), key: nil)
            Divider()
            ForEach(categories.topLevel) { parent in
                let children = categories.children(of: parent.key)
                if children.isEmpty {
                    filterButton(parent.title, key: parent.key)
                } else {
                    Menu(parent.title) {
                        filterButton(String(localized: "All in “\(parent.title)”"), key: parent.key)
                        Divider()
                        ForEach(children) { child in
                            filterButton(child.title, key: child.key)
                        }
                    }
                }
            }
            if collections.hasUncategorizedItems {
                Divider()
                filterButton(String(localized: "No Category"), key: "")
            }
        }
        .fixedSize()
        .help("Filter documents by category")
        .help("Show only documents of one category")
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
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
            .fixedSize()
            .help("Search for new matching documents")
            .accessibilityLabel("Refresh")
            .disabled(collections.isSearching(id) || collection == nil)
        }
    }

    /// Ein Sammel-Knopf je Reiter. Zurück zu den Vorschlägen nur nach Rückfrage – das macht viel Sortierarbeit rückgängig.
    @ViewBuilder
    private var bulkButton: some View {
        switch tab {
        case .suggested:
            Button("Accept All") {
                Task { await collections.moveAll(from: .suggested, to: .accepted, category: categoryFilter, in: id) }
            }
            .help("Add all open suggestions to the collection")
        case .accepted:
            Button("Take All Out") { confirmingBulk = .accepted }
                .help("Move all documents back to the suggestions – your files remain unchanged")
        case .rejected:
            Button("Suggest All Again") { confirmingBulk = .rejected }
                .help("Lift the exclusion for all – they appear as suggestions again")
        }
    }

    private func bulkConfirmationTitle(for source: CollectionItemStatus) -> String {
        let count = collections.items(source, category: categoryFilter).count
        switch (source == .accepted, count == 1) {
        case (true, true): return String(localized: "Take 1 document out of the collection?")
        case (true, false): return String(localized: "Take \(count) documents out of the collection?")
        case (false, true): return String(localized: "Suggest 1 document again?")
        case (false, false): return String(localized: "Suggest \(count) documents again?")
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch collections.activity(for: id) {
        case .searching:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(searchingText)
                Button("Cancel") { collections.cancelRefresh(id) }
                    .buttonStyle(.link)
            }
            .font(.detail)
            .foregroundStyle(.secondary)
        case .failed(let message):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                Text(message)
                    .lineLimit(2)
                Button("Try Again") { collections.refresh(id) }
                    .buttonStyle(.link)
            }
            .font(.detail)
        case .idle:
            HStack(spacing: 6) {
                if let exclusion = collections.lastFolderExclusion[id] {
                    // Mit Rückgängig-Link: die Tastenhinweise treten zurück, damit nichts abgeschnitten wird.
                    Text(exclusionText(exclusion))
                        .foregroundStyle(.secondary)
                    Button("Undo") {
                        Task { await collections.includeFolder(exclusion.folder, in: id) }
                    }
                    .buttonStyle(.link)
                } else {
                    if !collections.searchFolders.isEmpty {
                        SearchScopeHint(folders: collections.searchFolders)
                            .layoutPriority(-1)
                        Text(verbatim: "·")
                            .foregroundStyle(.secondary)
                    }
                    Text(statusText)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.detail)
            .lineLimit(1)
        }
    }

    private var searchingText: String {
        if let progress = collections.searchProgress[id], progress.total > 0 {
            return String(localized: "Searching categories … \(min(progress.done + 1, progress.total)) of \(progress.total)")
        }
        return String(localized: "Searching for matching documents …")
    }

    private func exclusionText(_ exclusion: (folder: String, hidden: Int)) -> String {
        let name = CollectionFolders.displayName(exclusion.folder)
        return switch exclusion.hidden {
        case 0: String(localized: "Folder “\(name)” excluded")
        case 1: String(localized: "1 suggestion from “\(name)” hidden")
        default: String(localized: "\(exclusion.hidden) suggestions from “\(name)” hidden")
        }
    }

    private var statusText: String {
        var parts: [String] = []
        if let result = collections.lastRefreshResult[id] {
            let found: String = switch result.added {
            case 0: String(localized: "No new matching documents found")
            case 1: String(localized: "1 new suggestion found")
            default: String(localized: "\(result.added) new suggestions found")
            }
            parts.append(found)
        }
        if let date = collection?.lastRefresh {
            parts.append(String(localized: "updated \(date.formatted(.relative(presentation: .named)))"))
        }
        if selection.count > 1 {
            // Mehrfachauswahl: nur die Aktionen nennen, die in diesem Reiter wirken.
            var hint = String(localized: "\(selection.count) selected")
            if tab != .accepted { hint += String(localized: " · ⏎ add") }
            if tab != .rejected { hint += String(localized: " · ⌫ exclude") }
            parts.append(hint)
        } else if tab == .suggested, !visibleItems.isEmpty {
            parts.append(String(localized: "⏎ add · ⌫ exclude · Space preview"))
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
                Text("MacCortex is searching for matching documents …")
                    .foregroundStyle(.secondary)
            }
        } else if tab == .rejected, !collections.excludedFolders.isEmpty {
            VStack(spacing: 0) {
                excludedFoldersSection
                Divider()
                if visibleItems.isEmpty {
                    Text("No individually excluded documents.")
                        .font(.hint)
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
            Text("Excluded Folders")
                .font(.detail.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(collections.excludedFolders, id: \.self) { folder in
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.minus")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(CollectionFolders.displayName(folder))
                            .font(.hint.weight(.medium))
                        Text(folderDetails(folder))
                            .font(.detail)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .help(CollectionFolders.displayPath(folder))
                    Spacer(minLength: 8)
                    Button("Allow Again") {
                        Task { await collections.includeFolder(folder, in: id) }
                    }
                    .help("Show suggestions from this folder again")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func folderDetails(_ folder: String) -> String {
        let count = collections.suggestionCount(in: folder)
        let hidden = count == 1 ? String(localized: "1 suggestion hidden") : String(localized: "\(count) suggestions hidden")
        return hidden + " · " + CollectionFolders.displayPath(folder)
    }

    // MARK: Ordner ausschließen

    /// Untermenü mit dem Ordner des Dokuments und bis zu zwei übergeordneten Ordnern.
    @ViewBuilder
    private func excludeFolderButtons(for item: CollectionItem) -> some View {
        ForEach(CollectionFolders.ancestors(of: item.path), id: \.self) { folder in
            let count = collections.suggestionCount(in: folder)
            let name = CollectionFolders.displayName(folder)
            Button(count == 1 ? String(localized: "“\(name)” – 1 suggestion") : String(localized: "“\(name)” – \(count) suggestions")) {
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
                Section("Hide suggestions from this folder") {
                    excludeFolderButtons(for: item)
                }
            } label: {
                Image(systemName: "folder.badge.minus")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Exclude Folder")
            .accessibilityLabel("Exclude Folder")
        )
    }

    @ViewBuilder
    private var emptyState: some View {
        switch tab {
        case .suggested:
            let nothingAccepted = collections.items(.accepted, category: categoryFilter).isEmpty
            ContentUnavailableView {
                Label("No open suggestions", systemImage: "checkmark.circle")
            } description: {
                Text(!nothingAccepted
                     ? String(localized: "Everything reviewed. “Refresh” searches for new matching documents later.")
                     : isEmergency
                        ? String(localized: "MacCortex found nothing suitable here. Add search terms to the category – or set it to “Doesn’t apply” in the checklist.")
                        : String(localized: "MacCortex found nothing suitable on this topic. Try other or additional terms."))
            } actions: {
                if nothingAccepted {
                    if isEmergency {
                        Button("Edit Categories …") { editingEmergency = collection }
                    } else {
                        Button("Edit Topic …") { editing = collection }
                    }
                }
            }
        case .accepted:
            ContentUnavailableView(
                "Nothing in the collection yet",
                systemImage: "folder",
                description: Text("Add suggestions with ✓ or ⏎.")
            )
        case .rejected:
            ContentUnavailableView(
                "Nothing excluded",
                systemImage: "xmark.circle",
                description: Text("Excluded documents don’t reappear as suggestions, even after a refresh.")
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
        .onKeyPress(keys: ["y"]) { press in
            guard press.modifiers.contains(.command), selection.count == 1 else { return .ignored }
            showLargePreview()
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
        Menu("Category") {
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
            Button("Add to Collection") { decide(.accepted, paths: paths) }
        }
        if tab != .rejected {
            Button("Exclude") { decide(.rejected, paths: paths) }
        }
        if tab != .suggested {
            Button("Back to Suggestions") { decide(.suggested, paths: paths) }
        }
        if isEmergency, !ids.isEmpty {
            categoryMenu(for: ids)
        }
        if tab == .suggested, ids.count == 1, let item = visibleItems.first(where: { $0.id == ids.first }),
           !CollectionFolders.ancestors(of: item.path).isEmpty {
            Menu("Exclude Folder") {
                Section("Hide suggestions from this folder") {
                    excludeFolderButtons(for: item)
                }
            }
        }
        if ids.count == 1, let item = visibleItems.first(where: { $0.id == ids.first }) {
            Divider()
            Button("Open") { collections.openFile(item) }
            Button("Reveal in Finder") { collections.revealInFinder(item) }
            Button("Copy Path") { collections.copyPath(item) }
            Divider()
            Button("Similar Documents") {
                search.showSimilar(to: item.path)
                coordinator.show(.search)
            }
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

    /// Große Vorschau: in „Dokumente“ alle sichtbaren Dokumente des Reiters, in der Übersicht die der Übersicht.
    /// Dateien, die es nicht mehr gibt, werden übersprungen.
    private func showLargePreview() {
        let list: [CollectionItem]
        let currentPath: String?
        switch mode {
        case .checklist:
            return
        case .documents:
            list = visibleItems
            currentPath = selection.count == 1 ? selection.first : nil
        case .overview:
            list = collections.overviewItems
            currentPath = overviewPreviewPath
        }
        let items = list.filter { !collections.missingPaths.contains($0.path) }
        guard let currentPath, let index = items.firstIndex(where: { $0.path == currentPath }) else { return }
        let targets = items.map {
            PreviewTarget(path: $0.path, location: $0.location, passageText: $0.passage, terms: terms(for: $0))
        }
        let isOverview = mode == .overview
        largePreview.present(targets, at: index, from: .collection) { newIndex in
            guard items.indices.contains(newIndex) else { return }
            if isOverview {
                overviewPreviewPath = items[newIndex].path
            } else {
                selection = [items[newIndex].id]
            }
        }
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
