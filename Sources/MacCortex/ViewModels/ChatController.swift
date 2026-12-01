import AppKit
import Foundation
import Observation

/// Eine Nachricht im Chat-Verlauf (nur für die laufende Sitzung).
struct ChatTurn: Identifiable, Equatable {
    enum Role: Equatable { case user, assistant }

    enum State: Equatable {
        case retrieving
        case generating
        case done
        case noSources
        case stopped
        case failed(String)
    }

    let id = UUID()
    let role: Role
    var text: String
    var sources: [ChatSource] = []
    var state: State = .done

    var isInProgress: Bool { state == .retrieving || state == .generating }
}

@MainActor
@Observable
final class ChatController {
    private(set) var turns: [ChatTurn] = []
    var input = ""

    /// Quelle, die in der Vorschau-Seitenleiste zu sehen ist.
    private(set) var preview: PreviewTarget?
    private(set) var previewedSource: PreviewedSource?
    var isPreviewVisible = false

    struct PreviewedSource: Equatable {
        let turnID: ChatTurn.ID
        let number: Int
    }

    var isResponding: Bool { responseTask != nil }
    var canSend: Bool { !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isResponding }

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let ollama: OllamaController
    @ObservationIgnored private let indexing: IndexingController
    @ObservationIgnored private let search: SearchController
    @ObservationIgnored private var contextLengths: [String: Int?] = [:]
    private var responseTask: Task<Void, Never>?

    init(settings: AppSettings, ollama: OllamaController, indexing: IndexingController, search: SearchController) {
        self.settings = settings
        self.ollama = ollama
        self.indexing = indexing
        self.search = search
    }

    var hasIndex: Bool { search.hasIndex }
    var modelMismatch: Bool { indexing.modelMismatch != nil }
    var chatModelName: String { OllamaModel.normalizedName(settings.chatModel) }

    // MARK: Aktionen

    func send() {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isResponding else { return }

        let previousQuestions = turns.filter { $0.role == .user }.map(\.text)
        let history = completedHistory()
        input = ""
        turns.append(ChatTurn(role: .user, text: question))
        let answer = ChatTurn(role: .assistant, text: "", state: .retrieving)
        turns.append(answer)

        responseTask = Task { [weak self] in
            await self?.respond(to: question, previousQuestions: previousQuestions, history: history, turnID: answer.id)
            self?.responseTask = nil
        }
    }

    func stop() {
        responseTask?.cancel()
    }

    func newChat() {
        stop()
        turns = []
        input = ""
        preview = nil
        previewedSource = nil
        isPreviewVisible = false
    }

    /// Zeigt eine Quelle in der Vorschau; markiert werden die Begriffe der zugehörigen Frage.
    func showPreview(_ source: ChatSource, in turnID: ChatTurn.ID) {
        preview = PreviewTarget(
            path: source.path,
            location: source.location,
            passageText: source.text,
            terms: SnippetBuilder.terms(in: question(answeredBy: turnID) ?? "")
        )
        previewedSource = PreviewedSource(turnID: turnID, number: source.number)
        isPreviewVisible = true
    }

    private func question(answeredBy turnID: ChatTurn.ID) -> String? {
        guard let index = turns.firstIndex(where: { $0.id == turnID }) else { return nil }
        return turns[..<index].last(where: { $0.role == .user })?.text
    }

    func revealSource(_ source: ChatSource) {
        NSWorkspace.shared.activateFileViewerSelecting([source.url])
    }

    func openSource(_ source: ChatSource) {
        NSWorkspace.shared.open(source.url)
    }

    /// Klick auf einen `[n]`-Verweis im Antworttext.
    func handleSourceLink(_ url: URL, in turnID: ChatTurn.ID) -> Bool {
        guard let link = ChatPrompt.sourceLink(from: url) else { return false }
        return showSource(number: link.number, in: turnID)
    }

    /// Verweis, der über macOS ankommt (VoiceOver, Tastatur-Bedienung). Ohne Antwort-ID gilt
    /// die jüngste Antwort, die diese Quelle enthält.
    func handleOpenedURL(_ url: URL) -> Bool {
        guard let link = ChatPrompt.sourceLink(from: url) else { return false }
        let turnID = link.turnID
            ?? turns.last(where: { $0.role == .assistant && $0.sources.contains { $0.number == link.number } })?.id
        guard let turnID else { return false }
        return showSource(number: link.number, in: turnID)
    }

    private func showSource(number: Int, in turnID: ChatTurn.ID) -> Bool {
        guard let source = turns.first(where: { $0.id == turnID })?.sources.first(where: { $0.number == number }) else {
            return false
        }
        showPreview(source, in: turnID)
        return true
    }

    // MARK: Antwort erzeugen

    private func respond(to question: String, previousQuestions: [String], history: [ChatMessage], turnID: ChatTurn.ID) async {
        guard let store = indexing.store else {
            update(turnID) { $0.state = .failed("Der Index ist nicht verfügbar.") }
            return
        }
        guard await ollama.ensureRunning() else {
            update(turnID) { $0.state = .failed(SearchError.ollamaUnavailable.localizedDescription) }
            return
        }
        let model = settings.chatModel
        guard !model.isEmpty, ollama.chatModels.contains(where: { $0.name == model }) else {
            update(turnID) { $0.state = .failed("Bitte oben rechts ein Chat-Modell wählen.") }
            return
        }

        let service = ChatService(
            store: store,
            embedder: OllamaEmbedder(service: ollama.service, modelName: settings.embeddingModel),
            ollama: ollama.service
        )

        do {
            let sources = try await service.retrieveSources(
                question: question, previousQuestions: previousQuestions, index: search.currentIndex
            )
            guard !sources.isEmpty else {
                update(turnID) {
                    $0.text = ChatPrompt.noSourcesAnswer
                    $0.state = .noSources
                }
                return
            }
            update(turnID) {
                $0.sources = sources
                $0.state = .generating
            }

            let think: Bool? = ollama.selectedChatModel?.supportsThinking == true ? false : nil
            let numCtx = await contextLengthOverride(for: model)
            for try await chunk in service.answer(
                model: model, question: question, sources: sources, history: history, think: think, numCtx: numCtx
            ) {
                let content = chunk.content
                if !content.isEmpty { update(turnID) { $0.text += content } }
            }
            try Task.checkCancellation()
            update(turnID) {
                $0.text = $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
                $0.state = .done
            }
        } catch is CancellationError {
            update(turnID) { $0.state = .stopped }
        } catch {
            if Task.isCancelled {
                update(turnID) { $0.state = .stopped }
            } else {
                update(turnID) { $0.state = .failed(error.localizedDescription) }
            }
        }
    }

    /// Modelle ohne eigene Kontextlänge bekommen 16k; Modelle mit fester Länge (z. B. „-64k“) nichts,
    /// damit Ollama ein bereits geladenes Modell nicht neu laden muss.
    private func contextLengthOverride(for model: String) async -> Int? {
        if contextLengths[model] == nil {
            contextLengths[model] = .some(try? await ollama.service.contextLength(of: model))
        }
        return (contextLengths[model] ?? nil) == nil ? 16_384 : nil
    }

    /// Bisherige, abgeschlossene Fragen und Antworten (ohne Quellentexte) als Gesprächskontext.
    private func completedHistory() -> [ChatMessage] {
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

    private func update(_ id: ChatTurn.ID, _ change: (inout ChatTurn) -> Void) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        change(&turns[index])
    }
}
