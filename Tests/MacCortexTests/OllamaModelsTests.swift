import Foundation
import Testing
@testable import MacCortex

@Suite("Ollama DTOs")
struct OllamaModelsTests {
    private let tagsJSON = """
    {"models":[
      {"name":"gemma4:26b","size":17987581215,"details":{"family":"gemma4","parameter_size":"25.8B","quantization_level":"Q4_K_M"},
       "capabilities":["completion","vision","tools","thinking"]},
      {"name":"bge-m3:latest","size":1200000000,"details":{"family":"bert"},"capabilities":["embedding"]},
      {"name":"nomic-embed-text:latest","details":{"family":"nomic-bert"},"capabilities":["embedding"]}
    ]}
    """

    @Test func decodesTagsAndClassifiesByCapabilities() throws {
        let models = try JSONDecoder().decode(OllamaTagsResponse.self, from: Data(tagsJSON.utf8)).models
        #expect(models.count == 3)

        let gemma = try #require(models.first { $0.name == "gemma4:26b" })
        #expect(gemma.isChatModel)
        #expect(!gemma.isEmbeddingModel)
        #expect(gemma.supportsThinking)
        #expect(gemma.details?.parameterSize == "25.8B")

        let bge = try #require(models.first { $0.name == "bge-m3:latest" })
        #expect(bge.isEmbeddingModel)
        #expect(!bge.isChatModel)
        #expect(bge.displayName == "bge-m3")
        #expect(bge.matches("bge-m3"))
    }

    @Test func fallsBackToHeuristicWithoutCapabilities() throws {
        let json = """
        {"models":[{"name":"llama3:8b","details":{"family":"llama"}},
                   {"name":"mxbai-embed-large:latest","details":{"family":"bert"}}]}
        """
        let models = try JSONDecoder().decode(OllamaTagsResponse.self, from: Data(json.utf8)).models
        #expect(models[0].isChatModel)
        #expect(models[1].isEmbeddingModel)
        #expect(!models[1].isChatModel)
    }

    @Test func chatRequestOmitsNilThink() throws {
        let request = OllamaChatRequest(
            model: "m", messages: [ChatMessage(role: .user, content: "Hallo")],
            stream: true, think: nil, options: .init(numCtx: 8192, temperature: nil), keepAlive: nil
        )
        let json = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        #expect(!json.contains("think"))
        #expect(json.contains("\"num_ctx\":8192"))
    }
}

@Suite("Ollama Chat-Stream")
struct OllamaChatChunkTests {
    @Test func parsesContentLine() throws {
        let chunk = try #require(try OllamaChatChunk.parse(
            line: #"{"model":"m","message":{"role":"assistant","content":"Hal"},"done":false}"#
        ))
        #expect(chunk.content == "Hal")
        #expect(!chunk.done)
    }

    @Test func parsesDoneLine() throws {
        let chunk = try #require(try OllamaChatChunk.parse(
            line: #"{"model":"m","message":{"role":"assistant","content":""},"done":true,"done_reason":"stop"}"#
        ))
        #expect(chunk.done)
        #expect(chunk.doneReason == "stop")
    }

    @Test func ignoresEmptyLines() throws {
        #expect(try OllamaChatChunk.parse(line: "   ") == nil)
    }

    @Test func throwsOnErrorLine() {
        #expect(throws: OllamaError.server("boom")) {
            try OllamaChatChunk.parse(line: #"{"error":"boom"}"#)
        }
    }
}

@Suite("Ollama Fehler")
struct OllamaErrorTests {
    @Test func mapsModelNotFound() {
        let body = Data(#"{"error":"model \"foo\" not found, try pulling it first"}"#.utf8)
        #expect(OllamaError.from(status: 404, body: body, model: "foo") == .modelNotFound("foo"))
    }

    @Test func mapsMissingEndpoint() {
        #expect(OllamaError.from(status: 404, body: Data("404 page not found".utf8)) == .endpointNotFound)
    }

    @Test func mapsOtherHTTPErrors() {
        let body = Data(#"{"error":"kaputt"}"#.utf8)
        #expect(OllamaError.from(status: 500, body: body) == .http(status: 500, message: "kaputt"))
    }
}
