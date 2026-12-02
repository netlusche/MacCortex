import AppKit
import Foundation
import Observation

/// Zustand der Mappen: Liste, geöffnete Mappe mit ihren Dokumenten, Suche nach passenden Dokumenten.
@MainActor
@Observable
final class CollectionsController {
    enum Activity: Equatable {
        case idle
        case searching
        case failed(String)
    }

    /// Navigationspfad: leer = Mappen-Liste, sonst die geöffnete Mappe.
    var path: [Int64] = []
    private(set) var summaries: [CollectionSummary] = []
    private(set) var isLoaded = false
    private(set) var loadError: String?

    /// Dokumente der geöffneten Mappe.
    private(set) var openCollection: DocumentCollection?
    private(set) var items: [CollectionItem] = []
    /// Dateien der geöffneten Mappe, die es nicht mehr gibt.
    private(set) var missingPaths: Set<String> = []
    private(set) var activity: [Int64: Activity] = [:]
    /// Ergebnis der letzten Aktualisierung je Mappe (für eine kurze Rückmeldung).
    private(set) var lastRefreshResult: [Int64: CollectionRefreshResult] = [:]
    /// Ausgeschlossene Ordner der geöffneten Mappe.
    private(set) var excludedFolders: [String] = []
    /// Zuletzt ausgeschlossener Ordner je Mappe – für „Rückgängig“ in der Statuszeile.
    private(set) var lastFolderExclusion: [Int64: (folder: String, hidden: Int)] = [:]
    /// Laufende Textarbeit des Sprachmodells je Mappe (Beschreibungen oder Zusammenfassung).
    private(set) var textJobs: [Int64: TextJob] = [:]
    /// Letzter Fehler beim Erstellen von Texten je Mappe.
    private(set) var textErrors: [Int64: String] = [:]

    struct TextJob: Equatable {
        enum Kind: Equatable { case descriptions, summary }
        var kind: Kind
        var done = 0
        var total = 0
    }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let ollama: OllamaController
    @ObservationIgnored private let indexing: IndexingController
    @ObservationIgnored private let search: SearchController
    @ObservationIgnored let store: CollectionStore?
    @ObservationIgnored private var tasks: [Int64: Task<Void, Never>] = [:]
    @ObservationIgnored private var textTasks: [Int64: Task<Void, Never>] = [:]

    init(settings: AppSettings, ollama: OllamaController, indexing: IndexingController, search: SearchController) {
        self.settings = settings
        self.ollama = ollama
        self.indexing = indexing
        self.search = search
        do {
            store = try CollectionStore(url: CollectionStore.defaultURL())
        } catch {
            store = nil
            loadError = error.localizedDescription
        }
    }

    func activity(for id: Int64) -> Activity { activity[id] ?? .idle }

    /// Dokumente eines Reiters. Vorschläge aus ausgeschlossenen Ordnern sind ausgeblendet;
    /// aufgenommene und ausgeschlossene Dokumente bleiben sichtbar – das waren bewusste Entscheidungen.
    func items(_ status: CollectionItemStatus) -> [CollectionItem] {
        items.filter {
            $0.status == status && !(status == .suggested && CollectionFolders.isHidden($0.path, by: excludedFolders))
        }
    }

    /// Wie viele Vorschläge ein Ordner (inkl. Unterordnern) gerade enthält bzw. ausblendet.
    func suggestionCount(in folder: String) -> Int {
        items.filter { $0.status == .suggested && CollectionFolders.isHidden($0.path, by: [folder]) }.count
    }

    // MARK: Laden

    func loadList() async {
        guard let store else { return }
        do {
            summaries = try await store.collections()
            isLoaded = true
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Lädt die Dokumente der Mappe, die gerade geöffnet ist.
    func open(_ id: Int64) async {
        guard let store else { return }
        do {
            guard let collection = try await store.collection(id: id) else {
                path.removeAll { $0 == id }
                return
            }
            let loaded = try await store.items(in: id)
            let folders = try await store.excludedFolders(in: id)
            let paths = loaded.map(\.path)
            let missing = await Task.detached(priority: .userInitiated) {
                Set(paths.filter { !FileManager.default.fileExists(atPath: $0) })
            }.value
            openCollection = collection
            items = loaded
            excludedFolders = folders
            missingPaths = missing
        } catch {
            activity[id] = .failed(error.localizedDescription)
        }
    }

    private func reload(_ id: Int64) async {
        await loadList()
        if openCollection?.id == id || path.last == id { await open(id) }
    }

    // MARK: Anlegen, Bearbeiten, Löschen

    /// Legt eine Themenmappe an, öffnet sie und sucht sofort nach passenden Dokumenten.
    func create(name: String, topic: String) async {
        guard let store else { return }
        let topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = Self.resolvedName(name, topic: topic)
        do {
            let collection = try await store.create(name: name, kind: .topic, topic: topic)
            await loadList()
            openCollection = collection
            items = []
            excludedFolders = []
            missingPaths = []
            path = [collection.id]
            refresh(collection.id, isInitial: true)
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Ohne Namen: erster Begriff des Themas.
    nonisolated static func resolvedName(_ name: String, topic: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let first = topic.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline }).first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return first.isEmpty ? "Neue Mappe" : String(first.prefix(60))
    }

    func update(_ id: Int64, name: String, topic: String) async {
        guard let store, let current = summaries.first(where: { $0.id == id })?.collection ?? openCollection else { return }
        let topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = Self.resolvedName(name, topic: topic)
        do {
            try await store.update(id: id, name: name, topic: topic)
            await reload(id)
            // Neues Thema → gleich passend suchen.
            if topic != current.topic { refresh(id, isInitial: false) }
        } catch {
            activity[id] = .failed(error.localizedDescription)
        }
    }

    func delete(_ id: Int64) async {
        guard let store else { return }
        tasks[id]?.cancel()
        textTasks[id]?.cancel()
        do {
            try await store.delete(id: id)
            path.removeAll { $0 == id }
            if openCollection?.id == id {
                openCollection = nil
                items = []
                excludedFolders = []
            }
            lastFolderExclusion[id] = nil
            activity[id] = nil
            lastRefreshResult[id] = nil
            await loadList()
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: Entscheidungen

    func setStatus(_ status: CollectionItemStatus, paths: [String], in id: Int64) async {
        guard let store, !paths.isEmpty else { return }
        do {
            try await store.setStatus(status, paths: paths, in: id)
            // Sofort lokal anpassen, damit die Liste nicht springt.
            let changed = Set(paths)
            for index in items.indices where changed.contains(items[index].path) {
                items[index].status = status
                items[index].isNew = false
            }
            await loadList()
        } catch {
            activity[id] = .failed(error.localizedDescription)
        }
    }

    /// Verschiebt alle Dokumente eines Reiters, z. B. alle Vorschläge in die Mappe.
    func moveAll(from source: CollectionItemStatus, to target: CollectionItemStatus, in id: Int64) async {
        await setStatus(target, paths: items(source).map(\.path), in: id)
    }

    // MARK: Übersicht: Beschreibungen und Zusammenfassung

    /// Dokumente der Übersicht in ihrer Reihenfolge (= Nummern [n]).
    var overviewItems: [CollectionItem] { items(.accepted) }

    /// Aufgenommene Dokumente ohne (eigene oder automatische) Beschreibung.
    var missingDescriptions: [CollectionItem] {
        overviewItems.filter { ($0.description ?? "").isEmpty }
    }

    /// Hinweis, falls kein Chat-Modell gewählt ist.
    var chatModelProblem: String? {
        let model = settings.chatModel
        guard !model.isEmpty, ollama.chatModels.contains(where: { $0.name == model }) else {
            return "Für Beschreibungen und Zusammenfassung oben rechts ein Chat-Modell wählen."
        }
        return nil
    }

    /// Schreibt die fehlenden Kurzbeschreibungen nacheinander. Fertige bleiben gespeichert;
    /// ein erneuter Start macht beim Rest weiter. Eigene Texte werden nie überschrieben.
    func generateDescriptions(in id: Int64) {
        guard textJobs[id] == nil, let store, let indexStore = indexing.store,
              let topic = openCollection?.topic, openCollection?.id == id
        else { return }
        let pending = missingDescriptions.filter { !$0.descriptionEdited }
        guard !pending.isEmpty else { return }
        textErrors[id] = nil
        textJobs[id] = TextJob(kind: .descriptions, total: pending.count)
        textTasks[id] = Task { [weak self] in
            guard let self else { return }
            defer {
                self.textJobs[id] = nil
                self.textTasks[id] = nil
            }
            do {
                let describer = try await self.makeDescriber()
                for item in pending {
                    try Task.checkCancellation()
                    let leading = (try? await indexStore.leadingText(path: item.path, maxCharacters: CollectionPrompt.leadingCharacters)) ?? ""
                    let text = try await describer.describe(
                        topic: topic, fileName: item.fileName,
                        leadingText: leading.isEmpty ? item.passage : leading, passage: item.passage
                    )
                    try Task.checkCancellation()
                    if !text.isEmpty {
                        try await store.setDescription(text, edited: false, path: item.path, in: id)
                        self.updateLocalItem(item.path, in: id) {
                            $0.description = text
                            $0.descriptionEdited = false
                        }
                    }
                    self.textJobs[id]?.done += 1
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { self.textErrors[id] = error.localizedDescription }
            }
        }
    }

    /// Schreibt die Themen-Zusammenfassung neu – nur aus den aufgenommenen Dokumenten.
    func generateSummary(in id: Int64) {
        guard textJobs[id] == nil, let store, let collection = openCollection, collection.id == id else { return }
        let documents = overviewItems
        guard !documents.isEmpty else { return }
        textErrors[id] = nil
        textJobs[id] = TextJob(kind: .summary, total: 1)
        textTasks[id] = Task { [weak self] in
            guard let self else { return }
            defer {
                self.textJobs[id] = nil
                self.textTasks[id] = nil
            }
            do {
                let describer = try await self.makeDescriber()
                let sources = documents.map {
                    SummarySource(fileName: $0.fileName, description: $0.description, passage: $0.passage)
                }
                let text = try await describer.summarize(topic: collection.topic, sources: sources)
                try Task.checkCancellation()
                guard !text.isEmpty else { return }
                let summary = TopicSummary(text: text, sources: documents.map(\.path), isEdited: false, createdAt: .now)
                try await store.setSummary(summary, in: id)
                if self.openCollection?.id == id { self.openCollection?.summary = summary }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { self.textErrors[id] = error.localizedDescription }
            }
        }
    }

    func cancelTextJob(_ id: Int64) {
        textTasks[id]?.cancel()
    }

    /// Eigene Beschreibung sichern. Leerer Text = zurück zu „keine Beschreibung“ (kann dann neu erstellt werden).
    func saveDescription(_ text: String, path: String, in id: Int64) async {
        guard let store else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await store.setDescription(trimmed.isEmpty ? nil : trimmed, edited: !trimmed.isEmpty, path: path, in: id)
            updateLocalItem(path, in: id) {
                $0.description = trimmed.isEmpty ? nil : trimmed
                $0.descriptionEdited = !trimmed.isEmpty
            }
        } catch {
            textErrors[id] = error.localizedDescription
        }
    }

    /// Eigene Fassung der Zusammenfassung sichern – die Nummern beziehen sich auf die aktuelle Reihenfolge.
    func saveSummary(_ text: String, in id: Int64) async {
        guard let store, openCollection?.id == id else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = trimmed.isEmpty
            ? nil
            : TopicSummary(text: trimmed, sources: overviewItems.map(\.path), isEdited: true, createdAt: .now)
        do {
            try await store.setSummary(summary, in: id)
            openCollection?.summary = summary
        } catch {
            textErrors[id] = error.localizedDescription
        }
    }

    func setIncludeSummary(_ include: Bool, in id: Int64) async {
        guard let store else { return }
        do {
            try await store.setIncludeSummary(include, in: id)
            if openCollection?.id == id { openCollection?.includeSummary = include }
        } catch {
            textErrors[id] = error.localizedDescription
        }
    }

    // MARK: Übersichtsdatei

    /// Übersicht der geöffneten Mappe – Grundlage für HTML, Markdown und PDF.
    func overview(for id: Int64) -> CollectionOverview? {
        guard let collection = openCollection, collection.id == id, !overviewItems.isEmpty else { return nil }
        return CollectionOverview.make(collection: collection, items: overviewItems)
    }

    /// Erstellt die Übersicht als PDF in einem temporären Ordner, zum Ansehen.
    /// Ältere Ansichts-PDFs werden dabei entfernt (nicht beim Schließen – sie könnten noch in „Vorschau“ offen sein).
    func overviewPDF(for id: Int64) async throws -> URL {
        guard let overview = overview(for: id) else { throw CollectionError.emptyOverview }
        let folder = Self.temporaryFolder(Self.overviewFolderName)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: Self.fileSafeName(overview.title) + " – Übersicht.pdf")
        try await OverviewPDFRenderer.render(html: OverviewRenderer.html(overview), to: url)
        return url
    }

    // MARK: Export

    /// Was beim Export einer Mappe hineinkommt – direkt aus der Datenbank, die Mappe muss nicht geöffnet sein.
    func exportPlan(for id: Int64) async throws -> CollectionExportPlan {
        guard let store else { throw CollectionError.emptyOverview }
        guard let collection = try await store.collection(id: id) else { throw CollectionError.emptyOverview }
        let accepted = try await store.items(in: id).filter { $0.status == .accepted }
        guard !accepted.isEmpty else { throw CollectionError.emptyOverview }
        return await Task.detached(priority: .userInitiated) {
            CollectionExporter.plan(collection: collection, items: accepted)
        }.value
    }

    // MARK: Temporäre Dateien

    /// Ansichts-PDFs der Übersicht.
    nonisolated static let overviewFolderName = "MacCortex-Übersicht"
    /// Zwischenablage beim Export – enthält unverschlüsselte Kopien der Dokumente.
    nonisolated static let exportFolderName = "MacCortex-Export"

    nonisolated static func temporaryFolder(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
    }

    /// Beim App-Start: Reste früherer Sitzungen entfernen (Ansichts-PDFs, abgebrochene Exporte).
    nonisolated static func removeTemporaryFiles() {
        for name in [overviewFolderName, exportFolderName] {
            try? FileManager.default.removeItem(at: temporaryFolder(name))
        }
    }

    nonisolated static func fileSafeName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "[/:\\\\]", with: "-", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? "Mappe" : String(cleaned.prefix(120))
    }

    private func makeDescriber() async throws -> CollectionDescriber {
        guard await ollama.ensureRunning() else { throw SearchError.ollamaUnavailable }
        if let problem = chatModelProblem { throw CollectionError.noChatModel(problem) }
        let model = settings.chatModel
        return CollectionDescriber(
            ollama: ollama.service, model: model,
            think: ollama.thinkOption, numCtx: await ollama.contextLengthOverride(for: model)
        )
    }

    private func updateLocalItem(_ path: String, in id: Int64, _ change: (inout CollectionItem) -> Void) {
        guard openCollection?.id == id, let index = items.firstIndex(where: { $0.path == path }) else { return }
        change(&items[index])
    }

    // MARK: Ordner ausschließen

    /// Blendet alle Vorschläge aus diesem Ordner (inkl. Unterordnern) aus – auch künftige.
    func excludeFolder(_ folder: String, in id: Int64) async {
        guard let store else { return }
        let hidden = suggestionCount(in: folder)
        do {
            try await store.excludeFolder(folder, in: id)
            await reload(id)
            lastFolderExclusion[id] = (CollectionFolders.normalized(folder), hidden)
        } catch {
            activity[id] = .failed(error.localizedDescription)
        }
    }

    /// Hebt den Ausschluss auf – die Vorschläge sind sofort wieder da.
    func includeFolder(_ folder: String, in id: Int64) async {
        guard let store else { return }
        do {
            try await store.includeFolder(folder, in: id)
            if lastFolderExclusion[id]?.folder == CollectionFolders.normalized(folder) { lastFolderExclusion[id] = nil }
            await reload(id)
        } catch {
            activity[id] = .failed(error.localizedDescription)
        }
    }

    // MARK: Suchen / Aktualisieren

    func isSearching(_ id: Int64) -> Bool { activity(for: id) == .searching }

    /// Sucht nach passenden Dokumenten. Bei einer Aktualisierung werden neue Funde als „neu“ markiert.
    func refresh(_ id: Int64, isInitial: Bool = false) {
        guard tasks[id] == nil, let store, let indexStore = indexing.store else { return }
        activity[id] = .searching
        lastRefreshResult[id] = nil
        lastFolderExclusion[id] = nil
        tasks[id] = Task { [weak self] in
            guard let self else { return }
            defer { self.tasks[id] = nil }
            do {
                guard let collection = try await store.collection(id: id) else { return }
                let index = try await self.readyIndex()
                let finder = CollectionFinder(
                    store: indexStore,
                    embedder: OllamaEmbedder(service: self.ollama.service, modelName: self.settings.embeddingModel)
                )
                let candidates = try await finder.find(topic: collection.topic, in: index)
                try Task.checkCancellation()
                let result = try await store.applyCandidates(candidates, to: id, markNew: !isInitial)
                self.activity[id] = .idle
                if !isInitial { self.lastRefreshResult[id] = result }
                await self.reload(id)
            } catch is CancellationError {
                self.activity[id] = .idle
            } catch {
                self.activity[id] = .failed(error.localizedDescription)
            }
        }
    }

    func cancelRefresh(_ id: Int64) {
        tasks[id]?.cancel()
    }

    /// Vektorindex für die Suche – wartet kurz, falls er beim Start noch geladen wird.
    private func readyIndex() async throws -> VectorIndex {
        if indexing.modelMismatch != nil {
            throw CollectionError.modelMismatch
        }
        var waited = 0
        while search.isLoadingIndex && search.currentIndex.isEmpty && waited < 150 {
            try await Task.sleep(for: .milliseconds(200))
            waited += 1
        }
        let index = search.currentIndex
        guard !index.isEmpty else { throw CollectionError.emptyIndex }
        guard await ollama.ensureRunning() else { throw SearchError.ollamaUnavailable }
        return index
    }

    // MARK: Dateien

    func openFile(_ item: CollectionItem) {
        NSWorkspace.shared.open(item.url)
    }

    func revealInFinder(_ item: CollectionItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func copyPath(_ item: CollectionItem) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(item.path, forType: .string)
    }
}

enum CollectionError: LocalizedError, Equatable {
    case emptyIndex
    case modelMismatch
    case noChatModel(String)
    case emptyOverview

    var errorDescription: String? {
        switch self {
        case .emptyIndex:
            "Noch nichts indexiert – füge in der Übersicht einen Ordner hinzu, damit MacCortex Dokumente finden kann."
        case .modelMismatch:
            "Der Index passt nicht zum gewählten Embedding-Modell. Baue ihn in der Übersicht neu auf."
        case .noChatModel(let message):
            message
        case .emptyOverview:
            "Die Mappe enthält noch keine Dokumente."
        }
    }
}
