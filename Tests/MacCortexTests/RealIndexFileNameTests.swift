import Foundation
import Testing
@testable import MacCortex

/// Messlauf „Suche über Dateinamen“ am echten Index – nur lokal, gegen eine **Kopie** des Index, mit Ollama (bge-m3):
///   MACCORTEX_REAL_INDEX=/pfad/zur/kopie/index.sqlite MACCORTEX_FILENAMES=1 swift test -c release --filter RealIndexFileName
/// Liest die Ordner aus MACCORTEX_FILENAME_ROOTS („|“-getrennt, sonst ~/Documents) und trägt die Dateien,
/// die nur über ihren Namen auffindbar sind, in die Kopie ein. Optional: MACCORTEX_FILENAME_QUERIES („|“-getrennt).
/// Optional: MACCORTEX_FILENAME_CHAT („|“-getrennte Chatfragen) – zeigt, aus welchen Quellen der Chat antworten würde.
/// Gibt die ersten Treffer je Suche aus – zum Abstimmen von `FileNameMatch`, prüft nichts Hartes.
@Suite(
    "RealIndexFileName",
    .enabled(if: ProcessInfo.processInfo.environment["MACCORTEX_REAL_INDEX"] != nil
        && ProcessInfo.processInfo.environment["MACCORTEX_FILENAMES"] == "1")
)
struct RealIndexFileNameTests {
    private let environment = ProcessInfo.processInfo.environment

    private var queries: [String] {
        environment["MACCORTEX_FILENAME_QUERIES"]?.split(separator: "|").map(String.init) ?? [
            "PSM II Cheat Sheet", "PSM II Cheat Sheat", "Scrum Cheat Sheet", "Scrum Guide", "Rechnung",
            "Rechnung Telekom", "Versicherung", "Kanban Grundlagen", "Lebenslauf", "Steuer 2024",
        ]
    }

    private var roots: [URL] {
        let list = environment["MACCORTEX_FILENAME_ROOTS"] ?? (NSHomeDirectory() + "/Documents")
        return list.split(separator: "|").map { URL(fileURLWithPath: String($0)) }
    }

    @Test func measuresFileNameSearch() async throws {
        let store = try IndexStore(url: URL(fileURLWithPath: environment["MACCORTEX_REAL_INDEX"]!))
        let scan = try FileScanner().scan(ScanConfiguration(
            roots: roots, excludedFolderNames: ScanConfiguration.defaultExcludedFolderNames,
            maxFileSize: ScanConfiguration.defaultMaxFileSize
        ))
        let libraries = try await store.mediaLibraries().map(\.rootPath)
        let others = scan.otherFiles.filter { !NameOnlyFiles.isInLibrary($0.path, libraryRoots: libraries) }
        try await store.saveNameOnly(others, indexedAt: Date().timeIntervalSince1970)
        print("Weitere Dateien über den Namen: \(others.count)")

        let embedder = OllamaEmbedder(service: OllamaService(), modelName: "bge-m3", keepAlive: "5m")
        let index = VectorIndex(try await store.loadEmbeddings())
        let service = SearchService(store: store, embedder: embedder)
        for query in queries {
            let started = Date()
            let results = try await service.search(query, in: index)
            print("\n=== „\(query)“ – \(String(format: "%.2f", Date().timeIntervalSince(started))) s")
            for result in results.prefix(10) {
                var marks = result.isNameMatch ? "📌" : "  "
                marks += result.unsearchedContent != nil ? " ⓝ" : "  "
                let copies = result.otherLocations.isEmpty ? "" : " (+\(result.otherLocations.count) Orte)"
                print(String(format: "  %@ %.2f  %@%@", marks, result.score, result.fileName, copies))
            }
        }

        let chat = ChatService(store: store, embedder: embedder, ollama: OllamaService())
        for question in environment["MACCORTEX_FILENAME_CHAT"]?.split(separator: "|").map(String.init) ?? [] {
            let retrieval = try await chat.retrieveSources(question: question, previousQuestions: [], index: index)
            print("\n=== Chat-Quellen für „\(question)“")
            for source in retrieval.sources {
                print(String(format: "  [%d] %.2f  %@ %@", source.number, source.score,
                             (source.path as NSString).lastPathComponent, source.location ?? ""))
            }
        }
    }
}
