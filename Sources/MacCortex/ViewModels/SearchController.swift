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
        didSet { if query != oldValue { scheduleSearch() } }
    }

    private(set) var phase: Phase = .idle
    private(set) var results: [DocumentResult] = []
    private(set) var terms: [String] = []
    private(set) var lastDuration: TimeInterval?
    private(set) var indexedChunks = 0
    private(set) var isLoadingIndex = false

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let ollama: OllamaController
    @ObservationIgnored private let indexing: IndexingController
    @ObservationIgnored private var index = VectorIndex.empty
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?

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
            }
            self.isLoadingIndex = false
            // Offene Suche mit dem neuen Stand wiederholen.
            if !self.results.isEmpty || self.phase == .noResults { self.searchNow() }
        }
    }

    // MARK: Suche

    func searchNow() {
        debounceTask?.cancel()
        startSearch(query)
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
            let service = SearchService(
                store: store,
                embedder: OllamaEmbedder(service: self.ollama.service, modelName: self.settings.embeddingModel)
            )
            let index = self.index
            do {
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
