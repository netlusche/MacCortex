import AppKit
import Foundation
import ImageIO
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
    func makeZip(
        named name: String, files: [String: String], binary: [String: Data] = [:], stored: Set<String> = []
    ) throws -> URL {
        let source = url.appending(path: "zip-src-\(UUID().uuidString)", directoryHint: .isDirectory)
        let contents = files.mapValues { Data($0.utf8) }.merging(binary) { _, new in new }
        for (path, content) in contents {
            let file = source.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: file)
        }
        let archive = url.appending(path: name)
        let deflated = contents.keys.filter { !stored.contains($0) }.sorted()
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

    /// PDF, dessen Seiten entweder echten Text (`.text`) oder nur ein **Bild** des Textes (`.scan`) enthalten –
    /// letztere haben keine Textebene, wie ein eingescanntes Dokument.
    enum PDFPageContent { case text(String), scan(String) }

    func makePDF(contents: [PDFPageContent], named name: String) throws -> URL {
        let output = url.appending(path: name)
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(output as CFURL, mediaBox: &box, nil) else { throw ExtractionError.unsupported }
        for content in contents {
            context.beginPDFPage(nil)
            switch content {
            case .text(let text):
                Self.draw(text, in: context, rect: box.insetBy(dx: 50, dy: 50), fontSize: 14)
            case .scan(let text):
                if let image = Self.textImage(text, size: CGSize(width: 1_654, height: 2_339)) {
                    context.draw(image, in: box)
                }
            }
            context.endPDFPage()
        }
        context.closePDF()
        return output
    }

    /// PNG mit Text (schwarz auf weiß) – leerer Text ergibt ein weißes Bild.
    static func textPNG(_ text: String, size: CGSize = CGSize(width: 1600, height: 900)) -> Data {
        let image = textImage(text, size: size)!
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    @discardableResult
    func writePNG(_ text: String, to name: String, size: CGSize = CGSize(width: 1600, height: 900)) throws -> URL {
        let file = url.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.textPNG(text, size: size).write(to: file)
        return file
    }

    /// Text als Rastergrafik (≈ 200 dpi A4) – Grundlage für „gescannte“ Testseiten.
    private static func textImage(_ text: String, size: CGSize) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let inset = min(140, min(size.width, size.height) / 10)
        draw(text, in: context, rect: CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset), fontSize: 44)
        return context.makeImage()
    }

    private static func draw(_ text: String, in context: CGContext, rect: CGRect, fontSize: CGFloat) {
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let attributed = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: CGColor(gray: 0, alpha: 1)
        ])
        let frameSetter = CTFramesetterCreateWithAttributedString(attributed)
        let frame = CTFramesetterCreateFrame(frameSetter, CFRange(location: 0, length: 0), CGPath(rect: rect, transform: nil), nil)
        CTFrameDraw(frame, context)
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

/// Eigene Einstellungen für einen Test – mit festem Namen, vorher und nachher geleert.
///
/// macOS lässt nach `removePersistentDomain` eine leere Datei in `~/Library/Preferences` zurück. Mit einem
/// festen Namen je Test bleibt es bei einer solchen Datei, statt bei jedem Lauf eine neue anzulegen.
/// Tests, die denselben Namen nutzen, dürfen nicht gleichzeitig laufen – also je Test einen eigenen Namen.
struct TestDefaults {
    let suite: String
    let defaults: UserDefaults

    init(_ name: String) {
        suite = "MacCortexTests.\(name)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    func remove() {
        defaults.removePersistentDomain(forName: suite)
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
