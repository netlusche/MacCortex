import Foundation
import Testing
@testable import MacCortex

/// Messlauf „Ähnliche Dokumente“ am echten Index – nur lokal, gegen eine **Kopie** des Index (ohne Ollama):
///   MACCORTEX_REAL_INDEX=/pfad/zur/kopie/index.sqlite MACCORTEX_SIMILAR=1 swift test -c release --filter RealIndexSimilar
/// Optional: MACCORTEX_SIMILAR_FILES (Teile von Dateinamen, durch „|“ getrennt). Gibt die Rangfolge aus – zum
/// Kalibrieren der Schwelle (`SimilarDocumentFinder.minimumScore`), prüft nichts Hartes.
@Suite(
    "RealIndexSimilar",
    .enabled(if: ProcessInfo.processInfo.environment["MACCORTEX_REAL_INDEX"] != nil
        && ProcessInfo.processInfo.environment["MACCORTEX_SIMILAR"] == "1")
)
struct RealIndexSimilarTests {
    private let environment = ProcessInfo.processInfo.environment

    private var samples: [String] {
        environment["MACCORTEX_SIMILAR_FILES"]?.split(separator: "|").map(String.init) ?? [
            "03-kanban-grundlagen.md", "2020-Scrum-Guide-US.pdf", "Schadennummer 90000189526.pdf",
            "Einkommenssteuererklärung 2025.pdf", "IKEA Küche - Rechnung 1605462031_1", "190516_FT_eBook_STEUER_Final.pdf",
            "Produktinformationsblatt.pdf",
        ]
    }

    @Test func measuresSimilarDocuments() async throws {
        let store = try IndexStore(url: URL(fileURLWithPath: environment["MACCORTEX_REAL_INDEX"]!))
        let index = VectorIndex(try await store.loadEmbeddings())
        let files = try await store.allFiles().keys.sorted()
        for sample in samples {
            guard let source = files.first(where: { $0.contains(sample) }) else {
                print("FEHLT: \(sample)")
                continue
            }
            var open = SimilarDocumentFinder(store: store)
            open.minimumScore = 0
            open.relativeWindow = 1
            open.maxDocuments = 14
            let started = Date()
            let all = try await open.find(similarTo: source, full: index, in: index)
            let duration = Date().timeIntervalSince(started)
            let shown = try await SimilarDocumentFinder(store: store).find(similarTo: source, full: index, in: index)
            print("\n=== \((source as NSString).lastPathComponent) – \(String(format: "%.2f", duration)) s, \(shown.count) gezeigt")
            for result in all {
                let mark = shown.contains { $0.path == result.path } ? "✓" : " "
                print(String(format: "  %@ %.3f  %@", mark, result.score, result.fileName))
            }
        }
    }
}
