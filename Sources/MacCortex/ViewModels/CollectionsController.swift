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
    /// Suchbereich der geöffneten Mappe – leer = ganzer Index.
    private(set) var searchFolders: [String] = []
    /// Kategorien der geöffneten Notfallmappe (leer bei Themenmappen).
    private(set) var categories: [EmergencyCategory] = []
    /// Einträge der geöffneten Notfallmappe (Anbieter, Nummern, Kontakt …).
    private(set) var entries: [EmergencyEntry] = []
    /// Fortschritt der Suche einer Notfallmappe: durchsuchte Kategorien.
    private(set) var searchProgress: [Int64: (done: Int, total: Int)] = [:]
    /// Zuletzt ausgeschlossener Ordner je Mappe – für „Rückgängig“ in der Statuszeile.
    private(set) var lastFolderExclusion: [Int64: (folder: String, hidden: Int)] = [:]
    /// Laufende Textarbeit des Sprachmodells je Mappe (Beschreibungen oder Zusammenfassung).
    private(set) var textJobs: [Int64: TextJob] = [:]
    /// Letzter Fehler beim Erstellen von Texten je Mappe.
    private(set) var textErrors: [Int64: String] = [:]

    /// Für das Menü „Zu einer Mappe hinzufügen“: Kategorien aller Notfallmappen.
    private(set) var menuCategories: [Int64: [EmergencyCategory]] = [:]
    /// Aufgenommene Dokumente samt Kopien → Mappen, in denen sie liegen (Häkchen im Menü).
    private(set) var memberships: [String: [CollectionMembership]] = [:]
    /// Letztes Hinzufügen aus Suche oder Chat – für den Hinweis mit „Öffnen“ und „Rückgängig“.
    private(set) var lastAddition: AdditionNotice?
    /// Name für eine neue (Unter-)Kategorie wird abgefragt.
    var categoryPrompt: CategoryPrompt?

    /// Woher ein Dokument hinzugefügt wurde – der Hinweis erscheint nur dort.
    enum AdditionOrigin: Equatable { case search, chat }

    struct AdditionNotice: Identifiable, Equatable {
        let id = UUID()
        let addition: CollectionAddition
        let origin: AdditionOrigin
        let collectionName: String
        /// „Versicherungen › Haftpflicht“ – nur bei Notfallmappen.
        let categoryTitle: String?
    }

    struct CategoryPrompt: Identifiable, Equatable {
        let id = UUID()
        let collectionID: Int64
        /// Hauptkategorie, unter der eine Unterkategorie entsteht; nil = neue Hauptkategorie.
        let parent: EmergencyCategory?
        let document: CollectionDocument
        let origin: AdditionOrigin
    }

    struct TextJob: Equatable {
        enum Kind: Equatable { case descriptions, summary, entries }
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
    /// Notfallmappe: Vorschläge aus Kategorien, die „nicht zutreffen“, sind ebenfalls ausgeblendet.
    /// `category` filtert auf eine Kategorie samt ihren Unterkategorien; `""` = Dokumente ohne Kategorie.
    func items(_ status: CollectionItemStatus, category: String? = nil) -> [CollectionItem] {
        let hiddenCategories = Set(categories.filter { !categories.isActive($0) }.map(\.key))
        let family = category.map { $0.isEmpty ? [""] : categories.family(of: $0) }
        return items.filter { item in
            guard item.status == status else { return false }
            if let family, !family.contains(item.category ?? "") { return false }
            guard status == .suggested else { return true }
            return !CollectionFolders.isHidden(item.path, by: excludedFolders)
                && !(item.category.map(hiddenCategories.contains) ?? false)
        }
    }

    /// Dokumente ohne (gültige) Kategorie – z. B. nach dem Entfernen einer eigenen Kategorie.
    var hasUncategorizedItems: Bool {
        let keys = Set(categories.map(\.key))
        return items.contains { item in item.category.map { !keys.contains($0) } ?? true }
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
            memberships = try await store.memberships()
            var categories: [Int64: [EmergencyCategory]] = [:]
            for summary in summaries where summary.collection.kind == .emergency {
                categories[summary.id] = try await store.categories(in: summary.id)
            }
            menuCategories = categories
            isLoaded = true
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Für den Chat: Name und aufgenommene Dokumente einer Mappe samt identischer Kopien;
    /// nil, wenn es die Mappe nicht mehr gibt.
    func chatDocuments(_ id: Int64) async -> (name: String, paths: [String])? {
        guard let store, let collection = try? await store.collection(id: id) else { return nil }
        let items = (try? await store.items(in: id)) ?? []
        let paths = items.filter { $0.status == .accepted }.flatMap { [$0.path] + $0.copies }
        return (collection.name, Array(Set(paths)).sorted())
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
            let scope = try await store.searchFolders(in: id)
            let loadedCategories = collection.kind == .emergency ? try await store.categories(in: id) : []
            let loadedEntries = collection.kind == .emergency ? try await store.entries(in: id) : []
            let paths = loaded.map(\.path)
            let missing = await Task.detached(priority: .userInitiated) {
                Set(paths.filter { !FileManager.default.fileExists(atPath: $0) })
            }.value
            openCollection = collection
            items = loaded
            excludedFolders = folders
            searchFolders = scope
            categories = loadedCategories
            entries = loadedEntries
            missingPaths = missing
        } catch {
            activity[id] = .failed(error.localizedDescription)
        }
    }

    /// Nach einem Abgleich mit verschobenen Dateien: gespeicherte Pfade nachziehen und neu laden.
    func applyMoves(_ remap: PathRemap) async {
        guard let store else { return }
        do {
            guard try await store.applyMoves(remap) else { return }
            await loadList()
            if let id = openCollection?.id { await open(id) }
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func reload(_ id: Int64) async {
        await loadList()
        if openCollection?.id == id || path.last == id { await open(id) }
    }

    // MARK: Anlegen, Bearbeiten, Löschen

    /// Legt eine Themenmappe an, öffnet sie und sucht sofort nach passenden Dokumenten.
    func create(name: String, topic: String, searchFolders folders: [String] = []) async {
        guard let store else { return }
        let topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = Self.resolvedName(name, topic: topic)
        do {
            let collection = try await store.create(name: name, kind: .topic, topic: topic)
            try await store.setSearchFolders(folders, in: collection.id)
            await loadList()
            openCollection = collection
            items = []
            excludedFolders = []
            searchFolders = CollectionFolders.withoutNested(folders)
            categories = []
            entries = []
            missingPaths = []
            path = [collection.id]
            refresh(collection.id, isInitial: true)
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Legt eine Notfallmappe mit diesen Kategorien an, öffnet sie und sucht sofort je Kategorie.
    func createEmergency(name: String, categories: [EmergencyCategory], searchFolders folders: [String] = []) async {
        guard let store else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let collection = try await store.create(
                name: trimmed.isEmpty ? EmergencyCategories.defaultName : trimmed,
                kind: .emergency, topic: EmergencyCategories.topic
            )
            try await store.setCategories(categories, in: collection.id)
            try await store.setSearchFolders(folders, in: collection.id)
            await loadList()
            openCollection = collection
            items = []
            excludedFolders = []
            searchFolders = CollectionFolders.withoutNested(folders)
            self.categories = EmergencyCategories.ordered(categories)
            entries = []
            missingPaths = []
            path = [collection.id]
            refresh(collection.id, isInitial: true)
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Name und Kategorien einer Notfallmappe sichern. Ändert sich, wonach gesucht wird, wird gleich neu gesucht.
    /// `searchFolders`: neuer Suchbereich – nil lässt ihn, wie er ist.
    func updateEmergency(
        _ id: Int64, name: String, categories updated: [EmergencyCategory], searchFolders folders: [String]? = nil
    ) async {
        guard let store else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let previous = try await store.categories(in: id)
            let scopeChanged = try await changeSearchFolders(folders, in: id)
            guard let collection = try await store.collection(id: id) else { return }
            try await store.update(
                id: id, name: trimmed.isEmpty ? EmergencyCategories.defaultName : trimmed, topic: collection.topic
            )
            try await store.setCategories(updated, in: id)
            await reload(id)
            if scopeChanged || Self.needsSearch(old: previous, new: updated) { refresh(id) }
        } catch {
            activity[id] = .failed(error.localizedDescription)
        }
    }

    /// Neu suchen, wenn eine Kategorie hinzukommt, wieder zutrifft (auch über ihre Hauptkategorie)
    /// oder andere Suchbegriffe bzw. einen anderen eigenen Suchbereich hat. Wegnehmen oder „trifft nicht zu“ wirkt ohne Suche (Vorschläge werden nur ausgeblendet).
    nonisolated static func needsSearch(old: [EmergencyCategory], new: [EmergencyCategory]) -> Bool {
        let previous = Dictionary(old.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        return new.contains { category in
            guard new.isActive(category) else { return false }
            guard let before = previous[category.key] else { return true }
            return !old.isActive(before) || before.terms != category.terms
                || CollectionFolders.withoutNested(before.searchFolders) != CollectionFolders.withoutNested(category.searchFolders)
        }
    }

    /// Ordnet Dokumente einer anderen Kategorie zu – auch bei späteren Aktualisierungen.
    func setCategory(_ key: String, paths: [String], in id: Int64) async {
        guard let store, !paths.isEmpty else { return }
        do {
            try await store.setCategory(key, paths: paths, in: id)
            let changed = Set(paths)
            for index in items.indices where changed.contains(items[index].path) {
                items[index].category = key
                items[index].categoryEdited = true
            }
            entries = try await store.entries(in: id)
            memberships = try await store.memberships()
        } catch {
            activity[id] = .failed(error.localizedDescription)
        }
    }

    /// Kategorien einer (nicht unbedingt geöffneten) Notfallmappe.
    func loadCategories(_ id: Int64) async -> [EmergencyCategory] {
        guard let store else { return [] }
        return (try? await store.categories(in: id)) ?? []
    }

    /// „Trifft nicht zu“ für eine Kategorie umschalten – direkt aus der Checkliste.
    func setApplicable(_ applicable: Bool, category key: String, in id: Int64) async {
        guard let collection = openCollection, collection.id == id else { return }
        var updated = categories
        guard let index = updated.firstIndex(where: { $0.key == key }) else { return }
        updated[index].isApplicable = applicable
        await updateEmergency(id, name: collection.name, categories: updated)
    }

    /// Ohne Namen: erster Begriff des Themas.
    nonisolated static func resolvedName(_ name: String, topic: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let first = topic.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline }).first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return first.isEmpty ? String(localized: "New Collection") : String(first.prefix(60))
    }

    /// `searchFolders`: neuer Suchbereich – nil lässt ihn, wie er ist.
    func update(_ id: Int64, name: String, topic: String, searchFolders folders: [String]? = nil) async {
        guard let store, let current = summaries.first(where: { $0.id == id })?.collection ?? openCollection else { return }
        let topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = Self.resolvedName(name, topic: topic)
        do {
            try await store.update(id: id, name: name, topic: topic)
            let scopeChanged = try await changeSearchFolders(folders, in: id)
            await reload(id)
            // Neues Thema oder anderer Suchbereich → gleich passend suchen.
            if topic != current.topic || scopeChanged { refresh(id, isInitial: false) }
        } catch {
            activity[id] = .failed(error.localizedDescription)
        }
    }

    /// Suchbereich einer (nicht unbedingt geöffneten) Mappe – für das Bearbeiten-Blatt.
    func loadSearchFolders(_ id: Int64) async -> [String] {
        guard let store else { return [] }
        return (try? await store.searchFolders(in: id)) ?? []
    }

    /// Sichert einen geänderten Suchbereich. - Returns: true, wenn er sich geändert hat (dann neu suchen).
    private func changeSearchFolders(_ folders: [String]?, in id: Int64) async throws -> Bool {
        guard let store, let folders else { return false }
        let before = try await store.searchFolders(in: id)
        guard CollectionFolders.withoutNested(folders) != before else { return false }
        try await store.setSearchFolders(folders, in: id)
        return true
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
                searchFolders = []
                categories = []
                entries = []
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
                if status != .accepted { items[index].entriesExtracted = false }
            }
            // Einträge folgen den aufgenommenen Dokumenten (Verknüpfungen werden gelöst).
            if openCollection?.id == id, openCollection?.kind == .emergency {
                entries = try await store.entries(in: id)
            }
            await loadList()
        } catch {
            activity[id] = .failed(error.localizedDescription)
        }
    }

    /// Verschiebt alle Dokumente eines Reiters, z. B. alle Vorschläge in die Mappe – optional nur einer Kategorie.
    func moveAll(
        from source: CollectionItemStatus, to target: CollectionItemStatus, category: String? = nil, in id: Int64
    ) async {
        await setStatus(target, paths: items(source, category: category).map(\.path), in: id)
    }

    // MARK: Aus Suche und Chat hinzufügen

    /// Nimmt ein Dokument in eine Mappe auf (bei Notfallmappen in `category`). Identische Kopien im Index
    /// werden mitgegeben, damit kein zweiter Eintrag für denselben Inhalt entsteht.
    func add(_ document: CollectionDocument, category: String?, to id: Int64, from origin: AdditionOrigin) async {
        guard let store else { return }
        do {
            var document = document
            document.copies = (try? await indexing.store?.identicalCopies(of: document.path)) ?? []
            let addition = try await store.addDocument(document, category: category, to: id)
            let collection = try await store.collection(id: id)
            let categories = try await store.categories(in: id)
            lastAddition = AdditionNotice(
                addition: addition, origin: origin,
                collectionName: collection?.name ?? "",
                categoryTitle: categories.pathTitle(of: category)
            )
            await reload(id)
        } catch {
            lastAddition = nil
            loadError = error.localizedDescription
        }
    }

    /// „Rückgängig“ im Hinweis.
    func undoLastAddition() async {
        guard let store, let notice = lastAddition else { return }
        lastAddition = nil
        guard notice.addition.outcome != .alreadyIn else { return }
        do {
            try await store.undo(notice.addition)
            await reload(notice.addition.collectionID)
        } catch {
            loadError = error.localizedDescription
        }
    }

    func dismissAddition(_ id: AdditionNotice.ID) {
        if lastAddition?.id == id { lastAddition = nil }
    }

    /// Nächste Aktion dort, wo hinzugefügt wurde (neue Suche, neue Frage, anderer Bereich): Hinweis schließen.
    func dismissAddition(from origin: AdditionOrigin) {
        if lastAddition?.origin == origin { lastAddition = nil }
    }

    /// Legt die abgefragte (Unter-)Kategorie an und nimmt das Dokument darin auf. Der Name ist zugleich
    /// der Suchbegriff; gesucht wird erst bei der nächsten Aktualisierung. Gibt es den Namen dort schon,
    /// wird die vorhandene Kategorie genommen – auch eine, die bisher „nicht zutraf“ (sie trifft dann wieder zu).
    func createCategory(named title: String, for prompt: CategoryPrompt) async {
        guard let store else { return }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        do {
            var categories = try await store.categories(in: prompt.collectionID)
            let key: String
            if let index = categories.firstIndex(where: {
                $0.parentKey == prompt.parent?.key
                    && EmergencyCategories.normalized($0.title) == EmergencyCategories.normalized(title)
            }) {
                key = categories[index].key
                // War sie als „trifft nicht zu“ markiert (deshalb nicht im Menü), trifft sie jetzt wieder zu.
                if !categories[index].isApplicable {
                    categories[index].isApplicable = true
                    try await store.setCategories(categories, in: prompt.collectionID)
                }
            } else {
                let category = EmergencyCategories.custom(title: title, terms: title, parentKey: prompt.parent?.key)
                categories.append(category)
                try await store.setCategories(categories, in: prompt.collectionID)
                key = category.key
            }
            await add(prompt.document, category: key, to: prompt.collectionID, from: prompt.origin)
        } catch {
            loadError = error.localizedDescription
        }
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
            return String(localized: "Choose a chat model at the top right for descriptions and the summary.")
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

    // MARK: Notfallmappe: Einträge und Hinweise

    /// Aufgenommene Dokumente, deren Angaben noch nicht ausgelesen sind.
    var pendingExtraction: [CollectionItem] {
        overviewItems.filter { !$0.entriesExtracted }
    }

    /// Liest nacheinander Anbieter, Nummern und Kontakt aus den noch nicht ausgelesenen Dokumenten.
    /// Fertige bleiben gespeichert; ein erneuter Start macht beim Rest weiter.
    func extractEntries(in id: Int64) {
        guard textJobs[id] == nil, let store, let indexStore = indexing.store, openCollection?.id == id else { return }
        let pending = pendingExtraction
        guard !pending.isEmpty else { return }
        let titles = Dictionary(
            categories.map { ($0.key, categories.pathTitle(of: $0.key) ?? $0.title) }, uniquingKeysWith: { first, _ in first }
        )
        textErrors[id] = nil
        textJobs[id] = TextJob(kind: .entries, total: pending.count)
        textTasks[id] = Task { [weak self] in
            guard let self else { return }
            defer {
                self.textJobs[id] = nil
                self.textTasks[id] = nil
            }
            do {
                let extractor = try await self.makeExtractor()
                for item in pending {
                    try Task.checkCancellation()
                    // Inzwischen aus der Mappe genommen: überspringen.
                    guard self.openCollection?.id != id
                            || self.items.first(where: { $0.path == item.path })?.status == .accepted
                    else {
                        self.textJobs[id]?.done += 1
                        continue
                    }
                    let text = (try? await indexStore.leadingText(
                        path: item.path, maxCharacters: EmergencyPrompt.leadingCharacters
                    )) ?? ""
                    let fields = text.isBlank ? nil : try await extractor.extract(
                        fileName: item.fileName, categoryTitle: item.category.flatMap { titles[$0] }, text: text
                    )
                    try Task.checkCancellation()
                    try await store.applyExtraction(fields, path: item.path, category: item.category, in: id)
                    self.updateLocalItem(item.path, in: id) { $0.entriesExtracted = true }
                    if self.openCollection?.id == id { self.entries = try await store.entries(in: id) }
                    self.textJobs[id]?.done += 1
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { self.textErrors[id] = error.localizedDescription }
            }
        }
    }

    /// Ersetzt alle unberührten automatischen Einträge und liest alle Dokumente neu aus.
    func reextractEntries(in id: Int64) async {
        guard let store, textJobs[id] == nil, openCollection?.id == id else { return }
        do {
            try await store.resetExtraction(in: id)
            for index in items.indices { items[index].entriesExtracted = false }
            entries = try await store.entries(in: id)
            extractEntries(in: id)
        } catch {
            textErrors[id] = error.localizedDescription
        }
    }

    /// Eintrag anlegen oder sichern.
    func saveEntry(_ entry: EmergencyEntry, in id: Int64) async {
        guard let store else { return }
        do {
            try await store.saveEntry(entry, in: id)
            if openCollection?.id == id { entries = try await store.entries(in: id) }
        } catch {
            textErrors[id] = error.localizedDescription
        }
    }

    func deleteEntry(_ entryID: Int64, in id: Int64) async {
        guard let store else { return }
        do {
            try await store.deleteEntry(id: entryID, in: id)
            entries.removeAll { $0.id == entryID }
        } catch {
            textErrors[id] = error.localizedDescription
        }
    }

    func setChecked(_ checked: Bool, entry entryID: Int64, in id: Int64) async {
        guard let store else { return }
        do {
            try await store.setEntryChecked(checked, id: entryID, in: id)
            if let index = entries.firstIndex(where: { $0.id == entryID }) { entries[index].isChecked = checked }
        } catch {
            textErrors[id] = error.localizedDescription
        }
    }

    /// „Wichtige Hinweise“ sichern.
    func saveNotes(_ text: String, in id: Int64) async {
        guard let store else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await store.setNotes(trimmed, in: id)
            if openCollection?.id == id { openCollection?.notes = trimmed }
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
        let title: String
        let html: String
        if let collection = openCollection, collection.id == id, collection.kind == .emergency {
            // Notfallmappe: dieselbe Übersicht wie im Export (mit Einträgen, ohne fehlende Dateien).
            let plan = CollectionExporter.emergencyPlan(
                collection: collection, categories: categories, items: overviewItems, entries: entries
            )
            guard let document = plan.emergency, !document.sections.isEmpty || !document.notes.isEmpty else {
                throw CollectionError.emptyOverview
            }
            title = document.title
            html = EmergencyOverviewRenderer.html(document)
        } else {
            guard let overview = overview(for: id) else { throw CollectionError.emptyOverview }
            title = overview.title
            html = OverviewRenderer.html(overview)
        }
        let folder = Self.temporaryFolder(Self.overviewFolderName)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: Self.fileSafeName(title) + String(localized: " – Overview.pdf"))
        try await OverviewPDFRenderer.render(html: html, to: url)
        return url
    }

    // MARK: Export

    /// Was beim Export einer Mappe hineinkommt – direkt aus der Datenbank, die Mappe muss nicht geöffnet sein.
    func exportPlan(for id: Int64) async throws -> CollectionExportPlan {
        guard let store else { throw CollectionError.emptyOverview }
        guard let collection = try await store.collection(id: id) else { throw CollectionError.emptyOverview }
        let accepted = try await store.items(in: id).filter { $0.status == .accepted }
        guard !accepted.isEmpty else { throw CollectionError.emptyOverview }
        if collection.kind == .emergency {
            let categories = try await store.categories(in: id)
            let entries = try await store.entries(in: id)
            return await Task.detached(priority: .userInitiated) {
                CollectionExporter.emergencyPlan(
                    collection: collection, categories: categories, items: accepted, entries: entries
                )
            }.value
        }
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
        return cleaned.isEmpty ? String(localized: "Collection") : String(cleaned.prefix(120))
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

    private func makeExtractor() async throws -> EmergencyExtractor {
        guard await ollama.ensureRunning() else { throw SearchError.ollamaUnavailable }
        if let problem = chatModelProblem { throw CollectionError.noChatModel(problem) }
        let model = settings.chatModel
        return EmergencyExtractor(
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
                let embedder = OllamaEmbedder(service: self.ollama.service, modelName: self.settings.embeddingModel)
                let scope = try await store.searchFolders(in: id)
                let candidates: [CollectionCandidate]
                switch collection.kind {
                case .topic:
                    var finder = CollectionFinder(store: indexStore, embedder: embedder)
                    finder.folders = scope
                    candidates = try await finder.find(topic: collection.topic, in: index)
                case .emergency:
                    let categories = try await store.categories(in: id)
                    defer { self.searchProgress[id] = nil }
                    var finder = EmergencyFinder(store: indexStore, embedder: embedder)
                    finder.folders = scope
                    candidates = try await finder.find(categories: categories, in: index) { done, total in
                            await MainActor.run { self.searchProgress[id] = (done, total) }
                        }
                }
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
            String(localized: "Nothing indexed yet – add a folder in the overview so MacCortex can find documents.")
        case .modelMismatch:
            String(localized: "The index doesn’t match the selected embedding model. Rebuild it in the overview.")
        case .noChatModel(let message):
            message
        case .emptyOverview:
            String(localized: "The collection doesn’t contain any documents yet.")
        }
    }
}
