import Foundation
import Testing
@testable import MacCortex

/// Erzeugt einen Markdown-Report für einen echten Ordner (nur lokal, nicht im Repo):
///   MACCORTEX_REPORT_FOLDER=~/_TestOrdner_MacCortex swift test --filter ExtractionReport
/// Ergebnis: build/extraction-report.md
@Suite("ExtractionReport", .enabled(if: ProcessInfo.processInfo.environment["MACCORTEX_REPORT_FOLDER"] != nil))
struct ExtractionReportTests {
    @Test func writeReport() throws {
        let folderPath = (ProcessInfo.processInfo.environment["MACCORTEX_REPORT_FOLDER"]! as NSString).expandingTildeInPath
        let folder = URL(fileURLWithPath: folderPath, isDirectory: true)
        let configuration = ScanConfiguration(
            roots: [folder],
            excludedFolderNames: ScanConfiguration.defaultExcludedFolderNames,
            maxFileSize: ScanConfiguration.defaultMaxFileSize
        )
        let scan = try FileScanner().scan(configuration)
        let extraction = DocumentExtraction()
        let chunker = Chunker()

        var summary = ["| Datei | Typ | Ergebnis | Weg | Abschn. | Zeichen | Chunks | Zeit |", "|---|---|---|---|---:|---:|---:|---:|"]
        var details: [String] = []

        func relative(_ url: URL) -> String {
            String(url.path.dropFirst(folder.resolvingSymlinksInPath().path.count + 1))
        }

        for file in scan.files {
            let name = relative(file.url)
            switch file.availability {
            case .cloudOnly:
                summary.append("| \(name) | \(file.kind.displayName) | ☁️ nur in der Cloud | – | – | – | – | – |")
                continue
            case .tooLarge:
                summary.append("| \(name) | \(file.kind.displayName) | ⚠️ zu groß (\(file.size / 1_048_576) MB) | – | – | – | – | – |")
                continue
            case .local:
                break
            }

            let start = Date()
            do {
                let document = try extraction.extract(file)
                let chunks = chunker.chunks(for: document)
                let seconds = String(format: "%.2f s", Date().timeIntervalSince(start))
                let result = document.isEmpty ? "⚪️ kein Text" : "✅"
                summary.append("| \(name) | \(file.kind.displayName) | \(result) | \(document.method) | \(document.sections.count) | \(document.characterCount) | \(chunks.count) | \(seconds) |")

                details.append("### \(name)\n")
                let sizes = chunks.map(\.text.count)
                if let minSize = sizes.min(), let maxSize = sizes.max() {
                    details.append("Chunk-Größen: \(minSize)–\(maxSize) Zeichen\n")
                }
                for (index, chunk) in chunks.prefix(3).enumerated() {
                    let preview = chunk.text.prefix(280).replacingOccurrences(of: "\n", with: " ⏎ ")
                    details.append("- **#\(index + 1) · \(chunk.location ?? "–")** (\(chunk.text.count) Z.): \(preview)\(chunk.text.count > 280 ? " …" : "")")
                }
                details.append("")
            } catch {
                summary.append("| \(name) | \(file.kind.displayName) | ❌ \(error.localizedDescription) | – | – | – | – | – |")
            }
        }

        // Dateien, die der Scanner bewusst nicht erfasst hat.
        var skipped: [String] = []
        let found = Set(scan.files.map(\.path))
        if let enumerator = FileManager.default.enumerator(at: folder.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in enumerator where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                if !found.contains(url.path), !found.contains(where: { url.path.hasPrefix($0 + "/") }) {
                    skipped.append("- \(relative(url))")
                }
            }
        }

        let report = """
            # Extraktions-Report

            Ordner: `\(folder.path)` · \(scan.files.count) Dokumente erkannt

            \(summary.joined(separator: "\n"))

            ## Nicht erfasst (Ausschlüsse, versteckt, nicht unterstützt)

            \(skipped.sorted().joined(separator: "\n"))

            ## Chunk-Vorschau (erste 3 je Datei)

            \(details.joined(separator: "\n"))
            """

        let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let output = packageRoot.appending(path: "build/extraction-report.md")
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try report.write(to: output, atomically: true, encoding: .utf8)
        print("Report: \(output.path)")
    }
}
