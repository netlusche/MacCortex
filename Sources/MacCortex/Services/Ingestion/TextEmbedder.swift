import Foundation

/// Abstraktion für Embeddings – in der App Ollama, in Tests ein Fake.
protocol TextEmbedder: Sendable {
    var modelName: String { get }
    func embed(_ texts: [String]) async throws -> [[Float]]
}

struct OllamaEmbedder: TextEmbedder {
    let service: OllamaService
    let modelName: String
    /// Hält das Embedding-Modell nur kurz im Speicher (statt globaler 24 h).
    var keepAlive = "10m"

    func embed(_ texts: [String]) async throws -> [[Float]] {
        try await service.embed(texts, model: modelName, keepAlive: keepAlive)
    }
}
