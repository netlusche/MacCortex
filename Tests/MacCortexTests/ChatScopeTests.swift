import Foundation
import Testing
@testable import MacCortex

@Suite("Chat-Bereich – Ordner und Mappen")
struct ChatScopeTests {
    @Test func titlesAndPromptTexts() {
        #expect(ChatScope.folders(["/r/Finanzen/02 - STEUER"]).title == "02 - STEUER")
        #expect(ChatScope.collection(id: 3, name: "Scrum").title == "Scrum")
        #expect(ChatScope.collection(id: 3, name: "Scrum").promptLocation == "in der Mappe „Scrum“")
        #expect(ChatScope.folders(["/r/Steuer"]).promptDescription == "den Ordner „Steuer“")
        #expect(ChatScope.all.promptDescription == nil)

        let prompt = ChatPrompt.systemPrompt(scope: .collection(id: 3, name: "Scrum"))
        #expect(prompt.contains("Der Nutzer hat die Suche auf die Mappe „Scrum“ beschränkt"))
        #expect(prompt.contains("„Dazu finde ich in der Mappe „Scrum“ nichts.“"))
        #expect(!ChatPrompt.systemPrompt().contains("beschränkt"))
        #expect(ChatPrompt.noSourcesAnswer(in: nil) == ChatPrompt.noSourcesAnswer)
        #expect(ChatPrompt.noSourcesAnswer(in: .all) == ChatPrompt.noSourcesAnswer)
        #expect(ChatPrompt.noSourcesAnswer(in: .folders(["/r/Steuer"])).contains("Steuer"))
    }

    @Test func storesAsJSONAndFallsBackToAll() {
        let scopes: [ChatScope] = [.folders(["/r/a", "/r/b"]), .collection(id: 7, name: "Notfallmappe")]
        for scope in scopes {
            #expect(ChatScope.decode(scope.json) == scope)
        }
        #expect(ChatScope.all.json == nil)
        #expect(ChatScope.decode(nil) == .all)
        #expect(ChatScope.decode("kaputt") == .all)
    }

    @Test func followsMovedFolders() {
        let remap = PathRemap(files: [:], folders: ["/r/Finanzen": "/r/Geld"])
        #expect(ChatScope.folders(["/r/Finanzen/Steuer"]).remapped(remap) == .folders(["/r/Geld/Steuer"]))
        #expect(ChatScope.folders(["/r/Anderes"]).remapped(remap) == nil)
        #expect(ChatScope.collection(id: 1, name: "x").remapped(remap) == nil)
    }

    @Test func resolvedScopeContainsFoldersAndFiles() {
        let folders = ResolvedChatScope(scope: .folders(["/r/Steuer/"]), folders: ["/r/Steuer/"])
        #expect(folders.contains("/r/Steuer/2023/bescheid.pdf"))
        #expect(!folders.contains("/r/Steuerberater/x.pdf"))
        let files = ResolvedChatScope(scope: .collection(id: 1, name: "M"), files: ["/r/a.pdf"])
        #expect(files.contains("/r/a.pdf"))
        #expect(!files.contains("/r/b.pdf"))
        #expect(ResolvedChatScope.all.contains("/irgendwo/x.pdf"))
    }

    @Test @MainActor func recentScopesAreUniqueNewestFirstAndLimited() {
        let suite = "MacCortexTests.ChatScope.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        for index in 0..<7 { settings.rememberChatScope(.folders(["/r/\(index)"])) }
        settings.rememberChatScope(.folders(["/r/4"]))
        settings.rememberChatScope(.all)
        #expect(settings.recentChatScopes.count == AppSettings.recentChatScopeLimit)
        #expect(settings.recentChatScopes.first == .folders(["/r/4"]))
        #expect(AppSettings(defaults: defaults).recentChatScopes == settings.recentChatScopes)
    }

    // MARK: Speichern

    @Test func chatAndQuestionScopesArePersistedAndFollowMoves() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = dir.url.appending(path: "chats.sqlite")
        let store = try ChatStore(url: url)
        let chatID = UUID()
        let folder = ChatScope.folders(["/r/Finanzen/Steuer"])
        try await store.createChat(id: chatID, title: "Steuer", scope: folder)
        try await store.saveTurn(ChatTurn(role: .user, text: "Erstattung 2023?", scope: folder), in: chatID, position: 0)
        try await store.saveTurn(ChatTurn(role: .assistant, text: "…"), in: chatID, position: 1)

        let reopened = try ChatStore(url: url)
        #expect(try await reopened.chats().first?.scope == folder)
        let turns = try await reopened.turns(in: chatID)
        #expect(turns[0].scope == folder)
        #expect(turns[1].scope == nil)

        try await reopened.applyMoves(PathRemap(files: [:], folders: ["/r/Finanzen": "/r/Geld"]))
        #expect(try await reopened.chats().first?.scope == .folders(["/r/Geld/Steuer"]))
        #expect(try await reopened.turns(in: chatID)[0].scope == .folders(["/r/Geld/Steuer"]))

        try await reopened.setScope(.all, id: chatID)
        #expect(try await reopened.chats().first?.scope == .all)
    }

    // MARK: Suche

    private func makeIndex(_ dir: TemporaryDirectory) async throws -> IndexStore {
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        try await store.prepareKeywordIndex()
        func save(_ path: String, _ text: String, _ embedding: [Float]) async throws {
            try await store.save(
                FileRecord(path: path, size: 1, mtime: 1, hash: path, status: .indexed, error: nil, chunkCount: 0, indexedAt: 0),
                chunks: [StoredChunk(ordinal: 0, location: nil, text: text, embedding: embedding)]
            )
        }
        try await save("/r/Mappe/scrum.md", "Scrum Sprint Review", [1, 0])
        try await save("/r/Andere/scrum-buch.pdf", "Scrum Sprint Planning", [1, 0])
        try await save("/r/Andere/kanban.pdf", "Kanban Board", [0, 1])
        return store
    }

    @Test func keywordSearchAndChunksRespectFiles() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try await makeIndex(dir)
        #expect(try await store.keywordSearch(#""sprint""#, limit: 10).count == 2)
        #expect(try await store.keywordSearch(#""sprint""#, limit: 10, files: ["/r/Mappe/scrum.md"]).count == 1)
        #expect(try await store.chunkIDs(forFiles: ["/r/Mappe/scrum.md", "/r/Andere/kanban.pdf"]).count == 2)
        #expect(try await store.chunkIDs(forFiles: []).isEmpty)
    }

    @Test func retrieverKeepsKeywordHitsInsideRestrictedIndex() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try await makeIndex(dir)
        let full = VectorIndex(try await store.loadEmbeddings())
        var service = ChatService(store: store, embedder: FixedEmbedder(vector: [1, 0]), ollama: OllamaService())
        service.scope = ResolvedChatScope(scope: .collection(id: 1, name: "M"), files: ["/r/Mappe/scrum.md"])
        let index = try await service.scopedIndex(full)
        let sources = try await service.retrieveSources(question: "Sprint", previousQuestions: [], index: index)
        #expect(sources.map(\.path) == ["/r/Mappe/scrum.md"])

        // Leere Mappe: nichts durchsuchen statt alles.
        service.scope = ResolvedChatScope(scope: .collection(id: 2, name: "Leer"))
        #expect(try await service.scopedIndex(full).isEmpty)
    }
}

/// Liefert für jeden Text denselben Vektor – für Suchen ohne Ollama.
private struct FixedEmbedder: TextEmbedder {
    let vector: [Float]
    var modelName: String { "fixed" }
    func embed(_ texts: [String]) async throws -> [[Float]] { texts.map { _ in vector } }
}
