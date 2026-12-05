import Foundation
import Testing
@testable import MacCortex

/// Prüfpunkt für Chat-Fragen am echten Index – nur lokal, gegen eine **Kopie** des Index und eine laufende Ollama-Instanz:
///   MACCORTEX_REAL_INDEX=/pfad/zur/kopie/index.sqlite swift test --filter RealIndex
/// Optional: MACCORTEX_CHAT_MODEL (Standard qwen3.8:27b), MACCORTEX_QUESTIONS (Fragen, durch „|“ getrennt),
/// MACCORTEX_NO_ANSWER=1 (nur Quellen, ohne Modellantwort),
/// MACCORTEX_SCOPE_FOLDER=<Ordner> bzw. MACCORTEX_SCOPE_COLLECTION=<Mappen-ID> mit MACCORTEX_COLLECTIONS=<Kopie der
/// collections.sqlite> (Chat auf einen Bereich beschränkt). Gibt Quellen und Antworten aus, prüft nichts Hartes.
@Suite("RealIndex", .enabled(if: ProcessInfo.processInfo.environment["MACCORTEX_REAL_INDEX"] != nil))
struct RealIndexChatTests {
    private let environment = ProcessInfo.processInfo.environment

    private var questions: [[String]] {
        if let custom = environment["MACCORTEX_QUESTIONS"] {
            return custom.split(separator: "|").map { [String($0).trimmingCharacters(in: .whitespaces)] }
        }
        return [
            ["Wo liegt meine Diplomarbeit?"],
            ["Wo liegt die Sparrenburg?"],
            ["Wo finde ich meine Versicherungsnummer?"],
            ["Wo finde ich alles zu meiner Steuer?"],
            ["Welche Ordner gehören zu meinen Versicherungen?"],
            ["Welche Ordner würdest du heranziehen, um eine Notfallmappe für meine Familie zu erstellen? Enthalten sollen wichtige Infos zu Versicherungen, Banken und andere wichtige Information für die Familie erstellen zu können?",
             "Ich möchte nur die relevanten Ordner hier lokal wissen..."],
        ]
    }

    /// Wurzelordner aus den Einstellungen der App.
    private var roots: IndexRoots {
        let data = UserDefaults(suiteName: "com.netlusche.MacCortex")?.data(forKey: "indexedFolders")
        let folders = data.flatMap { try? JSONDecoder().decode([IndexedFolder].self, from: $0) } ?? []
        return IndexRoots(folders: folders)
    }

    private func scope() async throws -> ResolvedChatScope {
        if let folder = environment["MACCORTEX_SCOPE_FOLDER"] {
            let path = (folder as NSString).expandingTildeInPath
            return ResolvedChatScope(scope: .folders([path]), folders: [path])
        }
        if let id = environment["MACCORTEX_SCOPE_COLLECTION"].flatMap(Int64.init),
           let url = environment["MACCORTEX_COLLECTIONS"] {
            let collections = try CollectionStore(url: URL(fileURLWithPath: (url as NSString).expandingTildeInPath))
            let name = try await collections.collection(id: id)?.name ?? "?"
            let items = try await collections.items(in: id).filter { $0.status == .accepted }
            return ResolvedChatScope(scope: .collection(id: id, name: name), files: items.flatMap { [$0.path] + $0.copies })
        }
        return .all
    }

    @Test func answersQuestionsAgainstRealIndex() async throws {
        let path = (environment["MACCORTEX_REAL_INDEX"]! as NSString).expandingTildeInPath
        let model = environment["MACCORTEX_CHAT_MODEL"] ?? "qwen3.8:27b"
        let service = OllamaService()
        let store = try IndexStore(url: URL(fileURLWithPath: path))
        let embedder = OllamaEmbedder(service: service, modelName: "bge-m3", keepAlive: "5m")
        let fullIndex = VectorIndex(try await store.loadEmbeddings())
        var chat = ChatService(store: store, embedder: embedder, ollama: service)
        chat.roots = roots
        chat.scope = try await scope()
        let index = try await chat.scopedIndex(fullIndex)
        print("Wurzeln: \(roots.names) · Bereich: \(chat.scope.scope.title) (\(chat.scope.files.count) Dateien, \(chat.scope.folders.count) Ordner)")

        for conversation in questions {
            var history: [ChatMessage] = []
            var previous: [String] = []
            for question in conversation {
                let started = Date()
                let folderQuestion = FolderQuestion.analyze(question, previousQuestions: previous)
                let files = try await chat.retrieveSources(
                    question: folderQuestion.retrievalQuestion(for: question), previousQuestions: previous, index: index,
                    limit: folderQuestion.intent == .folders ? 4 : nil
                )
                let folderStart = Date()
                let retrieval = try await chat.retrieveFolders(for: folderQuestion, index: index)
                let lead = await chat.leadSources(paths: retrieval.leadFiles, excluding: files)
                let folders = retrieval.folders
                let sources = ChatPrompt.renumbered(lead + files) + folders
                print("\n=== \(question)")
                print("  Absicht: \(folderQuestion.intent) · Thema: „\(folderQuestion.topic)“ · Notfall: \(folderQuestion.isEmergency)"
                      + " · Ordnersuche \(String(format: "%.1f", Date().timeIntervalSince(folderStart))) s")
                for source in sources where !source.isFolder {
                    print("  [\(source.number)] \(source.fileName) · \(chat.roots.displayFolder(ofFile: source.path))")
                }
                for source in folders {
                    if let info = source.folder { print("  " + ChatPrompt.folderBlock(source, info, roots: chat.roots).replacingOccurrences(of: "\n", with: "\n      ")) }
                }
                var answer = ""
                if environment["MACCORTEX_NO_ANSWER"] == nil, !sources.isEmpty {
                    for try await chunk in chat.answer(model: model, question: question, sources: sources, history: history,
                                                       think: false, numCtx: 16_384, keepAlive: "5m") {
                        answer += chunk.content
                    }
                    print("--- Antwort (\(String(format: "%.1f", Date().timeIntervalSince(started))) s):\n\(answer)")
                }
                history += [ChatMessage(role: .user, content: question), ChatMessage(role: .assistant, content: answer)]
                previous.append(question)
            }
        }
    }
}
