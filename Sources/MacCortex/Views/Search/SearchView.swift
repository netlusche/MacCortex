import SwiftUI

struct SearchView: View {
    @Environment(SearchController.self) private var search
    @Environment(AppCoordinator.self) private var coordinator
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
            content
                .frame(maxWidth: ContentWidth.list, maxHeight: .infinity)
                .frame(maxWidth: .infinity)
        }
        .onAppear { focusSearchField() }
        .onChange(of: coordinator.searchFocusRequest) { focusSearchField() }
        .onChange(of: search.results) { _, results in
            if let selection, !results.contains(where: { $0.id == selection }) {
                self.selection = nil
            }
        }
        .onChange(of: selection) { previewPassageID = nil }
        .inspector(isPresented: inspectorBinding) {
            DocumentPreview(target: previewTarget)
                .inspectorColumnWidth(min: 280, ideal: 400, max: 800)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    withAnimation { previewVisible.toggle() }
                } label: {
                    Label("Vorschau", systemImage: "sidebar.trailing")
                }
                .help(previewVisible ? "Vorschau ausblenden (Leertaste)" : "Vorschau einblenden (Leertaste)")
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
        return PreviewTarget(path: result.path, location: passage.location, passageText: passage.text, terms: search.terms)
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
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.title3)
                .foregroundStyle(.secondary)

            TextField("Frag dein Second Brain …", text: query)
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
                .help("Suche leeren (esc)")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: Inhalt

    @ViewBuilder
    private var content: some View {
        if search.modelMismatch {
            ContentUnavailableView {
                Label("Index passt nicht zum Embedding-Modell", systemImage: "arrow.triangle.2.circlepath")
            } description: {
                Text("Baue den Index in der Übersicht mit dem gewählten Modell neu auf, damit die Suche vergleichbare Ergebnisse liefert.")
            } actions: {
                Button("Zur Übersicht", action: onShowDashboard)
            }
        } else if !search.hasIndex && !search.isLoadingIndex {
            ContentUnavailableView {
                Label("Noch nichts indexiert", systemImage: "books.vertical")
            } description: {
                Text("Füge in der Übersicht einen Ordner hinzu. Sobald Dokumente indexiert sind, kannst du hier suchen.")
            } actions: {
                Button("Zur Übersicht", action: onShowDashboard)
            }
        } else {
            switch search.phase {
            case .idle:
                ContentUnavailableView(
                    "Frag dein Second Brain",
                    systemImage: "sparkle.magnifyingglass",
                    description: Text("Beschreibe, was du suchst – gern als ganze Frage.\n↓ wählt einen Treffer · Leertaste zeigt die Vorschau · ⏎ öffnet · ⌘⏎ zeigt im Finder")
                )
            case .noResults:
                ContentUnavailableView(
                    "Keine passenden Stellen gefunden",
                    systemImage: "magnifyingglass",
                    description: Text("Versuch es mit anderen Worten oder einer ganzen Frage.")
                )
            case .failed(let message):
                ContentUnavailableView {
                    Label("Suche nicht möglich", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Erneut versuchen") { search.searchNow() }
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
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)

            List(search.results, selection: $selection) { result in
                SearchResultRow(
                    result: result,
                    terms: search.terms,
                    previewedPassageID: selection == result.id && previewVisible ? (previewPassageID ?? result.best.id) : nil,
                    onPreviewPassage: { passage in
                        selection = result.id
                        previewPassageID = passage.id
                        previewVisible = true
                    }
                )
                .tag(result.id)
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .focused($focus, equals: .results)
            .contextMenu(forSelectionType: DocumentResult.ID.self) { ids in
                if let result = result(for: ids.first) {
                    Button("Öffnen") { search.open(result) }
                    Button("Im Finder anzeigen") { search.revealInFinder(result) }
                    Divider()
                    Button("Pfad kopieren") { search.copyPath(result) }
                }
            } primaryAction: { ids in
                // Doppelklick bzw. ⏎
                if let result = result(for: ids.first) { search.open(result) }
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
            .onKeyPress(.upArrow) {
                guard selection == search.results.first?.id else { return .ignored }
                focus = .field
                return .handled
            }
        }
    }

    private var summary: String {
        let count = search.results.count
        var text = count == 1 ? "1 Dokument" : "\(count) Dokumente"
        if let duration = search.lastDuration {
            text += " · \(String(format: "%.2f", duration)) s"
        }
        return text
    }

    private func result(for id: DocumentResult.ID?) -> DocumentResult? {
        guard let id else { return nil }
        return search.results.first { $0.id == id }
    }
}
