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

    /// Wer den Abgleich ausgelöst hat. Bei mehreren Wünschen gilt der stärkste (manuell > Start > automatisch).
    enum SyncOrigin: Int, Comparable {
        case automatic, launch, manual

        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Warum ein automatischer Abgleich vorgemerkt ist, statt zu laufen.
    enum AutoSyncWait: Equatable {
        case ollama
        case lowPower
    }

    static let issueStatuses: [FileStatus] = [.failed, .noText, .cloudOnly, .tooLarge]

    private(set) var activity: Activity = .idle
    private(set) var isPaused = false
    private(set) var stats = IndexStats()
    private(set) var indexedModel: String?
    private(set) var issues: [FileStatus: [FileRecord]] = [:]
    private(set) var lastSummary: SyncSummary?
    private(set) var notice: Notice?
    /// Vorgemerkter automatischer Abgleich – wird nachgeholt, sobald der Grund entfällt.
    private(set) var autoSyncWaiting: AutoSyncWait?

    /// Ein großer Abgleich läuft (Hinweis mit Restzeit in Dashboard und Suche).
    var largeSyncTotal: Int? {
        guard case .indexing(_, let total, _) = activity, total >= AutoSyncPolicy.largeSyncThreshold else { return nil }
        return total
    }

    /// Grobe Restzeit des laufenden Abgleichs; nil, solange zu wenig gemessen wurde oder er angehalten ist.
    func estimatedRemaining(now: Date = .now) -> TimeInterval? {
        guard !isPaused, case .indexing(let processed, let total, _) = activity, let syncEstimate else { return nil }
        return syncEstimate.remaining(processed: processed, total: total, now: now)
    }

    var isSyncing: Bool { syncTask != nil }
    var hasIssues: Bool { issues.values.contains { !$0.isEmpty } }

    /// Index stammt von einem anderen Embedding-Modell als dem gewählten.
    var modelMismatch: (indexed: String, selected: String)? {
        guard let indexedModel, stats.hasEmbeddings,
              OllamaModel.normalizedName(indexedModel) != OllamaModel.normalizedName(settings.embeddingModel)
        else { return nil }
        return (indexedModel, settings.embeddingModel)
    }

    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored private let ollama: OllamaController
    @ObservationIgnored let store: IndexStore?
    /// Wird aufgerufen, wenn sich der Index (möglicherweise) geändert hat – z. B. um den Suchindex neu zu laden.
    @ObservationIgnored var onIndexChanged: (@MainActor () -> Void)?
    /// Vor und nach „Index neu aufbauen“ – die Mediatheken beenden ihren Abgleich bzw. bauen ihre Steckbriefe neu.
    @ObservationIgnored var onBeforeReset: (@MainActor () async -> Void)?
    @ObservationIgnored var onAfterReset: (@MainActor () -> Void)?
    /// Dateien wurden verschoben oder umbenannt – Mappen und Chats ziehen ihre Pfade nach.
    @ObservationIgnored var onFilesMoved: (@MainActor (PathRemap) async -> Void)?
    @ObservationIgnored private let gate = PauseGate()
    private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var workTask: Task<SyncSummary, Error>?
    /// Während eines Abgleichs gewünschter weiterer Abgleich (nil = keiner).
    @ObservationIgnored private var resyncOrigin: SyncOrigin?
    @ObservationIgnored private var syncEstimate: SyncTimeEstimate?
    // Automatischer Abgleich
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var watchedRoots: [String] = []
    @ObservationIgnored private var firstChange: Date?
    @ObservationIgnored private var lastChange: Date?
    @ObservationIgnored private var autoSyncTask: Task<Void, Never>?
    @ObservationIgnored private var powerObserver: NSObjectProtocol?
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
        observePowerState()
        updateWatching()
        guard Self.shouldSyncOnStart(
            hasEnabledFolders: settings.hasEnabledFolders,
            allowOllamaLaunch: allowOllamaLaunch,
            ollamaConnected: ollama.state.isConnected
        ) else {
            // Start per Anmeldung ohne laufendes Ollama: Abgleich vormerken statt ausfallen lassen.
            if settings.autoSync && settings.hasEnabledFolders { autoSyncWaiting = .ollama }
            return
        }
        startSync(origin: .launch, allowOllamaLaunch: allowOllamaLaunch)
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

    /// Startet einen Sync (Nutzeraktion). Läuft bereits einer, folgt direkt danach ein weiterer.
    func sync(allowOllamaLaunch: Bool = true) {
        startSync(origin: .manual, allowOllamaLaunch: allowOllamaLaunch)
    }

    private func startSync(origin: SyncOrigin, allowOllamaLaunch: Bool) {
        guard syncTask == nil else {
            resyncOrigin = max(resyncOrigin ?? origin, origin)
            return
        }
        syncTask = Task { [weak self] in
            guard let self else { return }
            var origin = origin
            var allowLaunch = allowOllamaLaunch
            while true {
                self.resyncOrigin = nil
                await self.performSync(origin: origin, allowOllamaLaunch: allowLaunch)
                guard let next = self.resyncOrigin, !self.cancelRequested else { break }
                origin = next
                // Folge-Syncs aus Nutzeraktionen dürfen Ollama starten, automatische nicht.
                allowLaunch = next != .automatic
            }
            self.resyncOrigin = nil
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
        syncEstimate = nil // Restzeit neu messen – die Pause soll nicht mitzählen.
        Task { await gate.resume() }
    }

    func cancel() {
        guard isSyncing else { return }
        cancelRequested = true
        // Bereits gesammelte Änderungen lösen danach keinen automatischen Abgleich aus.
        cancelPendingAutoSync()
        workTask?.cancel()
        isPaused = false
        Task { await gate.resume() }
    }

    private func performSync(origin: SyncOrigin, allowOllamaLaunch: Bool) async {
        guard let store else { return }
        notice = nil
        autoSyncWaiting = nil
        syncEstimate = nil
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
            let summary = try await work.value
            lastSummary = summary
            if !summary.moves.isEmpty, let onFilesMoved {
                let moves = summary.moves
                let remap = await Task.detached(priority: .utility) { PathRemap(files: moves) }.value
                await onFilesMoved(remap)
            }
        } catch is CancellationError {
            notice = .cancelled
        } catch SyncError.ollamaUnavailable {
            // Automatisch: still vormerken und nachholen, sobald Ollama läuft.
            if origin == .automatic {
                autoSyncWaiting = .ollama
            } else {
                notice = .ollamaUnavailable
            }
        } catch SyncError.embeddingModelMismatch {
            // Wird über `modelMismatch` als Banner angezeigt.
        } catch {
            notice = .failed(error.localizedDescription)
        }

        workTask = nil
        isPaused = false
        syncEstimate = nil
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
        case .indexing:
            activity = .indexing(processed: progress.processed, total: progress.total, file: progress.currentFile)
            if syncEstimate == nil, !isPaused {
                syncEstimate = SyncTimeEstimate(startedAt: .now, startProcessed: progress.processed)
            }
        }
    }

    // MARK: Automatischer Abgleich

    /// Überwachung an Einstellungen und Ordnerliste anpassen (beim Start und nach jeder Änderung).
    func updateWatching() {
        let roots = settings.autoSync
            ? settings.scanConfiguration.roots.map { $0.standardizedFileURL.resolvingSymlinksInPath().path }
            : []
        guard roots != watchedRoots || (watcher == nil && !roots.isEmpty) else { return }
        watcher?.stop()
        watcher = nil
        watchedRoots = roots
        guard !roots.isEmpty else {
            cancelPendingAutoSync()
            autoSyncWaiting = nil
            return
        }
        watcher = FolderWatcher(paths: roots) { [weak self] changes in
            Task { @MainActor in self?.handle(changes) }
        }
    }

    private func handle(_ changes: [FolderChange]) {
        let excluded = Set(settings.excludedFolderNames)
        guard changes.contains(where: { AutoSyncPolicy.isRelevant($0, roots: watchedRoots, excludedFolderNames: excluded) })
        else { return }
        let now = Date()
        if firstChange == nil { firstChange = now }
        lastChange = now
        let deadline = AutoSyncPolicy.deadline(firstChange: firstChange ?? now, lastChange: now)

        autoSyncTask?.cancel()
        autoSyncTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            self.firstChange = nil
            self.lastChange = nil
            self.autoSyncTask = nil
            self.requestAutoSync()
        }
    }

    private func cancelPendingAutoSync() {
        autoSyncTask?.cancel()
        autoSyncTask = nil
        firstChange = nil
        lastChange = nil
    }

    /// Automatischen Abgleich starten – oder vormerken, solange Ollama fehlt oder der Stromsparmodus an ist.
    func requestAutoSync() {
        guard settings.autoSync, settings.hasEnabledFolders, store != nil, modelMismatch == nil else {
            autoSyncWaiting = nil
            return
        }
        if isSyncing {
            startSync(origin: .automatic, allowOllamaLaunch: false) // folgt direkt auf den laufenden
            return
        }
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            autoSyncWaiting = .lowPower
        } else if !ollama.state.isConnected {
            autoSyncWaiting = .ollama
        } else {
            autoSyncWaiting = nil
            startSync(origin: .automatic, allowOllamaLaunch: false)
        }
    }

    /// Von `OllamaController`: Ollama ist wieder erreichbar.
    func ollamaDidConnect() {
        if autoSyncWaiting == .ollama { requestAutoSync() }
    }

    private func observePowerState() {
        guard powerObserver == nil else { return }
        powerObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.autoSyncWaiting == .lowPower,
                      !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
                self.requestAutoSync()
            }
        }
    }

    // MARK: Index zurücksetzen

    /// Löscht den Index und baut ihn mit dem aktuell gewählten Modell neu auf.
    func resetIndex(thenSync: Bool = true) async {
        guard let store, !isSyncing else { return }
        await onBeforeReset?()
        do {
            try await store.reset()
            lastSummary = nil
            notice = nil
            await refresh()
            onIndexChanged?()
            if thenSync && settings.hasEnabledFolders { sync() }
            onAfterReset?()
        } catch {
            notice = .failed(error.localizedDescription)
        }
    }

    // MARK: Ordner

    func addFolders(_ urls: [URL]) {
        let changed = urls.map { settings.addFolder($0) }.contains(true)
        if changed {
            updateWatching()
            sync()
        }
    }

    func setFolder(_ folder: IndexedFolder, enabled: Bool) {
        settings.setFolder(folder, enabled: enabled)
        updateWatching()
        sync()
    }

    func removeFolder(_ folder: IndexedFolder) {
        let wasEnabled = folder.isEnabled
        settings.removeFolder(folder)
        updateWatching()
        if wasEnabled { sync() }
    }

    func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
