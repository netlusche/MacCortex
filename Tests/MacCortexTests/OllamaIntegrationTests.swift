import Foundation
import Testing
@testable import MacCortex

/// Läuft nur gegen eine echte lokale Ollama-Instanz:
///   MACCORTEX_INTEGRATION=1 swift test --filter Integration
@Suite("Ollama Integration", .enabled(if: ProcessInfo.processInfo.environment["MACCORTEX_INTEGRATION"] == "1"))
struct OllamaIntegrationTests {
    let service = OllamaService()

    @Test func versionAndModels() async throws {
        let version = try await service.version()
        #expect(!version.isEmpty)
        let models = try await service.listModels()
        #expect(models.contains { $0.isEmbeddingModel })
        #expect(models.contains { $0.isChatModel })
    }

    @Test func embedsBatchWithBGEM3() async throws {
        let vectors = try await service.embed(["Die Sparrenburg in Bielefeld", "Scrum Cheat Sheet"], model: "bge-m3")
        #expect(vectors.count == 2)
        #expect(vectors.allSatisfy { $0.count == 1024 })
    }

    @Test func unknownModelIsReported() async {
        await #expect(throws: OllamaError.modelNotFound("gibt-es-nicht")) {
            _ = try await service.embed(["x"], model: "gibt-es-nicht")
        }
    }

    /// Ende-zu-Ende: echter Ordner + bge-m3, temporäre Datenbank.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MACCORTEX_REPORT_FOLDER"] != nil))
    func indexesRealFolderWithBGEM3() async throws {
        let folder = URL(fileURLWithPath: (ProcessInfo.processInfo.environment["MACCORTEX_REPORT_FOLDER"]! as NSString).expandingTildeInPath)
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        let pipeline = IndexingPipeline(store: store, gate: PauseGate())
        let configuration = ScanConfiguration(
            roots: [folder],
            excludedFolderNames: ScanConfiguration.defaultExcludedFolderNames,
            maxFileSize: ScanConfiguration.defaultMaxFileSize
        )
        let embedder = OllamaEmbedder(service: service, modelName: "bge-m3", keepAlive: "1m")

        let first = try await pipeline.run(configuration: configuration, embedder: embedder) { _ in }
        let stats = try await store.stats()
        print("Erster Sync: \(first) · \(stats.chunkCount) Chunks · \(stats.databaseBytes / 1024) KB")
        #expect(first.added > 10)
        #expect(stats.chunkCount > 0)

        let second = try await pipeline.run(configuration: configuration, embedder: embedder) { _ in }
        print("Zweiter Sync: \(second)")
        #expect(second.added == 0 && second.updated == 0)
    }

    @Test func streamsChatAnswer() async throws {
        let model = ProcessInfo.processInfo.environment["MACCORTEX_CHAT_MODEL"] ?? "gemma4:26b"
        var text = ""
        var finished = false
        for try await chunk in service.chatStream(
            model: model,
            messages: [ChatMessage(role: .user, content: "Antworte nur mit dem Wort: Bereit")],
            think: false,
            keepAlive: "1m"
        ) {
            text += chunk.content
            finished = chunk.done
        }
        #expect(finished)
        #expect(text.localizedCaseInsensitiveContains("bereit"))
    }
}
