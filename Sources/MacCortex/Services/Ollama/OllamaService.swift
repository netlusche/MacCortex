import Foundation

/// Zustandsloser HTTP-Client für die lokale Ollama-Instanz.
struct OllamaService: Sendable {
    static let defaultBaseURL = URL(string: "http://localhost:11434")!

    let baseURL: URL
    private let session: URLSession

    init(baseURL: URL = OllamaService.defaultBaseURL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    // MARK: Health & Modelle

    /// Liefert die Ollama-Version; wirft `.notReachable`, wenn der Server nicht antwortet.
    func version(timeout: TimeInterval = 2) async throws -> String {
        let request = makeRequest(path: "api/version", method: "GET", timeout: timeout)
        let data = try await send(request)
        return try decode(OllamaVersionResponse.self, from: data).version
    }

    func isReachable() async -> Bool {
        (try? await version()) != nil
    }

    func listModels() async throws -> [OllamaModel] {
        let request = makeRequest(path: "api/tags", method: "GET", timeout: 5)
        let data = try await send(request)
        return try decode(OllamaTagsResponse.self, from: data).models
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    /// Im Modell hinterlegte Kontextlänge (`num_ctx`), `nil` wenn das Modell keine festlegt.
    func contextLength(of model: String) async throws -> Int? {
        struct Body: Encodable { let model: String }
        let request = try makeRequest(path: "api/show", method: "POST", body: Body(model: model), timeout: 10)
        let data = try await send(request, model: model)
        return try decode(OllamaShowResponse.self, from: data).contextLength
    }

    // MARK: Embeddings

    /// Erzeugt Embeddings für mehrere Texte in einem Aufruf.
    /// Nutzt `/api/embed`; bei älteren Ollama-Versionen Fallback auf `/api/embeddings` (einzeln).
    func embed(_ texts: [String], model: String, keepAlive: String? = "10m") async throws -> [[Float]] {
        guard !texts.isEmpty else { return [] }

        let body = OllamaEmbedRequest(model: model, input: texts, keepAlive: keepAlive, truncate: true)
        let request = try makeRequest(path: "api/embed", method: "POST", body: body, timeout: 600)

        do {
            let data = try await send(request, model: model)
            let embeddings = try decode(OllamaEmbedResponse.self, from: data).embeddings
            guard embeddings.count == texts.count else { throw OllamaError.invalidResponse }
            return embeddings
        } catch OllamaError.endpointNotFound {
            var result: [[Float]] = []
            result.reserveCapacity(texts.count)
            for text in texts {
                try Task.checkCancellation()
                result.append(try await legacyEmbedding(text, model: model, keepAlive: keepAlive))
            }
            return result
        }
    }

    private func legacyEmbedding(_ text: String, model: String, keepAlive: String?) async throws -> [Float] {
        let body = OllamaLegacyEmbeddingRequest(model: model, prompt: text, keepAlive: keepAlive)
        let request = try makeRequest(path: "api/embeddings", method: "POST", body: body, timeout: 600)
        let data = try await send(request, model: model)
        return try decode(OllamaLegacyEmbeddingResponse.self, from: data).embedding
    }

    // MARK: Chat (Streaming)

    /// Streamt die Antwort von `/api/chat` als einzelne Chunks.
    /// Abbruch des konsumierenden Tasks beendet auch die HTTP-Verbindung.
    func chatStream(
        model: String,
        messages: [ChatMessage],
        think: Bool? = nil,
        numCtx: Int? = nil,
        temperature: Double? = nil,
        keepAlive: String? = nil,
        format: JSONValue? = nil
    ) -> AsyncThrowingStream<OllamaChatChunk, Error> {
        let options: OllamaChatRequest.Options? = (numCtx == nil && temperature == nil)
            ? nil
            : .init(numCtx: numCtx, temperature: temperature)
        let body = OllamaChatRequest(
            model: model,
            messages: messages,
            stream: true,
            think: think,
            options: options,
            keepAlive: keepAlive,
            format: format
        )

        let request: URLRequest
        do {
            request = try makeRequest(path: "api/chat", method: "POST", body: body, timeout: 600)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }

        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw OllamaError.invalidResponse }

                    guard (200..<300).contains(http.statusCode) else {
                        var errorBody = Data()
                        for try await byte in bytes {
                            errorBody.append(byte)
                            if errorBody.count > 64_000 { break }
                        }
                        throw OllamaError.from(status: http.statusCode, body: errorBody, model: model)
                    }

                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard let chunk = try OllamaChatChunk.parse(line: line) else { continue }
                        continuation.yield(chunk)
                        if chunk.done { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Self.mapTransportError(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Hilfsfunktionen

    private func makeRequest(path: String, method: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func makeRequest(path: String, method: String, body: some Encodable, timeout: TimeInterval) throws -> URLRequest {
        var request = makeRequest(path: path, method: method, timeout: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    private func send(_ request: URLRequest, model: String? = nil) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Self.mapTransportError(error)
        }
        guard let http = response as? HTTPURLResponse else { throw OllamaError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw OllamaError.from(status: http.statusCode, body: data, model: model)
        }
        return data
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw OllamaError.invalidResponse
        }
    }

    static func mapTransportError(_ error: Error) -> Error {
        guard let urlError = error as? URLError else { return error }
        switch urlError.code {
        case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost,
             .timedOut, .notConnectedToInternet, .dnsLookupFailed:
            return OllamaError.notReachable
        case .cancelled:
            return CancellationError()
        default:
            return error
        }
    }
}
