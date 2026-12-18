import AppKit
import Foundation
import Observation

/// Verwaltet die Mediatheken: hinzufügen, entfernen, verbinden und abgleichen.
///
/// Abgleiche laufen nacheinander in einer Warteschlange und geben dem Dokumentabgleich Vorrang:
/// Läuft er, wartet der Medienabgleich (auch mitten in einer Mediathek).
@MainActor
@Observable
final class MediaController {
    struct LibraryRow: Identifiable, Equatable {
        var library: MediaLibrary
        /// Alben bzw. Filme in dieser Mediathek.
        var itemCount: Int
        var isAvailable: Bool

        var id: Int64 { library.id }
    }

    enum Activity: Equatable {
        case idle
        case listing(libraryID: Int64)
        case reading(libraryID: Int64, processed: Int, total: Int, current: String?)
        /// Steckbriefe aus gespeicherten Angaben neu bauen (Sprachwechsel, Index neu aufgebaut).
        case profiles(processed: Int, total: Int)

        var libraryID: Int64? {
            switch self {
            case .listing(let id), .reading(let id, _, _, _): id
            case .idle, .profiles: nil
            }
        }
    }

    enum Notice: Equatable {
        case ollamaUnavailable
        case unavailable(String)
        case connectionLost(String)
        case cancelled
        case failed(String)
    }

    enum Job: Equatable {
        case sync(Int64)
        case rebuildProfiles
    }

    /// Älter als das → beim Start abgleichen (B1).
    nonisolated static let staleInterval: TimeInterval = 12 * 3600

    private(set) var libraries: [LibraryRow] = []
    private(set) var activity: Activity = .idle
    private(set) var isRunning = false
    private(set) var isPaused = false
    /// Wartet, weil gerade Dokumente abgeglichen werden.
    private(set) var isYieldingToDocuments = false
    /// Wartet auf Ollama (Start per Anmeldung oder Ollama nicht erreichbar).
    private(set) var isWaitingForOllama = false
    private(set) var notice: Notice?
    private(set) var lastSummaries: [Int64: MediaSyncSummary] = [:]
    private(set) var connecting: Set<Int64> = []

    /// Der Index hat sich geändert – z. B. den Suchindex neu laden.
    @ObservationIgnored var onIndexChanged: (@MainActor () -> Void)?

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let ollama: OllamaController
    @ObservationIgnored private let indexing: IndexingController
    @ObservationIgnored private let gate = PauseGate()
    private var queue: [Job] = []
    @ObservationIgnored private var currentJob: Job?
    @ObservationIgnored private var runner: Task<Void, Never>?
    @ObservationIgnored private var workTask: Task<Bool, Error>?
    @ObservationIgnored private var documentWatch: Task<Void, Never>?
    @ObservationIgnored private var cancelRequested = false
    @ObservationIgnored private var allowOllamaLaunch = true
    @ObservationIgnored private var mountObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var started = false

    init(settings: AppSettings, ollama: OllamaController, indexing: IndexingController) {
        self.settings = settings
        self.ollama = ollama
        self.indexing = indexing
    }

    private var store: IndexStore? { indexing.store }

    // MARK: Lebenszyklus

    /// Beim App-Start (nach dem Dokument-Index): Sprache der Steckbriefe prüfen, Mediatheken laden,
    /// länger nicht abgeglichene erreichbare Mediatheken abgleichen, auf Ein-/Aushängen hören.
    func start(allowOllamaLaunch: Bool = true) async {
        guard !started, let store else { return }
        started = true
        self.allowOllamaLaunch = allowOllamaLaunch
        observeMounts()
        do {
            try await checkProfileLanguage(store)
        } catch {
            notice = .failed(error.localizedDescription)
        }
        await refresh()
        // Länger nicht abgeglichen – oder mit einem älteren Stand des Scanners gelesen (z. B. nach einem Update).
        let scanVersions = (try? await store.mediaMinimumScanVersions()) ?? [:]
        for row in libraries where row.isAvailable {
            let outdated = (scanVersions[row.id] ?? Int.max) < MediaScanner.scanVersion(for: row.library.kind)
            if outdated || Self.isStale(row.library.lastSync) { enqueue(.sync(row.id)) }
        }
    }

    nonisolated static func isStale(_ lastSync: Date?, now: Date = .now) -> Bool {
        guard let lastSync else { return true }
        return now.timeIntervalSince(lastSync) > staleInterval
    }

    /// Steckbriefe stehen in der App-Sprache. Wurde die Sprache gewechselt, werden alle neu gebaut –
    /// aus den gespeicherten Angaben, ohne die Laufwerke zu lesen.
    private func checkProfileLanguage(_ store: IndexStore) async throws {
        // Einmalig nach einem Update: CDs bzw. Teile anhand der Pfade zu einem Eintrag zusammenführen.
        try await store.regroupMediaLocationsIfNeeded()
        let running = AppLanguage.running
        if try await store.meta(.mediaProfileLanguage) != running {
            try await store.markAllMediaItemsNeedProfile()
            try await store.setMeta(.mediaProfileLanguage, running)
        }
        // Auch nach einem abgebrochenen Lauf oder „Index neu aufbauen“.
        if try await !store.mediaItemsNeedingProfile().isEmpty {
            enqueue(.rebuildProfiles)
        }
    }

    /// Mediatheken samt Anzahl und Erreichbarkeit neu laden.
    func refresh() async {
        guard let store else { return }
        do {
            let loaded = try await store.mediaLibraries()
            let counts = try await store.mediaLocationCounts()
            let roots = loaded.map(\.rootURL)
            // Auf einem hängenden Netzlaufwerk kann schon das Nachsehen dauern – nicht im Hauptthread.
            let available = await Task.detached(priority: .utility) { roots.map(MediaScanner.isAvailable) }.value
            libraries = zip(loaded, available).map { library, isAvailable in
                LibraryRow(library: library, itemCount: counts[library.id] ?? 0, isAvailable: isAvailable)
            }
        } catch {
            notice = .failed(error.localizedDescription)
        }
    }

    // MARK: Mediatheken verwalten

    /// Prüft einen gewählten Ordner. - Returns: Fehlermeldung, wenn er nicht hinzugefügt werden kann.
    func problem(adding url: URL) -> String? {
        let path = IndexStore.realPath(url.path)
        if let other = Self.overlappingLibrary(path, in: libraries.map(\.library)) {
            return other.rootPath == path
                ? String(localized: "This folder is already the media library “\(other.name)”.")
                : String(localized: "This folder overlaps with the media library “\(other.name)”.")
        }
        return nil
    }

    /// Eine Mediathek mit demselben Ordner, darin oder darüber.
    nonisolated static func overlappingLibrary(_ path: String, in libraries: [MediaLibrary]) -> MediaLibrary? {
        let folder = path.hasSuffix("/") ? path : path + "/"
        return libraries.first { library in
            let root = library.rootPath.hasSuffix("/") ? library.rootPath : library.rootPath + "/"
            return folder.hasPrefix(root) || root.hasPrefix(folder)
        }
    }

    /// Art nach dem Ordnernamen raten („movies“, „Filme“ → Filme, sonst Musik).
    nonisolated static func guessedKind(forFolderName name: String) -> MediaLibraryKind {
        let lower = name.lowercased()
        let filmWords = ["movie", "film", "video", "kino", "cinema"]
        return filmWords.contains { lower.contains($0) } ? .films : .music
    }

    /// Sprache der Filme nach dem Ordnernamen raten („movies_german“ → Deutsch); sonst offen lassen.
    nonisolated static func guessedLanguage(forFolderName name: String) -> String? {
        let lower = name.lowercased()
        if ["german", "deutsch"].contains(where: lower.contains) { return "de" }
        if ["english", "englisch"].contains(where: lower.contains) { return "en" }
        return nil
    }

    func add(url: URL, name: String, kind: MediaLibraryKind, language: String?) async {
        guard let store else { return }
        do {
            let remount = NetworkVolumeMounter.remountURL(for: url)?.absoluteString
            let library = try await store.addMediaLibrary(
                name: name, kind: kind, rootPath: url.path, remountURL: remount,
                language: kind == .films ? language : nil
            )
            await refresh()
            enqueue(.sync(library.id), manual: true)
        } catch {
            notice = .failed(error.localizedDescription)
        }
    }

    func remove(_ library: MediaLibrary) async {
        guard let store, activity.libraryID != library.id else { return }
        queue.removeAll { $0 == .sync(library.id) }
        do {
            let affected = try await store.removeMediaLibrary(id: library.id)
            lastSummaries[library.id] = nil
            if !affected.isEmpty { enqueue(.rebuildProfiles) }
            await refresh()
            onIndexChanged?()
        } catch {
            notice = .failed(error.localizedDescription)
        }
    }

    /// Abgleich per Knopf.
    func sync(_ library: MediaLibrary) {
        enqueue(.sync(library.id), manual: true)
    }

    func isQueued(_ library: MediaLibrary) -> Bool {
        queue.contains(.sync(library.id))
    }

    func revealInFinder(_ library: MediaLibrary) {
        NSWorkspace.shared.activateFileViewerSelecting([library.rootURL])
    }

    // MARK: Netzlaufwerke

    /// Bindet das Laufwerk der Mediathek ein; der Abgleich folgt über die Einhänge-Meldung.
    func connect(_ library: MediaLibrary) async {
        guard let address = library.remountURL, let url = URL(string: address) else { return }
        connecting.insert(library.id)
        defer { connecting.remove(library.id) }
        do {
            _ = try await NetworkVolumeMounter.mount(url)
        } catch NetworkVolumeMounter.MountError.cancelled {
            return
        } catch {
            notice = .failed(error.localizedDescription)
        }
        await refresh()
    }

    private func observeMounts() {
        let center = NSWorkspace.shared.notificationCenter
        mountObservers.append(center.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] note in
            let volume = (note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path
            Task { @MainActor in await self?.volumeDidMount(volume) }
        })
        mountObservers.append(center.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        })
    }

    /// Laufwerk eingebunden: dessen Mediatheken abgleichen.
    private func volumeDidMount(_ volumePath: String?) async {
        await refresh()
        guard let volumePath else { return }
        let prefix = volumePath.hasSuffix("/") ? volumePath : volumePath + "/"
        for row in libraries where row.isAvailable && (row.library.rootPath + "/").hasPrefix(prefix) {
            enqueue(.sync(row.id))
        }
    }

    // MARK: Index-Ereignisse

    /// Vor „Index neu aufbauen“: laufende Arbeit beenden.
    func cancelAndWait() async {
        cancel()
        await runner?.value
    }

    /// Nach „Index neu aufbauen“: Steckbriefe aus den gespeicherten Angaben wiederherstellen.
    func indexWasReset() {
        enqueue(.rebuildProfiles)
    }

    /// Titel und Art zum Pfad eines Steckbriefs (Kopf der Vorschau); `nil` bei Dokumenten.
    func label(forPath path: String) async -> (title: String, kind: MediaItemKind)? {
        guard let store else { return nil }
        return try? await store.mediaLabel(forPath: path)
    }

    /// Medien-Eintrag zum Pfad eines Steckbriefs (für die Vorschau); `nil` bei Dokumenten.
    /// `terms`: Suchbegriffe – der passende Liedtitel wird hervorgehoben.
    func hit(forPath path: String, terms: [String] = []) async -> MediaHit? {
        guard let store, let itemID = try? await store.mediaItemIDs(paths: [path])[path] else { return nil }
        // Sprachwörter der Suche („deutsch“) gelten auch hier.
        let language = MediaQueryLanguage.extract(terms.joined(separator: " "))
        let preference = language.preference ?? settings.filmVersionPreference
        let query = terms.isEmpty ? nil : language.remaining
        return try? await Task.detached(priority: .userInitiated) {
            try await SearchService.mediaHit(itemID: itemID, store: store, preference: preference, query: query)
        }.value
    }

    /// Einstellung „Bevorzugte Filmfassung“ geändert: Steckbriefe der Filme wandern zur neuen
    /// bevorzugten Fassung – ohne neues Einbetten (der Text hängt nicht von der Einstellung ab).
    func filmPreferenceChanged() {
        guard let store else { return }
        Task {
            do {
                try await store.markAllMediaItemsNeedProfile(kind: .film)
                enqueue(.rebuildProfiles)
            } catch {
                notice = .failed(error.localizedDescription)
            }
        }
    }

    /// Ollama ist (wieder) erreichbar – wartende Abgleiche fortsetzen.
    func ollamaDidConnect() {
        guard isWaitingForOllama else { return }
        isWaitingForOllama = false
        runQueue()
    }

    // MARK: Pause, Abbrechen

    func pause() {
        guard isRunning, !isPaused else { return }
        isPaused = true
        Task { await updateGate() }
    }

    func resume() {
        guard isPaused else { return }
        isPaused = false
        Task { await updateGate() }
    }

    /// Bricht den laufenden Abgleich ab und leert die Warteschlange. Bereits Gespeichertes bleibt.
    func cancel() {
        guard isRunning || !queue.isEmpty else { return }
        cancelRequested = true
        queue.removeAll()
        workTask?.cancel()
        isPaused = false
        Task { await updateGate() }
    }

    private func updateGate() async {
        if isPaused || isYieldingToDocuments { await gate.pause() } else { await gate.resume() }
    }

    // MARK: Warteschlange

    private func enqueue(_ job: Job, manual: Bool = false) {
        if !queue.contains(job), currentJob != job || job == .rebuildProfiles {
            queue.append(job)
        }
        if manual {
            // Nutzeraktion: darf Ollama starten.
            allowOllamaLaunch = true
            isWaitingForOllama = false
        }
        runQueue()
    }

    private func runQueue() {
        guard runner == nil, !queue.isEmpty, !isWaitingForOllama else { return }
        isRunning = true
        documentWatch = watchDocumentSync()
        runner = Task { [weak self] in
            guard let self else { return }
            var changed = false
            while !self.cancelRequested, let job = self.queue.first {
                guard await self.ensureOllama() else {
                    self.isWaitingForOllama = true
                    break
                }
                self.queue.removeFirst()
                self.currentJob = job
                changed = await self.perform(job) || changed
                self.currentJob = nil
            }
            self.cancelRequested = false
            self.documentWatch?.cancel()
            self.documentWatch = nil
            self.isYieldingToDocuments = false
            self.isPaused = false
            await self.gate.resume()
            self.activity = .idle
            self.isRunning = false
            self.runner = nil
            await self.refresh()
            if changed { self.onIndexChanged?() }
            // Während des Laufs vorgemerkte Aufträge (z. B. nach dem Abbrechen neu angestoßen).
            if !self.queue.isEmpty { self.runQueue() }
        }
    }

    /// Dokumentabgleich hat Vorrang (B3): solange er läuft, hält der Medienabgleich an.
    private func watchDocumentSync() -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.indexing.isSyncing != self.isYieldingToDocuments {
                    self.isYieldingToDocuments = self.indexing.isSyncing
                    await self.updateGate()
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func ensureOllama() async -> Bool {
        if ollama.state.isConnected { return true }
        guard allowOllamaLaunch else { return false }
        return await ollama.ensureRunning()
    }

    /// - Returns: ob sich der Index geändert haben kann.
    private func perform(_ job: Job) async -> Bool {
        guard let store else { return false }
        notice = nil
        var indexer = MediaIndexer(
            store: store, gate: gate, artwork: try? MediaArtworkStore(directory: MediaArtworkStore.defaultDirectory())
        )
        indexer.preference = settings.filmVersionPreference
        let embedder = OllamaEmbedder(service: ollama.service, modelName: settings.embeddingModel)
        let language = AppLanguage.running

        let work: Task<Bool, Error>
        switch job {
        case .sync(let id):
            guard let found = libraries.first(where: { $0.id == id })?.library else { return false }
            activity = .listing(libraryID: id)
            let progress: @Sendable (MediaSyncProgress) async -> Void = { [weak self] update in
                await self?.apply(update, libraryID: id)
            }
            work = Task.detached(priority: .utility) {
                let summary = try await indexer.sync(found, embedder: embedder, progress: progress)
                await self.finished(summary, for: found)
                return true
            }
        case .rebuildProfiles:
            activity = .profiles(processed: 0, total: 0)
            let progress: @Sendable (MediaSyncProgress) async -> Void = { [weak self] update in
                await self?.apply(update, libraryID: nil)
            }
            work = Task.detached(priority: .utility) {
                let rebuilt = try await indexer.rebuildProfiles(embedder: embedder, progress: progress)
                try await store.setMeta(.mediaProfileLanguage, language)
                return rebuilt > 0
            }
        }
        workTask = work
        defer { workTask = nil }

        do {
            return try await work.value
        } catch is CancellationError {
            notice = .cancelled
        } catch SyncError.ollamaUnavailable {
            notice = .ollamaUnavailable
            // Später nachholen, sobald Ollama läuft.
            if !queue.contains(job) { queue.insert(job, at: 0) }
            isWaitingForOllama = true
            cancelRequested = true
        } catch MediaSyncError.libraryUnavailable(let name) {
            notice = .unavailable(name)
        } catch {
            notice = .failed(error.localizedDescription)
        }
        // Auch nach Abbruch oder Fehler: Bereits Gespeichertes soll in der Suche erscheinen.
        return true
    }

    private func finished(_ summary: MediaSyncSummary, for library: MediaLibrary) async {
        lastSummaries[library.id] = summary
        // Fehler beim Lesen und das Laufwerk ist weg: Verbindung während des Abgleichs verloren.
        if summary.failed > 0 {
            let root = library.rootURL
            let available = await Task.detached(priority: .utility) { MediaScanner.isAvailable(root) }.value
            if !available { notice = .connectionLost(library.name) }
        }
    }

    private func apply(_ progress: MediaSyncProgress, libraryID: Int64?) {
        guard workTask != nil else { return }
        switch (progress.phase, libraryID) {
        case (.listing, let id?):
            activity = .listing(libraryID: id)
        case (.reading, let id?):
            activity = .reading(libraryID: id, processed: progress.processed, total: progress.total, current: progress.current)
        case (.profiles, _):
            // Nachzügler am Ende eines Abgleichs zeigen weiter die Mediathek.
            if libraryID == nil { activity = .profiles(processed: progress.processed, total: progress.total) }
        default:
            break
        }
    }
}
