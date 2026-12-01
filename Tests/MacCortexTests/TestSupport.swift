import AppKit
import Foundation
@testable import MacCortex

/// Erzeugt Testdateien zur Laufzeit in einem temporären Ordner – keine Binär-Fixtures im Repo.
struct TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "MacCortexTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    @discardableResult
    func write(_ text: String, to name: String) throws -> URL {
        let file = url.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file
    }

    /// ZIP über `/usr/bin/zip`; Namen in `stored` werden unkomprimiert abgelegt.
    func makeZip(named name: String, files: [String: String], stored: Set<String> = []) throws -> URL {
        let source = url.appending(path: "zip-src-\(UUID().uuidString)", directoryHint: .isDirectory)
        for (path, content) in files {
            let file = source.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: file)
        }
        let archive = url.appending(path: name)
        let deflated = files.keys.filter { !stored.contains($0) }.sorted()
        if !deflated.isEmpty { try run("/usr/bin/zip", ["-q", "-X", archive.path] + deflated, in: source) }
        if !stored.isEmpty { try run("/usr/bin/zip", ["-q", "-X", "-0", archive.path] + stored.sorted(), in: source) }
        return archive
    }

    /// Wandelt Text per `textutil` in docx/doc/odt/rtf um.
    func makeDocument(_ text: String, format: String, named name: String) throws -> URL {
        let source = try write(text, to: "src-\(UUID().uuidString).txt")
        let output = url.appending(path: name)
        try run("/usr/bin/textutil", ["-convert", format, source.path, "-output", output.path], in: url)
        return output
    }

    /// PDF mit echter Textebene, eine Seite pro Eintrag.
    func makePDF(pages: [String], named name: String) throws -> URL {
        let output = url.appending(path: name)
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(output as CFURL, mediaBox: &box, nil) else { throw ExtractionError.unsupported }
        for page in pages {
            context.beginPDFPage(nil)
            let attributed = NSAttributedString(string: page, attributes: [.font: NSFont.systemFont(ofSize: 12)])
            let frameSetter = CTFramesetterCreateWithAttributedString(attributed)
            let path = CGPath(rect: box.insetBy(dx: 50, dy: 50), transform: nil)
            let frame = CTFramesetterCreateFrame(frameSetter, CFRange(location: 0, length: 0), path, nil)
            CTFrameDraw(frame, context)
            context.endPDFPage()
        }
        context.closePDF()
        return output
    }

    private func run(_ executable: String, _ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ExtractionError.unreadable("\(executable) exit \(process.terminationStatus)")
        }
    }
}

extension ExtractedDocument {
    var allText: String {
        sections.map { section in
            switch section {
            case .prose(_, let text): text
            case .slide(_, let title, let body, let notes): [title, body, notes].compactMap { $0 }.joined(separator: "\n")
            case .table(_, let rows): rows.map { $0.joined(separator: " | ") }.joined(separator: "\n")
            }
        }.joined(separator: "\n")
    }
}
