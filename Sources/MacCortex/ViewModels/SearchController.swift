import AppKit
import Foundation
import Observation

/// Zustand der semantischen Suche: Live-Suche mit Entprellung, Vektorindex im Speicher.
@MainActor
@Observable
final class SearchController {
    enum Phase: Equatable {
        case idle
        case searching
        case results
        case noResults
        case failed(String)
    }

    static let minimumQueryLength = 3
    static let debounce: Duration = .milliseconds(400)

    var query = "" {
        didSet {
            guard query != oldValue, !isSettingQuery else { return }
            // Tippen beendet „Ähnliche Dokumente“ und startet eine normale Suche.
            if similarSource != nil { leaveSimilar() }
            scheduleSearch()
        }
    }

    /// „Ähnliche Dokumente“: Pfad des Ausgangsdokuments, solange die Liste ähnliche Dokumente zeigt.
    private(set) var similarSource: String?

    private(set) var phase: Phase = .idle
    private(set) var results: [DocumentResult] = []
    private(set) var terms: [String] = []
    private(set) var lastDuration: TimeInterval?
    private(set) var indexedChunks = 0
    private(set) var isLoadingIndex = false

    /// Filter nach Dateityp, Ordner und Zeitraum – gilt für jede weitere Suche, solange die App läuft.
    var filter = SearchFilter() {
        didSet {
            guard filter != oldValue else { return }
            folderNotice = nil
            if !results.isEmpty || phase == .noResults || phase == .searching { searchNow() }
        }
    }
    /// Eingelesene Dateien je Typgruppe – das Typ-Menü zeigt nur vorhandene Gruppen.
    private(set) var kindCounts: [SearchKindGroup: Int] = [:]
    /// Hinweis, wenn gewählte Ordner nicht im Index liegen.
    var folderNotice: String?

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let ollama: OllamaController
    @ObservationIgnored private let indexing: IndexingController
    @ObservationIgnored private var index = VectorIndex.empty
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    /// Zuletzt eingeschränkter Index – beim Weitertippen mit gleichem Filter wiederverwendet.
    @ObservationIgnored private var filteredIndex: (filter: ResolvedSearchFilter, index: VectorIndex)?
    /// Zählt neu geladene Indizes – ein eingeschränkter Index vom alten Stand wird nicht gemerkt.
    @ObservationIgnored private var indexGeneration = 0
    /// Die Suche vor „Ähnliche Dokumente“ – ✕ bzw. esc stellt sie wieder her.
    @ObservationIgnored private var savedSearch: (query: String, results: [DocumentResult], terms: [String], phase: Phase, duration: TimeInterval?)?
    @ObservationIgnored private var isSettingQuery = false
    /// Zeile des Ausgangsdokuments über den ähnlichen (aus der Trefferliste übernommen, sonst der Dokumentanfang).
    @ObservationIgnored private var similarSourceResult: DocumentResult?

    init(settings: AppSettings, ollama: OllamaController, indexing: IndexingController) {
        self.settings = settings
        self.ollama = ollama
        self.indexing = indexing
    }

    var modelMismatch: Bool { indexing.modelMismatch != nil }
    var hasIndex: Bool { indexedChunks > 0 }
    /// Aktueller Vektorindex – wird auch vom Chat genutzt.
    var currentIndex: VectorIndex { index }

    // MARK: Vektorindex

    /// Lädt alle Embeddings im Hintergrund; bis dahin bleibt der alte Index nutzbar.
    func reloadIndex() {
        guard let store = indexing.store else { return }
        reloadTask?.cancel()
        isLoadingIndex = true
        reloadTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) { () -> VectorIndex? in
                guard let matrix = try? await store.loadEmbeddings() else { return nil }
                return VectorIndex(matrix)
            }.value
            guard let self, !Task.isCancelled else { return }
            if let loaded {
                self.index = loaded
                self.indexedChunks = loaded.count
                self.filteredIndex = nil
                self.indexGeneration += 1
            }
            if let counts = try? await store.fileCountsByKindGroup() { self.kindCounts = counts }
            self.isLoadingIndex = false
            // Offene Suche mit dem neuen Stand wiederholen.
            if !self.results.isEmpty || self.phase == .noResults { self.searchNow() }
        }
    }

    // MARK: Suche

    func searchNow() {
        debounceTask?.cancel()
        if similarSource != nil {
            startSimilarSearch()
        } else {
            startSearch(query)
        }
    }

    // MARK: Ähnliche Dokumente

    /// Zeigt Dokumente, die diesem ähneln; die bisherige Suche wird gemerkt.
    func showSimilar(to path: String) {
        if similarSource == nil {
            savedSearch = (query, results, terms, phase, lastDuration)
        }
        // Liegt das Dokument schon in der Liste, bleibt seine Fundstelle erhalten.
        similarSourceResult = results.first { $0.path == path }
        similarSource = path
        debounceTask?.cancel()
        setQuerySilently("")
        startSimilarSearch()
    }

    /// Zurück zur Suche davor (✕ bzw. esc).
    func endSimilar() {
        guard similarSource != nil else { return }
        let saved = savedSearch
        leaveSimilar()
        if let saved, saved.phase != .searching {
            setQuerySilently(saved.query)
            results = saved.results
            terms = saved.terms
            lastDuration = saved.duration
            phase = saved.phase
        } else {
            setQuerySilently(saved?.query ?? "")
            results = []
            terms = []
            phase = .idle
            if saved != nil { scheduleSearch() }
        }
    }

    private func leaveSimilar() {
        searchTask?.cancel()
        similarSource = nil
        similarSourceResult = nil
        savedSearch = nil
    }

    /// Die erste Zeile im Ähnlich-Modus ist das Ausgangsdokument.
    func isSimilarSource(_ result: DocumentResult) -> Bool {
        similarSource == result.path
    }

    /// Anzahl der Treffer ohne die Zeile des Ausgangsdokuments.
    var foundCount: Int {
        results.count - (results.first.map(isSimilarSource) == true ? 1 : 0)
    }

    private func setQuerySilently(_ text: String) {
        isSettingQuery = true
        query = text
        isSettingQuery = false
    }

    private func startSimilarSearch() {
        guard let source = similarSource, let store = indexing.store, !modelMismatch else { return }
        searchTask?.cancel()
        phase = .searching
        searchTask = Task { [weak self] in
            guard let self else { return }
            let started = Date()
            var filter = self.filter.resolved()
            do {
                // Album bzw. Film als Ausgangspunkt: nur Alben bzw. Filme – Dokumente passen dazu nicht.
                if let kind = try await store.mediaKind(forPath: source) {
                    filter.mediaKinds = [kind.rawValue]
                }
                let restricted = try await self.index(for: filter, store: store)
                guard !Task.isCancelled else { return }
                let finder = SimilarDocumentFinder(store: store)
                let preference = self.settings.filmVersionPreference
                let found = try await SearchService.attachMedia(
                    to: finder.find(similarTo: source, full: self.index, in: restricted),
                    store: store, preference: preference, query: nil
                )
                let anchor: DocumentResult?
                if let known = self.similarSourceResult {
                    anchor = known
                } else {
                    let plain = try await finder.sourceResult(for: source)
                    anchor = try await SearchService.attachMedia(
                        to: plain.map { [$0] } ?? [], store: store, preference: preference, query: nil
                    ).first
                }
                guard !Task.isCancelled, self.similarSource == source else { return }
                self.similarSourceResult = anchor
                // Ausgangsdokument oben, darunter die ähnlichen; ohne ähnliche bleibt es beim Hinweis „keine gefunden“.
                self.results = found.isEmpty ? [] : (anchor.map { [$0] } ?? []) + found
                self.terms = []
                self.lastDuration = Date().timeIntervalSince(started)
                self.phase = found.isEmpty ? .noResults : .results
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.results = []
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    private func scheduleSearch() {
        debounceTask?.cancel()
        let current = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard current.count >= Self.minimumQueryLength else {
            searchTask?.cancel()
            results = []
            terms = []
            phase = .idle
            return
        }
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            self?.startSearch(current)
        }
    }

    private func startSearch(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= Self.minimumQueryLength else { return }
        guard let store = indexing.store, !modelMismatch else { return }

        searchTask?.cancel()
        phase = .searching
        searchTask = Task { [weak self] in
            guard let self else { return }
            let started = Date()
            guard await self.ollama.ensureRunning() else {
                self.phase = .failed(SearchError.ollamaUnavailable.localizedDescription)
                return
            }
            var service = SearchService(
                store: store,
                embedder: OllamaEmbedder(service: self.ollama.service, modelName: self.settings.embeddingModel)
            )
            let filter = self.filter.resolved()
            service.filter = filter
            service.mediaPreference = self.settings.filmVersionPreference
            do {
                let index = try await self.index(for: filter, store: store)
                guard !Task.isCancelled else { return }
                let found = try await service.search(text, in: index)
                guard !Task.isCancelled else { return }
                self.results = found
                self.terms = SnippetBuilder.terms(in: text)
                self.lastDuration = Date().timeIntervalSince(started)
                self.phase = found.isEmpty ? .noResults : .results
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.results = []
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    func clear() {
        query = ""
    }

    /// Der Vektorindex, eingeschränkt auf die Abschnitte, die zum Filter passen (zwischengespeichert).
    private func index(for filter: ResolvedSearchFilter, store: IndexStore) async throws -> VectorIndex {
        guard !filter.isEmpty else { return index }
        if let filteredIndex, filteredIndex.filter == filter { return filteredIndex.index }
        let full = index
        let generation = indexGeneration
        let allowed = try await store.chunkIDs(matching: filter)
        let restricted = await Task.detached(priority: .userInitiated) { full.restricted(to: allowed) }.value
        // Nur merken, wenn der Index inzwischen nicht neu geladen wurde.
        if generation == indexGeneration { filteredIndex = (filter, restricted) }
        return restricted
    }

    // MARK: Filter

    func setFolders(_ folders: [String]) {
        let folders = CollectionFolders.withoutNested(folders)
        filter.folders = folders
        // Gemeinsame Liste „Zuletzt benutzt“ mit dem Chat.
        if !folders.isEmpty { settings.rememberChatScope(.folders(folders)) }
    }

    /// Ordner zur Auswahl hinzufügen; Hinweis, wenn welche nicht im Index liegen oder schon enthalten sind.
    func addFolders(_ accepted: [String], rejected: [String]) {
        let result = CollectionFolders.adding(accepted, to: filter.folders)
        if result.folders != filter.folders { setFolders(result.folders) }
        // Nach dem Setzen – eine Filteränderung räumt den Hinweis sonst gleich wieder weg.
        folderNotice = ScopeFolders.selectionNotice(rejected: rejected, covered: result.covered)
    }

    /// Einen Ordner aus der Auswahl nehmen – wird nicht unter „Zuletzt benutzt“ gemerkt.
    func removeFolder(_ folder: String) {
        filter.folders = CollectionFolders.removing(folder, from: filter.folders)
    }

    func searchOnly(inFolderOf result: DocumentResult) {
        setFolders([(result.path as NSString).deletingLastPathComponent])
    }

    func removeFilters() {
        filter = SearchFilter()
    }

    // MARK: Aktionen

    func open(_ result: DocumentResult) {
        NSWorkspace.shared.open(result.url)
    }

    func revealInFinder(_ result: DocumentResult) {
        NSWorkspace.shared.activateFileViewerSelecting([result.url])
    }

    func copyPath(_ result: DocumentResult) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result.path, forType: .string)
    }
}
