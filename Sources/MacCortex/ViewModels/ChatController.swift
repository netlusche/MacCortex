import AppKit
import Foundation
import Observation

/// Eine Nachricht im Chat-Verlauf.
struct ChatTurn: Identifiable, Equatable, Sendable {
    enum Role: Equatable, Sendable { case user, assistant }

    enum State: Equatable, Sendable {
        case retrieving
        case generating
        case done
        case noSources
        case stopped
        case failed(String)
    }

    /// Fest, weil sie in den `[n]`-Verweisen steckt und mitgespeichert wird.
    let id: UUID
    let role: Role
    var text: String
    var sources: [ChatSource]
    var state: State
    /// Während der Suche: Es werden auch passende Ordner gesucht (nur für die Statuszeile, wird nicht gespeichert).
    var isFolderSearch = false
    /// Fragen: Bereich, mit dem sie gestellt wurde (nil bei Antworten).
    var scope: ChatScope?
    /// Antworten: Mit Bezug auf die vorige Frage gesucht (und deren Quellen übernommen).
    var isFollowUp = false
    /// Antworten auf Musikfragen: Wunsch und Zahl der passenden Alben (Quellen = Auswahl daraus).
    var music: MusicAnswerInfo?
    /// Während der Suche: Es werden Alben gesucht (nur für die Statuszeile).
    var isMusicSearch = false
    /// Antworten auf Filmfragen: Wunsch und Zahl der passenden Filme (Quellen = Auswahl daraus).
    var film: FilmAnswerInfo?
    /// Während der Suche: Es werden Filme gesucht (nur für die Statuszeile).
    var isFilmSearch = false

    init(
        id: UUID = UUID(), role: Role, text: String, sources: [ChatSource] = [], state: State = .done,
        scope: ChatScope? = nil, isFollowUp: Bool = false, music: MusicAnswerInfo? = nil, film: FilmAnswerInfo? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.sources = sources
        self.state = state
        self.scope = scope
        self.isFollowUp = isFollowUp
        self.music = music
        self.film = film
    }

    var isInProgress: Bool { state == .retrieving || state == .generating }
    /// Antwort auf eine Musik- oder Filmfrage: Ihre Quellen sind Alben bzw. Filme.
    var isMediaAnswer: Bool { music != nil || film != nil }
}

@MainActor
@Observable
final class ChatController {
    /// Gespeicherte Chats, zuletzt benutzte zuerst.
    private(set) var chats: [ChatSummary] = []
    private(set) var isLoaded = false
    /// Der sichtbare Chat. Ein neuer Chat hat schon eine ID, wird aber erst beim ersten Senden gespeichert.
    private(set) var currentChatID = UUID()
    /// Auswahl in der Verlaufsliste: meist nur der sichtbare Chat, mit ⌘/⇧-Klick auch mehrere.
    private(set) var selection: Set<UUID> = []
    /// Nachrichten der Chats im Speicher: der sichtbare und der, dessen Antwort gerade läuft.
    private var conversations: [UUID: [ChatTurn]] = [:]
    /// Die laufende Antwort – höchstens eine zur Zeit, weil Ollama lokal rechnet. Sie läuft weiter,
    /// wenn man den Chat wechselt.
    private(set) var activeResponse: ActiveResponse?
    /// Letzter Fehler beim Laden oder Speichern des Verlaufs; der Chat selbst funktioniert weiter.
    private(set) var storeError: String?
    var input = ""
    /// Bereich des sichtbaren Chats – gilt ab der nächsten Frage. Ein neuer Chat beginnt mit allen Dokumenten.
    private(set) var scope: ChatScope = .all
    /// Hinweis, wenn ein Bereich nicht mehr gilt (Mappe gelöscht, Ordner nicht mehr im Index).
    private(set) var scopeNotice: String?
    /// Zuletzt exportierte Datei – für die Zeile „… gesichert · Im Finder anzeigen“.
    private(set) var exportedFile: URL?
    /// Fehler beim letzten Export.
    private(set) var exportError: String?
    /// Liefert Name und Dokumente (samt Kopien) einer Mappe; nil, wenn es sie nicht mehr gibt.
    @ObservationIgnored var collectionDocuments: ((Int64) async -> (name: String, paths: [String])?)?

    struct ActiveResponse: Equatable {
        let chatID: UUID
        let turnID: UUID
    }

    /// Quelle, die in der Vorschau-Seitenleiste zu sehen ist.
    private(set) var preview: PreviewTarget?
    private(set) var previewedSource: PreviewedSource?
    var isPreviewVisible = false

    struct PreviewedSource: Equatable {
        let turnID: ChatTurn.ID
        let number: Int
    }

    var turns: [ChatTurn] { conversations[currentChatID] ?? [] }
    var isResponding: Bool { activeResponse != nil }
    /// Die laufende Antwort gehört zum sichtbaren Chat.
    var isRespondingHere: Bool { activeResponse?.chatID == currentChatID }
    /// Titel des Chats, dessen Antwort gerade in einem anderen Chat läuft.
    var respondingElsewhereTitle: String? {
        guard let id = activeResponse?.chatID, id != currentChatID else { return nil }
        return chats.first { $0.id == id }?.title ?? String(localized: "New Chat")
    }
    var isCurrentChatSaved: Bool { chats.contains { $0.id == currentChatID } }
    /// Weiterfragen braucht einen passenden Index; lesen geht immer.
    var canWrite: Bool { hasIndex && !modelMismatch }
    var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isResponding && canWrite
    }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let ollama: OllamaController
    @ObservationIgnored private let indexing: IndexingController
    @ObservationIgnored private let search: SearchController
    @ObservationIgnored private let store: ChatStore?
    @ObservationIgnored private var responseTask: Task<Void, Never>?
    @ObservationIgnored private var requestedChatID: UUID?

    init(settings: AppSettings, ollama: OllamaController, indexing: IndexingController, search: SearchController) {
        self.settings = settings
        self.ollama = ollama
        self.indexing = indexing
        self.search = search
        do {
            store = try ChatStore(url: ChatStore.defaultURL())
        } catch {
            store = nil
            storeError = error.localizedDescription
        }
    }

    /// Einstellung „Chats speichern“.
    var savesChats: Bool { settings.saveChats }

    var hasIndex: Bool { search.hasIndex }
    var modelMismatch: Bool { indexing.modelMismatch != nil }
    var chatModelName: String { OllamaModel.normalizedName(settings.chatModel) }

    // MARK: Verlauf

    func loadChats() async {
        guard let store else { return }
        do {
            chats = try await store.chats()
            selection.formIntersection(Set(chats.map(\.id)))
            if selection.isEmpty, chats.contains(where: { $0.id == currentChatID }) { selection = [currentChatID] }
            isLoaded = true
        } catch {
            storeError = error.localizedDescription
        }
    }

    /// Auswahl aus der Liste: Genau ein Chat wird geöffnet; bei mehreren bleibt der sichtbare Chat stehen.
    func select(_ ids: Set<UUID>) {
        selection = ids
        if ids.count == 1, let id = ids.first, id != currentChatID {
            Task { await open(id) }
        }
    }

    /// Chats, auf die eine Aktion an `summary` wirkt: die ganze Auswahl, wenn er dazugehört.
    func targets(for summary: ChatSummary) -> [ChatSummary] {
        guard selection.contains(summary.id), selection.count > 1 else { return [summary] }
        return chats.filter { selection.contains($0.id) }
    }

    /// Ausgewählte Chats (z. B. für ⌫); ohne Auswahl der sichtbare, falls gespeichert.
    var selectedChats: [ChatSummary] {
        let ids = selection.isEmpty ? [currentChatID] : selection
        return chats.filter { ids.contains($0.id) }
    }

    /// IDs der Chats, die zur Suche passen; `nil` = keine Suche.
    func search(_ query: String) async -> Set<UUID>? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let store else { return nil }
        do {
            return try await store.chatIDs(matching: query)
        } catch {
            storeError = error.localizedDescription
            return []
        }
    }

    /// Öffnet einen gespeicherten Chat. Eine laufende Antwort in einem anderen Chat läuft weiter.
    func open(_ id: UUID) async {
        guard id != currentChatID else { return }
        requestedChatID = id
        if conversations[id] == nil {
            guard let store else { return }
            do {
                let loaded = try await store.turns(in: id)
                guard requestedChatID == id else { return }
                conversations[id] = loaded
                Task { await fillArtwork(in: id) }
            } catch {
                storeError = error.localizedDescription
                return
            }
        }
        guard requestedChatID == id else { return }
        show(id)
    }

    /// Leerer neuer Chat. Eine laufende Antwort läuft im Hintergrund weiter.
    func newChat() {
        requestedChatID = nil
        show(UUID())
        input = ""
    }

    func rename(_ id: UUID, to title: String) async {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let store else { return }
        do {
            try await store.rename(id: id, title: title)
            if let index = chats.firstIndex(where: { $0.id == id }) { chats[index].title = title }
        } catch {
            storeError = error.localizedDescription
        }
    }

    func setPinned(_ pinned: Bool, ids: Set<UUID>) async {
        guard let store, !ids.isEmpty else { return }
        let now = Date.now
        do {
            try await store.setPinned(pinned, ids: ids, now: now)
        } catch {
            storeError = error.localizedDescription
            return
        }
        for index in chats.indices where ids.contains(chats[index].id) {
            chats[index].pinnedAt = pinned ? (chats[index].pinnedAt ?? now) : nil
        }
        chats.sort(by: ChatSummary.listOrder)
    }

    /// Löscht Chats endgültig; eine laufende Antwort darin wird vorher gestoppt.
    func delete(_ ids: Set<UUID>) async {
        guard let store, !ids.isEmpty else { return }
        if let active = activeResponse?.chatID, ids.contains(active) {
            responseTask?.cancel()
            await responseTask?.value
        }
        do {
            try await store.delete(ids: ids)
        } catch {
            storeError = error.localizedDescription
            return
        }
        chats.removeAll { ids.contains($0.id) }
        selection.subtract(ids)
        if ids.contains(currentChatID) {
            newChat()
        }
        for id in ids where id != currentChatID {
            conversations[id] = nil
        }
    }

    /// „Alle Chats löschen“ aus den Einstellungen – auf Wunsch ohne die angepinnten.
    func deleteAll(keepingPinned: Bool) async {
        await loadChats()
        await delete(Set(chats.filter { !keepingPinned || !$0.isPinned }.map(\.id)))
    }

    private func show(_ id: UUID) {
        let previous = currentChatID
        currentChatID = id
        scope = chats.first { $0.id == id }?.scope ?? .all
        scopeNotice = nil
        dismissExportNotice()
        selection = chats.contains { $0.id == id } ? [id] : []
        preview = nil
        previewedSource = nil
        isPreviewVisible = false
        releaseIfUnused(previous)
    }

    /// Nachrichten eines Chats, der weder sichtbar ist noch antwortet, werden aus dem Speicher genommen.
    /// Nach einem Abgleich mit verschobenen Dateien: Quellen gespeicherter und geladener Chats nachziehen.
    func applyMoves(_ remap: PathRemap) async {
        if let store {
            do { try await store.applyMoves(remap) } catch { storeError = error.localizedDescription }
        }
        for (chatID, turns) in conversations {
            for turn in turns {
                if let sources = turn.sources.remapped(remap) { update(turn.id, in: chatID) { $0.sources = sources } }
                if let scope = turn.scope?.remapped(remap) { update(turn.id, in: chatID) { $0.scope = scope } }
            }
        }
        for index in chats.indices {
            if let mapped = chats[index].scope.remapped(remap) { chats[index].scope = mapped }
        }
        if let mapped = scope.remapped(remap) { scope = mapped }
    }

    // MARK: Bereich

    /// Bereich des sichtbaren Chats ändern; gilt ab der nächsten Frage und wird mit dem Chat gespeichert.
    /// `remember`: unter „Zuletzt benutzt“ merken (nicht beim Entfernen einzelner Ordner).
    func setScope(_ newScope: ChatScope, remember: Bool = true) {
        scopeNotice = nil
        guard newScope != scope else { return }
        scope = newScope
        if remember { settings.rememberChatScope(newScope) }
        let chatID = currentChatID
        if let index = chats.firstIndex(where: { $0.id == chatID }) {
            chats[index].scope = newScope
            if let store { Task { try? await store.setScope(newScope, id: chatID) } }
        }
    }

    /// „Im Chat fragen“ aus einer Mappe: neuer Chat, der sich nur auf sie stützt.
    func startChat(in scope: ChatScope) {
        newChat()
        setScope(scope)
    }

    /// „Nur hier weiterfragen“ an einem Ordner aus einer Antwort.
    func askOnlyIn(_ folder: ChatSource) {
        guard folder.isFolder else { return }
        setScope(.folders([folder.path]))
    }

    /// Ordner aus der Auswahl, die nicht im Index liegen.
    func reportRejectedFolders(_ rejected: [String]) {
        scopeNotice = rejected.isEmpty ? nil : ScopeFolders.rejectedMessage(rejected)
    }

    /// Ordner zum Ordnerbereich hinzufügen (bei „alle Dokumente“ wird es einer); Hinweis für Ordner außerhalb
    /// des Index und solche, die schon enthalten sind.
    func addScopeFolders(_ accepted: [String], rejected: [String]) {
        let current: [String]
        if case .folders(let folders) = scope { current = folders } else { current = [] }
        let result = CollectionFolders.adding(accepted, to: current)
        if !result.folders.isEmpty { setScope(.folders(result.folders)) }
        scopeNotice = ScopeFolders.selectionNotice(rejected: rejected, covered: result.covered)
    }

    /// Einen Ordner aus dem Bereich nehmen; der letzte führt zurück zu allen Dokumenten.
    func removeScopeFolder(_ folder: String) {
        guard case .folders(let folders) = scope else { return }
        let rest = CollectionFolders.removing(folder, from: folders)
        setScope(rest.isEmpty ? .all : .folders(rest), remember: false)
    }

    /// Bereich, der vor dieser Frage im Verlauf angezeigt wird – wenn er sich gegenüber der vorigen Frage
    /// geändert hat (bei der ersten Frage nur, wenn sie nicht alle Dokumente durchsucht).
    func scopeChange(before turn: ChatTurn) -> (scope: ChatScope, isFirst: Bool)? {
        guard turn.role == .user, let index = turns.firstIndex(where: { $0.id == turn.id }) else { return nil }
        let current = turn.scope ?? .all
        guard let previous = turns[..<index].last(where: { $0.role == .user }) else {
            return current.isAll ? nil : (current, true)
        }
        return (previous.scope ?? .all) == current ? nil : (current, false)
    }

    /// Bereich, mit dem die Frage zu dieser Antwort gestellt wurde.
    func scope(answeredBy turnID: ChatTurn.ID) -> ChatScope? {
        guard let index = turns.firstIndex(where: { $0.id == turnID }) else { return nil }
        return turns[..<index].last(where: { $0.role == .user })?.scope
    }

    /// Bereich für die Suche auflösen. Gibt es eine Mappe nicht mehr oder liegt kein Ordner mehr im Index,
    /// gilt wieder „Alle Dokumente“ – mit Hinweis.
    private func resolve(_ scope: ChatScope, chatID: UUID) async -> ResolvedChatScope {
        switch scope {
        case .all:
            return .all
        case .folders(let folders):
            let roots = ScopeFolders.indexedRoots(settings)
            let indexed = folders.filter { ScopeFolders.isIndexed($0, roots: roots) }
            guard !indexed.isEmpty else {
                fallBack(from: scope, chatID: chatID, notice: String(localized: "“\(scope.title)” is no longer in the index – searching all documents again."))
                return .all
            }
            return ResolvedChatScope(scope: scope, folders: indexed)
        case .collection(let id, let name):
            guard let documents = await collectionDocuments?(id) else {
                fallBack(from: scope, chatID: chatID, notice: String(localized: "The collection “\(name)” no longer exists – searching all documents again."))
                return .all
            }
            return ResolvedChatScope(scope: .collection(id: id, name: documents.name), files: documents.paths)
        }
    }

    private func fallBack(from old: ChatScope, chatID: UUID, notice: String) {
        if chatID == currentChatID, scope == old {
            scope = .all
            scopeNotice = notice
        }
        if let index = chats.firstIndex(where: { $0.id == chatID }), chats[index].scope == old {
            chats[index].scope = .all
            if let store { Task { try? await store.setScope(.all, id: chatID) } }
        }
    }

    private func releaseIfUnused(_ id: UUID) {
        guard id != currentChatID, activeResponse?.chatID != id else { return }
        conversations[id] = nil
    }

    // MARK: Aktionen

    func send() {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isResponding, canWrite else { return }
        input = ""
        ask(question)
    }

    /// „In deinen Filmen suchen“ unter einer Dokument-Antwort: dieselbe Frage noch einmal, als Filmfrage.
    func askAsFilmQuestion(answeredBy turnID: ChatTurn.ID) {
        guard let question = question(answeredBy: turnID) else { return }
        ask(question, forceFilm: true)
    }

    /// Zeigt „In deinen Filmen suchen“ unter einer Dokument-Antwort, die auch Filme meinen könnte.
    func offersFilmSearch(for turn: ChatTurn) -> Bool {
        guard turn.role == .assistant, !turn.isMediaAnswer, !turn.isInProgress,
              let question = question(answeredBy: turn.id) else { return false }
        return FilmQuestion.couldMeanFilms(question)
    }

    private func ask(_ question: String, forceFilm: Bool = false) {
        guard !question.isEmpty, !isResponding, canWrite else { return }

        let chatID = currentChatID
        let previous = turns
        let previousQuestions = previous.filter { $0.role == .user }.map(\.text)
        let previousSources = previous.last.map(ChatPrompt.reusableSources(of:)) ?? PreviousSources()
        let previousMusic = MusicContext(turns: previous)
        let previousFilm = FilmContext(turns: previous)
        let history = completedHistory(previous)
        let model = settings.chatModel
        let isNewChat = !isCurrentChatSaved
        let persistent = settings.saveChats
        let title = ChatStore.title(from: question)
        let scope = self.scope
        scopeNotice = nil
        dismissExportNotice()

        let questionTurn = ChatTurn(role: .user, text: question, scope: scope)
        let answer = ChatTurn(role: .assistant, text: "", state: .retrieving)
        conversations[chatID, default: []] += [questionTurn, answer]
        activeResponse = ActiveResponse(chatID: chatID, turnID: answer.id)
        if persistent {
            markUsed(chatID, newTitle: isNewChat ? title : nil)
            if chatID == currentChatID { selection = [chatID] }
        }

        responseTask = Task { [weak self] in
            guard let self else { return }
            if isNewChat && persistent { await self.createChat(chatID, title: title, scope: scope) }
            await self.persist(questionTurn.id, in: chatID)
            await self.persist(answer.id, in: chatID, model: model)
            await self.respond(
                to: question, previousQuestions: previousQuestions, previousSources: previousSources, history: history,
                chatID: chatID, turnID: answer.id, model: model, scope: scope, previousMusic: previousMusic,
                previousFilm: previousFilm, forceFilm: forceFilm
            )
            await self.persist(answer.id, in: chatID, model: model)
            self.responseTask = nil
            self.activeResponse = nil
            self.releaseIfUnused(chatID)
        }
    }

    func stop() {
        responseTask?.cancel()
    }

    /// Zeigt eine Quelle in der Vorschau; markiert werden die Begriffe der zugehörigen Frage.
    /// - Parameter track: Songtitel, den die Album-Vorschau markieren soll (Songfragen).
    func showPreview(_ source: ChatSource, in turnID: ChatTurn.ID, track: String? = nil) {
        var target = previewTarget(for: source, in: turnID)
        if let track { target = PreviewTarget(path: target.path, location: target.location, passageText: target.passageText, terms: [track]) }
        preview = target
        previewedSource = PreviewedSource(turnID: turnID, number: source.number)
        isPreviewVisible = true
    }

    private func previewTarget(for source: ChatSource, in turnID: ChatTurn.ID) -> PreviewTarget {
        PreviewTarget(
            path: source.path,
            location: source.location,
            passageText: source.text,
            terms: SnippetBuilder.terms(in: question(answeredBy: turnID) ?? ""),
            unsearchedContent: source.unsearchedContent
        )
    }

    /// Für die große Vorschau: alle Fundstellen (ohne Ordner) der Antwort, deren Quelle gerade in der Vorschau ist.
    func previewSequence() -> (targets: [PreviewTarget], index: Int, select: (Int) -> Void)? {
        guard let previewed = previewedSource,
              let turn = turns.first(where: { $0.id == previewed.turnID }) else { return nil }
        let sources = turn.sources.filter { !$0.isFolder }
        guard let index = sources.firstIndex(where: { $0.number == previewed.number }) else { return nil }
        let targets = sources.map { previewTarget(for: $0, in: turn.id) }
        return (targets, index, { [weak self] newIndex in
            guard sources.indices.contains(newIndex) else { return }
            self?.showPreview(sources[newIndex], in: turn.id)
        })
    }

    func question(answeredBy turnID: ChatTurn.ID) -> String? {
        guard let index = turns.firstIndex(where: { $0.id == turnID }) else { return nil }
        return turns[..<index].last(where: { $0.role == .user })?.text
    }

    // MARK: Export

    /// Ein Chat als Export-Dokument – der sichtbare oder ein gespeicherter; nil, wenn er leer ist.
    func exportDocument(for id: UUID) async -> ChatExportDocument? {
        var turns = conversations[id] ?? []
        if turns.isEmpty, let store {
            do {
                turns = try await store.turns(in: id)
            } catch {
                exportError = error.localizedDescription
                return nil
            }
        }
        guard !turns.isEmpty else { return nil }
        let summary = chats.first { $0.id == id }
        let title = summary?.title ?? ChatStore.title(from: turns.first { $0.role == .user }?.text ?? "")
        // Alben und Filme: Titel, Künstler, Jahr und Cover frisch aus dem Index (ohne Index: wie Dokumente).
        let paths = Array(Set(turns.flatMap { $0.sources.filter { !$0.isFolder }.map(\.path) }))
        let media = (try? await indexing.store?.mediaSourceInfos(paths: paths)) ?? [:]
        return ChatExportDocument.make(
            title: title, createdAt: summary?.createdAt ?? .now, turns: turns, roots: roots, media: media
        )
    }

    /// Schreibt den Chat als Markdown bzw. PDF nach `url` (eine vorhandene Datei wird ersetzt).
    func export(_ document: ChatExportDocument, as format: ChatExportFormat, to url: URL) async {
        exportError = nil
        exportedFile = nil
        do {
            switch format {
            case .markdown:
                try ChatExportRenderer.markdown(document).write(to: url, atomically: true, encoding: .utf8)
            case .pdf:
                let html = ChatExportRenderer.html(document, artwork: MediaCollectionExport.embeddedArtwork)
                try await OverviewPDFRenderer.render(html: html, to: url)
            }
            exportedFile = url
        } catch {
            exportError = error.localizedDescription
        }
    }

    func dismissExportNotice() {
        exportedFile = nil
        exportError = nil
    }

    /// Eingelesene Wurzelordner, wie sie gerade eingestellt sind.
    var roots: IndexRoots { IndexRoots(folders: settings.folders) }

    /// Ordner einer Quelle ab dem eingelesenen Ordner, z. B. „Documents/Finanzen/Versicherungen“.
    func displayFolder(of source: ChatSource) -> String {
        roots.displayFolder(ofFile: source.path)
    }

    func revealSource(_ source: ChatSource) {
        NSWorkspace.shared.activateFileViewerSelecting([source.url])
    }

    func openSource(_ source: ChatSource) {
        NSWorkspace.shared.open(source.url)
    }

    /// Ordner einer Ordnerquelle im Finder öffnen.
    func openFolder(_ source: ChatSource) {
        NSWorkspace.shared.open(source.url)
    }

    /// Klick auf einen `[n]`- oder `[On]`-Verweis im Antworttext.
    func handleSourceLink(_ url: URL, in turnID: ChatTurn.ID) -> Bool {
        guard let link = ChatPrompt.sourceLink(from: url) else { return false }
        return showSource(number: link.number, isFolder: link.isFolder, in: turnID)
    }

    /// Verweis, der über macOS ankommt (VoiceOver, Tastatur-Bedienung). Ohne Antwort-ID gilt
    /// die jüngste Antwort, die diese Quelle enthält.
    func handleOpenedURL(_ url: URL) -> Bool {
        guard let link = ChatPrompt.sourceLink(from: url) else { return false }
        let matches = { (source: ChatSource) in source.number == link.number && source.isFolder == link.isFolder }
        let turnID = link.turnID
            ?? turns.last(where: { $0.role == .assistant && $0.sources.contains(where: matches) })?.id
        guard let turnID else { return false }
        return showSource(number: link.number, isFolder: link.isFolder, in: turnID)
    }

    /// Datei → Vorschau; Ordner → im Finder öffnen.
    private func showSource(number: Int, isFolder: Bool, in turnID: ChatTurn.ID) -> Bool {
        guard let source = turns.first(where: { $0.id == turnID })?.sources
            .first(where: { $0.number == number && $0.isFolder == isFolder }) else {
            return false
        }
        if isFolder {
            openFolder(source)
        } else {
            showPreview(source, in: turnID)
        }
        return true
    }

    // MARK: Antwort erzeugen

    private func respond(
        to question: String, previousQuestions: [String], previousSources: PreviousSources, history: [ChatMessage],
        chatID: UUID, turnID: ChatTurn.ID, model: String, scope: ChatScope, previousMusic: MusicContext = MusicContext(),
        previousFilm: FilmContext = FilmContext(), forceFilm: Bool = false
    ) async {
        guard let store = indexing.store else {
            update(turnID, in: chatID) { $0.state = .failed(String(localized: "The index is not available.")) }
            return
        }
        guard await ollama.ensureRunning() else {
            update(turnID, in: chatID) { $0.state = .failed(SearchError.ollamaUnavailable.localizedDescription) }
            return
        }
        guard !model.isEmpty, ollama.chatModels.contains(where: { $0.name == model }) else {
            update(turnID, in: chatID) { $0.state = .failed(String(localized: "Please choose a chat model at the top right.")) }
            return
        }

        var service = ChatService(
            store: store,
            embedder: OllamaEmbedder(service: ollama.service, modelName: settings.embeddingModel),
            ollama: ollama.service
        )
        service.roots = roots
        service.scope = await resolve(scope, chatID: chatID)

        do {
            // Ordnerfragen: zusätzlich passende Ordner als [O1] …; bei eindeutigen weniger Fundstellen.
            let folderQuestion = FolderQuestion.analyze(question, previousQuestions: previousQuestions)
            // Filmfragen („Welche Science-Fiction-Filme habe ich?“): Kandidaten aus der ganzen Sammlung – vor Musik,
            // damit „Musikfilme“ Filme bleiben.
            if forceFilm || (folderQuestion.intent == .none && service.scope.scope.isAll
                && FilmQuestion.mightBeFilmQuestion(question, inFilmConversation: previousFilm.request != nil)) {
                let films = try await store.chatFilms()
                if let request = filmRequest(for: question, previous: previousFilm, films: films, forced: forceFilm) {
                    try await respondToFilm(
                        question: question, request: request, films: films, previous: previousFilm, history: history,
                        service: service, store: store, chatID: chatID, turnID: turnID, model: model
                    )
                    return
                }
            }
            // Musikfragen („Schlag mir Heavy-Metal-Alben vor“): Kandidaten aus der ganzen Sammlung.
            if folderQuestion.intent == .none, service.scope.scope.isAll,
               let request = try await musicRequest(for: question, previous: previousMusic, store: store) {
                try await respondToMusic(
                    question: question, request: request, previous: previousMusic, history: history,
                    service: service, store: store, chatID: chatID, turnID: turnID, model: model
                )
                return
            }
            if folderQuestion.intent != .none { update(turnID, in: chatID) { $0.isFolderSearch = true } }
            let index = try await service.scopedIndex(search.currentIndex)
            let retrieval = try await service.retrieveSources(
                question: folderQuestion.retrievalQuestion(for: question), previousQuestions: previousQuestions,
                previousSources: previousSources, index: index, limit: folderQuestion.intent == .folders ? 4 : nil
            )
            let files = retrieval.sources
            let folders = try await service.retrieveFolders(for: folderQuestion, index: index)
            // Ortsfragen: die Datei aus dem passenden Ordner zuerst, falls die Suche sie nicht schon gefunden hat.
            let lead = await service.leadSources(paths: folders.leadFiles, excluding: files)
            // Dateien ohne gelesenen Inhalt, deren Name klar zur Frage passt (z. B. ein Bild ohne Text) – zuerst.
            let names = try await service.nameSources(question: question, existing: lead + files)
            let sources = ChatPrompt.renumbered(names.new + names.existing) + folders.folders
            guard !sources.isEmpty else {
                let answer = ChatPrompt.noSourcesAnswer(in: service.scope.scope)
                update(turnID, in: chatID) {
                    $0.text = answer
                    $0.state = .noSources
                }
                return
            }
            update(turnID, in: chatID) {
                $0.sources = sources
                $0.isFollowUp = retrieval.isFollowUp
                $0.state = .generating
            }
            await persist(turnID, in: chatID)
            // Alben und Filme unter den Quellen: Cover bzw. Poster gleich mit speichern.
            await fillArtwork(in: chatID)

            let think: Bool? = ollama.selectedChatModel?.supportsThinking == true ? false : nil
            let numCtx = await ollama.contextLengthOverride(for: model)
            // Zwischenstände gelegentlich sichern – falls die App mitten in der Antwort beendet wird.
            var lastSave = Date.now
            for try await chunk in service.answer(
                model: model, question: question, sources: sources, history: history, think: think, numCtx: numCtx
            ) {
                let content = chunk.content
                if !content.isEmpty { update(turnID, in: chatID) { $0.text += content } }
                if Date.now.timeIntervalSince(lastSave) > 2 {
                    lastSave = .now
                    await persist(turnID, in: chatID)
                }
            }
            try Task.checkCancellation()
            update(turnID, in: chatID) {
                $0.text = $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
                $0.state = .done
            }
        } catch is CancellationError {
            update(turnID, in: chatID) { $0.state = .stopped }
        } catch {
            if Task.isCancelled {
                update(turnID, in: chatID) { $0.state = .stopped }
            } else {
                update(turnID, in: chatID) { $0.state = .failed(error.localizedDescription) }
            }
        }
    }

    // MARK: Musikfragen

    /// Ist die Frage eine Musikfrage? Genres und Künstler kommen aus der Sammlung.
    private func musicRequest(for question: String, previous: MusicContext, store: IndexStore) async throws -> MusicRequest? {
        let albums = MusicCandidates.prepared(try await store.musicAlbums())
        guard !albums.isEmpty else { return nil }
        return MusicQuestion.analyze(
            question, vocabulary: MusicCandidates.vocabulary(albums), previous: previous.request,
            isFollowUp: previous.request != nil && MusicQuestion.isFollowUp(question)
        )
    }

    private func respondToMusic(
        question: String, request: MusicRequest, previous: MusicContext, history: [ChatMessage],
        service: ChatService, store: IndexStore, chatID: UUID, turnID: ChatTurn.ID, model: String
    ) async throws {
        update(turnID, in: chatID) { $0.isMusicSearch = true }
        // Schon Empfohlenes nicht noch einmal vorlegen (nur bei Folgefragen) – außer „Kannst du mir alle auflisten?“.
        // Bei Songs nicht: Aus denselben Alben können weitere Songs kommen.
        let excluded = request.listsAll != true && request.wantsSongs != true
            && (request == previous.request || MusicQuestion.isFollowUp(question))
            ? Set(try await store.mediaItemIDs(paths: previous.recommendedPaths).values)
            : []
        let found = try await service.musicSources(
            for: request, question: question, excluding: excluded, index: search.currentIndex
        )
        guard !found.sources.isEmpty else {
            update(turnID, in: chatID) {
                $0.text = MusicPrompt.noAlbumsAnswer
                $0.state = .noSources
                $0.music = MusicAnswerInfo(request: request, matchCount: 0)
            }
            return
        }
        update(turnID, in: chatID) {
            $0.sources = found.sources
            $0.music = MusicAnswerInfo(request: request, matchCount: found.matchCount)
            $0.state = .generating
        }
        await persist(turnID, in: chatID)

        let think: Bool? = ollama.selectedChatModel?.supportsThinking == true ? false : nil
        let numCtx = await ollama.contextLengthOverride(for: model)
        var lastSave = Date.now
        for try await chunk in service.answerMusic(
            model: model, question: question, sources: found.sources, matchCount: found.matchCount,
            overview: found.overview, request: request, history: history, think: think, numCtx: numCtx
        ) {
            let content = chunk.content
            if !content.isEmpty { update(turnID, in: chatID) { $0.text += content } }
            if Date.now.timeIntervalSince(lastSave) > 2 {
                lastSave = .now
                await persist(turnID, in: chatID)
            }
        }
        try Task.checkCancellation()
        update(turnID, in: chatID) {
            $0.text = $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
            $0.state = .done
        }
    }

    // MARK: Filmfragen

    /// Ist die Frage eine Filmfrage? Genres und Personen kommen aus der Sammlung.
    private func filmRequest(
        for question: String, previous: FilmContext, films: [ChatFilm], forced: Bool = false
    ) -> FilmRequest? {
        guard !films.isEmpty else { return nil }
        return FilmQuestion.analyze(
            question, vocabulary: FilmCandidates.vocabulary(films), previous: previous.request,
            isFollowUp: previous.request != nil && FilmQuestion.isFollowUp(question), forced: forced
        )
    }

    private func respondToFilm(
        question: String, request: FilmRequest, films: [ChatFilm], previous: FilmContext, history: [ChatMessage],
        service: ChatService, store: IndexStore, chatID: UUID, turnID: ChatTurn.ID, model: String
    ) async throws {
        update(turnID, in: chatID) { $0.isFilmSearch = true }
        // Schon Empfohlenes nicht noch einmal vorlegen (nur bei Folgefragen) – außer „Kannst du alle auflisten?“.
        let excluded = request.listsAll != true && (request == previous.request || FilmQuestion.isFollowUp(question))
            ? Set(try await store.mediaItemIDs(paths: previous.recommendedPaths).values)
            : []
        let found = try await service.filmSources(
            for: request, question: question, films: films, excluding: excluded, index: search.currentIndex
        )
        guard !found.sources.isEmpty else {
            update(turnID, in: chatID) {
                $0.text = FilmPrompt.noFilmsAnswer
                $0.state = .noSources
                $0.film = FilmAnswerInfo(request: request, matchCount: 0)
            }
            return
        }
        update(turnID, in: chatID) {
            $0.sources = found.sources
            $0.film = FilmAnswerInfo(request: request, matchCount: found.matchCount)
            $0.state = .generating
        }
        await persist(turnID, in: chatID)

        let think: Bool? = ollama.selectedChatModel?.supportsThinking == true ? false : nil
        let numCtx = await ollama.contextLengthOverride(for: model)
        var lastSave = Date.now
        for try await chunk in service.answerFilm(
            model: model, question: question, sources: found.sources, matchCount: found.matchCount,
            overview: found.overview, request: request, history: history, think: think, numCtx: numCtx
        ) {
            let content = chunk.content
            if !content.isEmpty { update(turnID, in: chatID) { $0.text += content } }
            if Date.now.timeIntervalSince(lastSave) > 2 {
                lastSave = .now
                await persist(turnID, in: chatID)
            }
        }
        try Task.checkCancellation()
        update(turnID, in: chatID) {
            $0.text = $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
            $0.state = .done
        }
    }

    /// Bisherige, abgeschlossene Fragen und Antworten (ohne Quellentexte) als Gesprächskontext.
    private func completedHistory(_ turns: [ChatTurn]) -> [ChatMessage] {
        turns.compactMap { turn in
            switch (turn.role, turn.state) {
            case (.user, _):
                ChatMessage(role: .user, content: turn.text)
            case (.assistant, .done), (.assistant, .noSources):
                ChatMessage(role: .assistant, content: turn.text)
            default:
                nil
            }
        }
    }

    private func update(_ id: ChatTurn.ID, in chatID: UUID, _ change: (inout ChatTurn) -> Void) {
        guard let index = conversations[chatID]?.firstIndex(where: { $0.id == id }) else { return }
        change(&conversations[chatID]![index])
    }

    // MARK: Speichern

    /// Neuer oder weiter benutzter Chat steht oben in der Liste – sofort, noch vor dem Speichern.
    private func markUsed(_ chatID: UUID, newTitle: String?) {
        let now = Date.now
        if let index = chats.firstIndex(where: { $0.id == chatID }) {
            chats[index].updatedAt = now
        } else {
            chats.append(ChatSummary(
                id: chatID, title: newTitle ?? String(localized: "New Chat"), createdAt: now, updatedAt: now, scope: scope
            ))
        }
        chats.sort(by: ChatSummary.listOrder)
    }

    private func createChat(_ id: UUID, title: String, scope: ChatScope) async {
        guard let store else { return }
        do {
            try await store.createChat(id: id, title: title, scope: scope)
        } catch {
            storeError = error.localizedDescription
        }
    }

    /// Cover bzw. Poster einmal aus dem Index holen und mit dem Chat speichern – für ältere Musik-Antworten
    /// und für Alben und Filme unter den Quellen anderer Antworten.
    private func fillArtwork(in chatID: UUID) async {
        guard let turns = conversations[chatID], let store = indexing.store else { return }
        let libraryRoots = (try? await store.mediaLibraries().map(\.rootPath)) ?? []
        let missing = ChatArtwork.missingPaths(in: turns) { path in
            MediaController.isMediaProfile(path, libraryRoots: libraryRoots)
        }
        guard !missing.isEmpty, let files = try? await store.mediaArtworkFiles(paths: missing),
              let current = conversations[chatID] else { return }
        let (filled, changed) = ChatArtwork.filled(current, files: files, queried: Set(missing))
        guard !changed.isEmpty else { return }
        conversations[chatID] = filled
        for turnID in changed { await persist(turnID, in: chatID) }
    }

    /// Gespeichert wird nur, solange „Chats speichern“ an ist und der Chat in der Liste steht.
    private func persist(_ turnID: ChatTurn.ID, in chatID: UUID, model: String? = nil) async {
        guard settings.saveChats, chats.contains(where: { $0.id == chatID }),
              let store, let turns = conversations[chatID],
              let position = turns.firstIndex(where: { $0.id == turnID }) else { return }
        do {
            try await store.saveTurn(turns[position], in: chatID, position: position, model: model)
            storeError = nil
        } catch {
            storeError = error.localizedDescription
        }
    }
}
