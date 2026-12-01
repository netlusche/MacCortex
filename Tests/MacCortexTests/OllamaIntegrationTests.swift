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
