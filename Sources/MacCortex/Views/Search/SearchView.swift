import SwiftUI

struct SearchView: View {
    @Environment(SearchController.self) private var search
    @Environment(IndexingController.self) private var indexing
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(CollectionsController.self) private var collections
    @Environment(LargePreviewController.self) private var largePreview
    @Environment(MediaController.self) private var media
    @FocusState private var focus: Focus?
    @State private var selection: DocumentResult.ID?
    /// Eine der „weiteren Stellen“ des ausgewählten Treffers; nil = beste Stelle.
    @State private var previewPassageID: SearchPassage.ID?
    @AppStorage("searchPreviewVisible") private var previewVisible = true

    var onShowDashboard: () -> Void

    private enum Focus: Hashable {
        case field, results
    }

    var body: some View {
        @Bindable var search = search

        VStack(spacing: 0) {
            searchField(query: $search.query)
                .frame(maxWidth: ContentWidth.list)
                .frame(maxWidth: .infinity)
            Divider()
            if indexing.largeSyncTotal != nil {
                LargeSyncNotice(showsControls: true)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .frame(maxWidth: ContentWidth.list)
                    .frame(maxWidth: .infinity)
            }
            content
                .frame(maxWidth: ContentWidth.list, maxHeight: .infinity)
                .frame(maxWidth: .infinity)
        }
        .onAppear { focusSearchField() }
        .task { if !collections.isLoaded { await collections.loadList() } }
        .onChange(of: coordinator.searchFocusRequest) { focusSearchField() }
        .onChange(of: search.results) { _, results in
            if let selection, !results.contains(where: { $0.id == selection }) {
                self.selection = nil
            }
        }
        .onChange(of: selection) { previewPassageID = nil }
        .onChange(of: search.similarSource) { old, new in
            // In „Ähnliche Dokumente“ ist das Ausgangsdokument (erste Zeile) ausgewählt.
            if let new {
                selection = new
                return
            }
            // Zurück aus „Ähnliche Dokumente“: das Ausgangsdokument wieder auswählen.
            guard let old else { return }
            selection = search.results.contains { $0.id == old } ? old : nil
            if selection != nil { focus = .results }
        }
        .onChange(of: search.query) {
            collections.dismissAddition(from: .search)
            search.folderNotice = nil
        }
        .onChange(of: largePreview.isPresented) { _, shown in
            // Nach der großen Vorschau zurück in die Liste – die Auswahl ist mitgewandert.
            if !shown, selection != nil { focus = .results }
        }
        .inspector(isPresented: inspectorBinding) {
            DocumentPreview(target: previewTarget, headerAccessory: previewTarget.flatMap { target in
                // Von Dateien ohne durchsuchten Inhalt gibt es nichts für eine Mappe.
                target.unsearchedContent != nil ? nil : AnyView(AddToCollectionMenu(
                    document: CollectionDocument(path: target.path, location: target.location, passage: target.passageText),
                    origin: .search, style: .icon
                ))
            }, onEnlarge: showLargePreview, onSimilar: { search.showSimilar(to: $0.path) })
                .inspectorColumnWidth(min: 280, ideal: 400, max: 800)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    withAnimation { previewVisible.toggle() }
                } label: {
                    Label("Preview", systemImage: "sidebar.trailing")
                }
                .help(previewVisible ? String(localized: "Hide Preview (Space)") : String(localized: "Show Preview (Space)"))
                .disabled(!showsResultList)
            }
        }
    }

    // MARK: Vorschau

    /// Die Vorschau erscheint nur neben einer Trefferliste.
    private var showsResultList: Bool {
        guard !search.modelMismatch, search.hasIndex || search.isLoadingIndex else { return false }
        switch search.phase {
        case .results: return true
        case .searching: return !search.results.isEmpty
        default: return false
        }
    }

    private var inspectorBinding: Binding<Bool> {
        Binding(
            get: { previewVisible && showsResultList },
            set: { visible in
                // Nur echte Nutzeraktionen merken, nicht das Ausblenden mangels Treffern.
                if showsResultList { previewVisible = visible }
            }
        )
    }

    private var previewTarget: PreviewTarget? {
        guard let result = result(for: selection) else { return nil }
        let passage = result.more.first { $0.id == previewPassageID } ?? result.best
        return PreviewTarget(
            path: result.path, location: passage.location, passageText: passage.text, terms: search.terms,
            unsearchedContent: result.unsearchedContent
        )
    }

    /// Fokus ins Suchfeld und vorhandenen Text markieren – so kann man nach ⌥Space sofort lostippen.
    private func focusSearchField() {
        focus = .field
        DispatchQueue.main.async {
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        }
    }

    // MARK: Suchfeld

    private func searchField(query: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            searchInput(query: query)
            // Filter unter dem Text des Suchfelds – das unsichtbare Symbol hält die Einrückung.
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .hidden()
                    .frame(height: 0)
                VStack(alignment: .leading, spacing: 6) {
                    SearchFilterBar()
                    if let notice = search.folderNotice {
                        // Zeichen statt Symbol wie in den Mappen.
                        (Text(verbatim: "⚠︎ ").foregroundStyle(.orange) + Text(notice))
                            .font(.hint)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private func searchInput(query: Binding<String>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.title3)
                .foregroundStyle(.secondary)

            if let source = search.similarSource {
                SimilarSourceChip(path: source) { search.endSimilar() }
            }

            let placeholder: LocalizedStringKey = search.similarSource == nil ? "Ask your Second Brain …" : "Type to search instead …"
            TextField(placeholder, text: query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($focus, equals: .field)
                .onSubmit { search.searchNow() }
                .onKeyPress(.downArrow) {
                    guard let first = search.results.first else { return .ignored }
                    selection = selection ?? first.id
                    focus = .results
                    return .handled
                }
                .onKeyPress(.escape) {
                    if search.similarSource != nil {
                        search.endSimilar()
                        return .handled
                    }
                    guard !search.query.isEmpty else { return .ignored }
                    search.clear()
                    return .handled
                }

            if search.phase == .searching || search.isLoadingIndex {
                ProgressView()
                    .controlSize(.small)
            }

            if !search.query.isEmpty {
                Button {
                    search.clear()
                    focus = .field
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear search (esc)")
            }
        }
    }

    // MARK: Inhalt

    @ViewBuilder
    private var content: some View {
        if search.modelMismatch {
            ContentUnavailableView {
                Label("Index doesn’t match the embedding model", systemImage: "arrow.triangle.2.circlepath")
            } description: {
                Text("Rebuild the index in the overview with the selected model so that search returns comparable results.")
            } actions: {
                Button("Go to Overview", action: onShowDashboard)
            }
        } else if !search.hasIndex && !search.isLoadingIndex {
            ContentUnavailableView {
                Label("Nothing indexed yet", systemImage: "books.vertical")
            } description: {
                Text("Add a folder in the overview. As soon as documents are indexed, you can search here.")
            } actions: {
                Button("Go to Overview", action: onShowDashboard)
            }
        } else {
            switch search.phase {
            case .idle:
                ContentUnavailableView(
                    "Ask your Second Brain",
                    systemImage: "sparkle.magnifyingglass",
                    description: Text("Describe what you’re looking for – a whole question works well.\n↓ selects a result · Space shows the preview · ⏎ opens · ⌘⏎ reveals in Finder")
                )
            case .noResults where search.similarSource != nil:
                ContentUnavailableView {
                    Label("No similar documents found", systemImage: "doc.on.doc")
                } description: {
                    Text(search.filter.isEmpty
                         ? "No other document in the index is close enough in content."
                         : "Nothing similar matches these filters.")
                } actions: {
                    if !search.filter.isEmpty {
                        Button("Remove Filters") { search.removeFilters() }
                    }
                    Button("Back to Search") { search.endSimilar() }
                }
            case .noResults where !search.filter.isEmpty:
                ContentUnavailableView {
                    Label("No matching passages found", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("Nothing matches these filters. Try other words or remove the filters.")
                } actions: {
                    Button("Remove Filters") { search.removeFilters() }
                }
            case .noResults:
                ContentUnavailableView(
                    "No matching passages found",
                    systemImage: "magnifyingglass",
                    description: Text("Try other words or a whole question.")
                )
            case .failed(let message):
                ContentUnavailableView {
                    Label("Search not possible", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") { search.searchNow() }
                }
            case .searching where search.results.isEmpty:
                ProgressView()
            case .searching, .results:
                resultList
            }
        }
    }

    private var resultList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(summary)
                .font(.detail)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)

            List(search.results, selection: $selection) { result in
                Group {
                    if let hit = result.media {
                        MediaResultRow(result: result, hit: hit, isSource: search.isSimilarSource(result))
                    } else {
                        SearchResultRow(
                            result: result,
                            terms: search.terms,
                            previewedPassageID: selection == result.id && previewVisible ? (previewPassageID ?? result.best.id) : nil,
                            onPreviewPassage: { passage in
                                selection = result.id
                                previewPassageID = passage.id
                                previewVisible = true
                            },
                            isSource: search.isSimilarSource(result)
                        )
                    }
                }
                .tag(result.id)
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .focused($focus, equals: .results)
            .contextMenu(forSelectionType: DocumentResult.ID.self) { ids in
                if let result = result(for: ids.first), let hit = result.media {
                    mediaMenu(result, hit: hit)
                } else if let result = result(for: ids.first) {
                    Button("Open") { search.open(result) }
                    Button("Reveal in Finder") { search.revealInFinder(result) }
                    Divider()
                    Button("Similar Documents") { search.showSimilar(to: result.path) }
                        .disabled(search.isSimilarSource(result) || result.unsearchedContent != nil)
                    Divider()
                    Button("Copy Path") { search.copyPath(result) }
                    Button("Search Only in This Folder") { search.searchOnly(inFolderOf: result) }
                        .disabled(search.filter.folders == [(result.path as NSString).deletingLastPathComponent])
                    if result.unsearchedContent == nil {
                        Divider()
                        AddToCollectionMenu(
                            document: CollectionDocument(path: result.path, location: result.best.location, passage: result.best.text),
                            origin: .search
                        )
                    }
                }
            } primaryAction: { ids in
                // Doppelklick bzw. ⏎ – Medien werden abgespielt.
                if let result = result(for: ids.first) {
                    if let hit = result.media { MediaPlayer.play(hit) } else { search.open(result) }
                }
            }
            .onKeyPress(keys: [.return]) { press in
                guard press.modifiers.contains(.command), let result = result(for: selection) else { return .ignored }
                search.revealInFinder(result)
                return .handled
            }
            .onKeyPress(.space) {
                withAnimation { previewVisible.toggle() }
                return .handled
            }
            .onKeyPress(keys: ["y"]) { press in
                guard press.modifiers.contains(.command), selection != nil else { return .ignored }
                showLargePreview()
                return .handled
            }
            .onKeyPress(.upArrow) {
                guard selection == search.results.first?.id else { return .ignored }
                focus = .field
                return .handled
            }
            .onKeyPress(.escape) {
                guard search.similarSource != nil else { return .ignored }
                search.endSimilar()
                return .handled
            }
        }
        .collectionAdditionNotice(for: .search)
        .newCategoryPrompt(for: .search)
    }

    private var summary: String {
        let count = search.foundCount
        var text = if search.similarSource != nil {
            count == 1 ? String(localized: "1 similar document") : String(localized: "\(count) similar documents")
        } else {
            count == 1 ? String(localized: "1 document") : String(localized: "\(count) documents")
        }
        if let duration = search.lastDuration {
            text += " · \(String(format: "%.2f", duration)) s"
        }
        return text
    }

    /// Große Vorschau: alle Treffer zum Blättern, beim ausgewählten die gerade gezeigte Stelle.
    private func showLargePreview() {
        let results = search.results
        guard let selection, let index = results.firstIndex(where: { $0.id == selection }) else { return }
        let targets = results.map { result in
            let passage = result.id == selection ? (result.more.first { $0.id == previewPassageID } ?? result.best) : result.best
            return PreviewTarget(
                path: result.path, location: passage.location, passageText: passage.text, terms: search.terms,
                unsearchedContent: result.unsearchedContent
            )
        }
        largePreview.present(targets, at: index, from: .search) { newIndex in
            guard results.indices.contains(newIndex) else { return }
            self.selection = results[newIndex].id
        }
    }

    private func result(for id: DocumentResult.ID?) -> DocumentResult? {
        guard let id else { return nil }
        return search.results.first { $0.id == id }
    }

    /// Rechtsklick auf ein Album oder einen Film.
    @ViewBuilder
    private func mediaMenu(_ result: DocumentResult, hit: MediaHit) -> some View {
        if hit.playableVersion != nil {
            if let track = hit.matchedTrack {
                Button("Play “\(track.title)”") { MediaPlayer.play(track, of: hit) }
            }
            Button(hit.kind == .album ? "Play Album" : "Play Film") { MediaPlayer.play(hit) }
        } else if let library = media.libraries.first(where: { $0.id == hit.preferred?.libraryID })?.library,
                  library.remountURL != nil {
            Button("Connect “\(library.name)”") { Task { await media.connect(library) } }
        }
        Button("Reveal in Finder") {
            if let version = hit.playableVersion {
                NSWorkspace.shared.activateFileViewerSelecting(version.parts.map { URL(fileURLWithPath: $0.path) })
            }
        }
        .disabled(hit.playableVersion == nil)
        Divider()
        Button("Similar Documents") { search.showSimilar(to: result.path) }
            .disabled(search.isSimilarSource(result))
        Divider()
        // Passt die Suche auf einen Song, beide anbieten – mit Namen, damit klar ist, welcher Eintrag was meint.
        if hit.kind == .album, let track = hit.matchedTrack {
            AddToMediaCollectionMenu.song(track, of: hit, named: true)
            AddToMediaCollectionMenu.item(hit, named: true)
        } else {
            AddToMediaCollectionMenu.item(hit)
        }
    }
}

/// Ausgangsdokument von „Ähnliche Dokumente“ im Suchfeld; ✕ führt zurück zur Suche davor.
private struct SimilarSourceChip: View {
    let path: String
    let onClose: () -> Void

    private var name: String { (path as NSString).lastPathComponent }

    var body: some View {
        HStack(spacing: 4) {
            Label {
                Text("Similar to “\(name)”")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 340)
            } icon: {
                Image(systemName: "doc.on.doc")
            }
            .help((path as NSString).abbreviatingWithTildeInPath)

            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .help("Back to the previous search (esc)")
            .accessibilityLabel("Back to the previous search")
        }
        .scopeChipStyle(isActive: true)
        // So breit wie nötig, lange Namen werden in der Mitte gekürzt.
        .fixedSize()
    }
}
