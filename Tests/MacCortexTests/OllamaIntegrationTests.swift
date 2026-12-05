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

    /// Suchqualität mit bge-m3: erwartetes Dokument auf Platz 1, Unsinn ohne Treffer.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MACCORTEX_REPORT_FOLDER"] != nil))
    func searchQualityWithBGEM3() async throws {
        let folder = URL(fileURLWithPath: (ProcessInfo.processInfo.environment["MACCORTEX_REPORT_FOLDER"]! as NSString).expandingTildeInPath)
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        let embedder = OllamaEmbedder(service: service, modelName: "bge-m3", keepAlive: "1m")
        _ = try await IndexingPipeline(store: store, gate: PauseGate()).run(
            configuration: ScanConfiguration(roots: [folder], excludedFolderNames: ScanConfiguration.defaultExcludedFolderNames,
                                             maxFileSize: ScanConfiguration.defaultMaxFileSize),
            embedder: embedder
        ) { _ in }
        let index = VectorIndex(try await store.loadEmbeddings())

        var unfiltered = SearchService(store: store, embedder: embedder)
        unfiltered.minimumScore = -1
        unfiltered.relativeWindow = 2
        let standard = SearchService(store: store, embedder: embedder)

        let cases: [(String, String)] = [
            ("Burg in Bielefeld", "Sparrenburg"),
            ("Bevölkerung Deutschland um 1800", "Germany_Population"),
            ("Grundsätze des Qualitätsmanagements", "ISO_principles"),
            ("Inselstaat im Indischen Ozean", "Mauritius"),
            ("Unterschied zwischen OKR und KPI", "my_notes"),
            ("Wie viele IT-Migrationen laufen nach Plan?", "transformationsstudie"),
            ("Schulung der Key User und Hypercare", "Project Methodology"),
            ("Lessons Learned Office 365 Einführung", "O365"),
            // Exakte Begriffe – hier hilft die Stichwortsuche
            ("ISO 9004", "ISO_principles"),
            ("1850", "Germany_Population"),
            ("Hypercare", "Project Methodology"),
            ("O365 Lessons Learned", "O365")
        ]
        for (query, expected) in cases {
            let results = try await unfiltered.search(query, in: index)
            let top = results.prefix(3).map { "\($0.fileName) \(String(format: "%.2f", $0.score))" }
            print("„\(query)“ → \(top.joined(separator: " | "))")
            // Semantische Suche: erwartetes Dokument unter den ersten drei; mit Standardfilter weiterhin sichtbar.
            #expect(results.prefix(3).contains { $0.fileName.localizedCaseInsensitiveContains(expected) }, "\(query)")
            let filtered = try await standard.search(query, in: index)
            #expect(filtered.contains { $0.fileName.localizedCaseInsensitiveContains(expected) }, "gefiltert: \(query)")
        }

        for nonsense in ["Rezept für glutenfreie Pfannkuchen", "Formel-1-Weltmeister 1998", "xq zzv plorb"] {
            let results = try await unfiltered.search(nonsense, in: index)
            let filtered = try await standard.search(nonsense, in: index)
            print("Unsinn „\(nonsense)“ → bester Score \(String(format: "%.2f", results.first?.score ?? 0)) · nach Filter \(filtered.count) Treffer")
        }
        #expect(try await standard.search("Rezept für glutenfreie Pfannkuchen", in: index).isEmpty)
    }

    /// RAG-Chat Ende-zu-Ende: Antwort mit Fakt und Quellenverweis; ohne Quellen keine Modell-Anfrage.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MACCORTEX_REPORT_FOLDER"] != nil))
    func answersFromDocumentsWithCitations() async throws {
        let folder = URL(fileURLWithPath: (ProcessInfo.processInfo.environment["MACCORTEX_REPORT_FOLDER"]! as NSString).expandingTildeInPath)
        let model = ProcessInfo.processInfo.environment["MACCORTEX_CHAT_MODEL"] ?? "gemma4-64k"
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        let embedder = OllamaEmbedder(service: service, modelName: "bge-m3", keepAlive: "1m")
        _ = try await IndexingPipeline(store: store, gate: PauseGate()).run(
            configuration: ScanConfiguration(roots: [folder], excludedFolderNames: ScanConfiguration.defaultExcludedFolderNames,
                                             maxFileSize: ScanConfiguration.defaultMaxFileSize),
            embedder: embedder
        ) { _ in }
        let index = VectorIndex(try await store.loadEmbeddings())
        let chat = ChatService(store: store, embedder: embedder, ollama: service)

        let question = "Wie hoch war die Bevölkerung in Deutschland im Jahr 1800?"
        let sources = try await chat.retrieveSources(question: question, previousQuestions: [], index: index).sources
        #expect(!sources.isEmpty)
        print("Quellen: \(sources.map(\.label))")

        let started = Date()
        var answer = ""
        for try await chunk in chat.answer(model: model, question: question, sources: sources, history: [],
                                           think: false, numCtx: nil, keepAlive: "2m") {
            answer += chunk.content
        }
        print("Antwort (\(String(format: "%.1f", Date().timeIntervalSince(started))) s): \(answer)")
        #expect(answer.contains("23"))
        #expect(!ChatPrompt.citedNumbers(in: answer).isEmpty)

        let offTopic = try await chat.retrieveSources(question: "Rezept für glutenfreie Pfannkuchen", previousQuestions: [], index: index).sources
        #expect(offTopic.isEmpty)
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
