import AppKit
import Foundation
import Observation

/// Verbindet Einstellungen, Ollama und Pipeline mit der Oberfläche.
@MainActor
@Observable
final class IndexingController {
    enum Activity: Equatable {
        case idle
        case scanning
        case indexing(processed: Int, total: Int, file: String?)
    }

    enum Notice: Equatable {
        case ollamaUnavailable
        case cancelled
        case failed(String)
    }

    static let issueStatuses: [FileStatus] = [.failed, .noText, .cloudOnly, .tooLarge]

    private(set) var activity: Activity = .idle
    private(set) var isPaused = false
    private(set) var stats = IndexStats()
    private(set) var indexedModel: String?
    private(set) var issues: [FileStatus: [FileRecord]] = [:]
    private(set) var lastSummary: SyncSummary?
    private(set) var notice: Notice?

    var isSyncing: Bool { syncTask != nil }
    var hasIssues: Bool { issues.values.contains { !$0.isEmpty } }

    /// Index stammt von einem anderen Embedding-Modell als dem gewählten.
    var modelMismatch: (indexed: String, selected: String)? {
        guard let indexedModel, stats.chunkCount > 0,
              OllamaModel.normalizedName(indexedModel) != OllamaModel.normalizedName(settings.embeddingModel)
        else { return nil }
        return (indexedModel, settings.embeddingModel)
    }

    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored private let ollama: OllamaController
    @ObservationIgnored let store: IndexStore?
    /// Wird aufgerufen, wenn sich der Index (möglicherweise) geändert hat – z. B. um den Suchindex neu zu laden.
    @ObservationIgnored var onIndexChanged: (@MainActor () -> Void)?
    @ObservationIgnored private let gate = PauseGate()
    private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var workTask: Task<SyncSummary, Error>?
    @ObservationIgnored private var resyncRequested = false
    @ObservationIgnored private var cancelRequested = false
    @ObservationIgnored private var started = false

    let storeError: String?

    init(settings: AppSettings, ollama: OllamaController) {
        self.settings = settings
        self.ollama = ollama
        do {
            store = try IndexStore(url: IndexStore.defaultURL())
            storeError = nil
        } catch {
            store = nil
            storeError = error.localizedDescription
        }
    }

    // MARK: Lebenszyklus

    /// Beim App-Start: Statistik laden und – falls Ordner aktiv sind – synchronisieren.
    /// `allowOllamaLaunch: false` (Start per Anmeldung): nur synchronisieren, wenn Ollama bereits läuft.
    func start(allowOllamaLaunch: Bool = true) async {
        guard !started else { return }
        started = true
        await refresh()
        await prepareKeywordIndex()
        guard Self.shouldSyncOnStart(
            hasEnabledFolders: settings.hasEnabledFolders,
            allowOllamaLaunch: allowOllamaLaunch,
            ollamaConnected: ollama.state.isConnected
        ) else { return }
        sync(allowOllamaLaunch: allowOllamaLaunch)
    }

    /// Einmalig nach einem Update: Volltextindex und Inhalts-Prüfwerte aus den vorhandenen Chunks
    /// aufbauen (ohne neue Embeddings).
    private func prepareKeywordIndex() async {
        guard let store else { return }
        do {
            try await store.prepareKeywordIndex()
            try await store.prepareContentHashes()
        } catch {
            notice = .failed(String(localized: "Index update failed: \(error.localizedDescription)"))
        }
    }

    static func shouldSyncOnStart(hasEnabledFolders: Bool, allowOllamaLaunch: Bool, ollamaConnected: Bool) -> Bool {
        hasEnabledFolders && (allowOllamaLaunch || ollamaConnected)
    }

    func refresh() async {
        guard let store else { return }
        do {
            stats = try await store.stats()
            indexedModel = try await store.meta(.embeddingModel)
            var loaded: [FileStatus: [FileRecord]] = [:]
            for status in Self.issueStatuses {
                loaded[status] = try await store.files(withStatus: status)
            }
            issues = loaded
        } catch {
            notice = .failed(error.localizedDescription)
        }
    }

    // MARK: Sync

    /// Startet einen Sync. Läuft bereits einer, folgt direkt danach ein weiterer.
    func sync(allowOllamaLaunch: Bool = true) {
        guard syncTask == nil else {
            resyncRequested = true
            return
        }
        syncTask = Task { [weak self] in
            guard let self else { return }
            var allowLaunch = allowOllamaLaunch
            repeat {
                self.resyncRequested = false
                await self.performSync(allowOllamaLaunch: allowLaunch)
                allowLaunch = true // Folge-Syncs stammen aus Nutzeraktionen.
            } while self.resyncRequested && !self.cancelRequested
            self.cancelRequested = false
            self.syncTask = nil
        }
    }

    func pause() {
        guard isSyncing, !isPaused else { return }
        isPaused = true
        Task { await gate.pause() }
    }

    func resume() {
        guard isPaused else { return }
        isPaused = false
        Task { await gate.resume() }
    }

    func cancel() {
        guard isSyncing else { return }
        cancelRequested = true
        workTask?.cancel()
        isPaused = false
        Task { await gate.resume() }
    }

    private func performSync(allowOllamaLaunch: Bool) async {
        guard let store else { return }
        notice = nil
        activity = .scanning

        // Nutzeraktion bzw. normaler App-Start: Ollama darf gestartet werden.
        // Ohne Ollama läuft der Sync trotzdem (Löschungen, Vermerke) und hält beim ersten Embedding an.
        if allowOllamaLaunch {
            _ = await ollama.ensureRunning()
        }

        let pipeline = IndexingPipeline(store: store, gate: gate)
        let configuration = settings.scanConfiguration
        let embedder = OllamaEmbedder(service: ollama.service, modelName: settings.embeddingModel)
        let progress: @Sendable (SyncProgress) async -> Void = { [weak self] update in
            await self?.apply(update)
        }

        let work = Task.detached(priority: .utility) {
            try await pipeline.run(configuration: configuration, embedder: embedder, progress: progress)
        }
        workTask = work

        do {
            lastSummary = try await work.value
        } catch is CancellationError {
            notice = .cancelled
        } catch SyncError.ollamaUnavailable {
            notice = .ollamaUnavailable
        } catch SyncError.embeddingModelMismatch {
            // Wird über `modelMismatch` als Banner angezeigt.
        } catch {
            notice = .failed(error.localizedDescription)
        }

        workTask = nil
        isPaused = false
        activity = .idle
        await refresh()
        if lastSummary?.changedAnything != false || notice != nil {
            onIndexChanged?()
        }
    }

    private func apply(_ progress: SyncProgress) {
        guard workTask != nil else { return }
        switch progress.phase {
        case .scanning: activity = .scanning
        case .indexing: activity = .indexing(processed: progress.processed, total: progress.total, file: progress.currentFile)
        }
    }

    // MARK: Index zurücksetzen

    /// Löscht den Index und baut ihn mit dem aktuell gewählten Modell neu auf.
    func resetIndex(thenSync: Bool = true) async {
        guard let store, !isSyncing else { return }
        do {
            try await store.reset()
            lastSummary = nil
            notice = nil
            await refresh()
            onIndexChanged?()
            if thenSync && settings.hasEnabledFolders { sync() }
        } catch {
            notice = .failed(error.localizedDescription)
        }
    }

    // MARK: Ordner

    func addFolders(_ urls: [URL]) {
        let changed = urls.map { settings.addFolder($0) }.contains(true)
        if changed { sync() }
    }

    func setFolder(_ folder: IndexedFolder, enabled: Bool) {
        settings.setFolder(folder, enabled: enabled)
        sync()
    }

    func removeFolder(_ folder: IndexedFolder) {
        let wasEnabled = folder.isEnabled
        settings.removeFolder(folder)
        if wasEnabled { sync() }
    }

    func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
