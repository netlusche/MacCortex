import Foundation

// MARK: - Modelle (/api/tags)

/// Ein lokal installiertes Ollama-Modell, wie es `/api/tags` liefert.
struct OllamaModel: Decodable, Sendable, Identifiable, Hashable {
    let name: String
    let size: Int64?
    let details: Details?
    /// Ab neueren Ollama-Versionen vorhanden, z. B. `["completion", "tools", "thinking"]` oder `["embedding"]`.
    let capabilities: [String]?

    var id: String { name }

    struct Details: Decodable, Sendable, Hashable {
        let family: String?
        let families: [String]?
        let parameterSize: String?
        let quantizationLevel: String?

        enum CodingKeys: String, CodingKey {
            case family, families
            case parameterSize = "parameter_size"
            case quantizationLevel = "quantization_level"
        }
    }

    /// Name ohne das Standard-Tag `:latest`.
    var displayName: String { Self.normalizedName(name) }

    var isEmbeddingModel: Bool {
        if let capabilities { return capabilities.contains("embedding") }
        // Fallback für ältere Ollama-Versionen ohne `capabilities`.
        let lowered = name.lowercased()
        let family = (details?.family ?? "").lowercased()
        return lowered.contains("embed") || lowered.hasPrefix("bge") || family.contains("bert")
    }

    var isChatModel: Bool {
        if let capabilities { return capabilities.contains("completion") }
        return !isEmbeddingModel
    }

    var supportsThinking: Bool { capabilities?.contains("thinking") ?? false }

    /// Vergleicht Modellnamen tolerant gegenüber dem Suffix `:latest`.
    static func normalizedName(_ name: String) -> String {
        name.hasSuffix(":latest") ? String(name.dropLast(":latest".count)) : name
    }

    func matches(_ other: String) -> Bool {
        Self.normalizedName(name) == Self.normalizedName(other)
    }
}

struct OllamaTagsResponse: Decodable, Sendable {
    let models: [OllamaModel]
}

struct OllamaVersionResponse: Decodable, Sendable {
    let version: String
}

/// Ausschnitt aus `/api/show`.
struct OllamaShowResponse: Decodable, Sendable {
    let parameters: String?

    /// `num_ctx` aus den Modell-Parametern (Modelfile), falls gesetzt.
    var contextLength: Int? {
        guard let parameters else { return nil }
        for line in parameters.split(separator: "\n") {
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.count >= 2, parts[0] == "num_ctx", let value = Int(parts[1]) { return value }
        }
        return nil
    }
}

// MARK: - Embeddings

/// Request für `/api/embed` (Batch-fähig).
struct OllamaEmbedRequest: Encodable, Sendable {
    let model: String
    let input: [String]
    let keepAlive: String?
    let truncate: Bool

    enum CodingKeys: String, CodingKey {
        case model, input, truncate
        case keepAlive = "keep_alive"
    }
}

struct OllamaEmbedResponse: Decodable, Sendable {
    let embeddings: [[Float]]
}

/// Request für das ältere Einzel-Endpoint `/api/embeddings`.
struct OllamaLegacyEmbeddingRequest: Encodable, Sendable {
    let model: String
    let prompt: String
    let keepAlive: String?

    enum CodingKeys: String, CodingKey {
        case model, prompt
        case keepAlive = "keep_alive"
    }
}

struct OllamaLegacyEmbeddingResponse: Decodable, Sendable {
    let embedding: [Float]
}

// MARK: - Chat

struct ChatMessage: Codable, Sendable, Hashable {
    enum Role: String, Codable, Sendable {
        case system, user, assistant
    }

    let role: Role
    let content: String
}

struct OllamaChatRequest: Encodable, Sendable {
    let model: String
    let messages: [ChatMessage]
    let stream: Bool
    /// `nil` wird nicht gesendet – nur Modelle mit Fähigkeit `thinking` bekommen den Parameter.
    let think: Bool?
    let options: Options?
    let keepAlive: String?
    /// Feste Form der Antwort (JSON-Schema). `nil` wird nicht gesendet.
    var format: JSONValue? = nil

    struct Options: Encodable, Sendable {
        let numCtx: Int?
        let temperature: Double?

        enum CodingKeys: String, CodingKey {
            case numCtx = "num_ctx"
            case temperature
        }
    }

    enum CodingKeys: String, CodingKey {
        case model, messages, stream, think, options, format
        case keepAlive = "keep_alive"
    }
}

/// Beliebiger JSON-Wert – z. B. ein JSON-Schema für `format`.
indirect enum JSONValue: Encodable, Sendable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

/// Eine Zeile aus dem NDJSON-Stream von `/api/chat`.
struct OllamaChatChunk: Decodable, Sendable {
    let message: Message?
    let done: Bool
    let doneReason: String?
    let error: String?

    struct Message: Decodable, Sendable {
        let role: String?
        let content: String?
        let thinking: String?
    }

    enum CodingKeys: String, CodingKey {
        case message, done, error
        case doneReason = "done_reason"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message = try container.decodeIfPresent(Message.self, forKey: .message)
        done = try container.decodeIfPresent(Bool.self, forKey: .done) ?? false
        doneReason = try container.decodeIfPresent(String.self, forKey: .doneReason)
        error = try container.decodeIfPresent(String.self, forKey: .error)
    }

    var content: String { message?.content ?? "" }

    /// Parst eine Stream-Zeile. Leere Zeilen ergeben `nil`, Fehlerzeilen werfen `OllamaError.server`.
    static func parse(line: String) throws -> OllamaChatChunk? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let data = trimmed.data(using: .utf8) else { throw OllamaError.invalidResponse }
        let chunk: OllamaChatChunk
        do {
            chunk = try JSONDecoder().decode(OllamaChatChunk.self, from: data)
        } catch {
            throw OllamaError.invalidResponse
        }
        if let message = chunk.error { throw OllamaError.server(message) }
        return chunk
    }
}

// MARK: - Fehler

struct OllamaErrorResponse: Decodable, Sendable {
    let error: String
}

enum OllamaError: LocalizedError, Equatable, Sendable {
    case notReachable
    case modelNotFound(String)
    case endpointNotFound
    case http(status: Int, message: String)
    case server(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .notReachable:
            String(localized: "Ollama is not reachable.")
        case .modelNotFound(let model):
            String(localized: "The model “\(model)” is not installed in Ollama.")
        case .endpointNotFound:
            String(localized: "This Ollama version doesn’t support the endpoint.")
        case .http(let status, let message):
            String(localized: "Ollama reports error \(status): \(message)")
        case .server(let message):
            String(localized: "Ollama reports: \(message)")
        case .invalidResponse:
            String(localized: "Ollama returned an unexpected response.")
        }
    }

    /// Leitet aus HTTP-Status und Body einen passenden Fehler ab.
    static func from(status: Int, body: Data, model: String? = nil) -> OllamaError {
        let message = (try? JSONDecoder().decode(OllamaErrorResponse.self, from: body))?.error
            ?? String(decoding: body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)

        if status == 404 {
            let lowered = message.lowercased()
            if lowered.contains("model") && lowered.contains("not found") {
                return .modelNotFound(model ?? message)
            }
            if lowered.contains("page not found") || lowered.isEmpty {
                return .endpointNotFound
            }
        }
        return .http(status: status, message: message.isEmpty ? "–" : message)
    }
}
