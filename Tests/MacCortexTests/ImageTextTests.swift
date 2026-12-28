import Foundation
import Testing
@testable import MacCortex

/// Deterministischer Embedder ohne Ollama; zählt die eingebetteten Texte.
private actor ImageEmbedder: TextEmbedder {
    nonisolated let modelName = "fake-embed"
    private(set) var embeddedTexts = 0

    func embed(_ texts: [String]) async throws -> [[Float]] {
        embeddedTexts += texts.count
        return texts.map { text in (0..<4).map { Float(text.count + $0) } }
    }
}

@Suite("Text in Bildern")
struct ImageTextTests {
    private static let cheatSheet = "PSM Cheat Sheet\nSprint Review und Retrospektive\nProduct Owner verantwortet das Backlog"

    // MARK: Bilddateien

    @Test func recognizesTextInImageFiles() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let image = try dir.writePNG(Self.cheatSheet, to: "sheet.png")

        let document = try ImageExtractor().extract(from: image)
        let text = document.sections.map { section -> String in
            if case .prose(_, let text) = section { return text } else { return "" }
        }.joined()
        #expect(text.localizedCaseInsensitiveContains("Retrospektive"))
        #expect(text.localizedCaseInsensitiveContains("Product Owner"))
        #expect(document.method == "Vision-OCR")
    }

    @Test func imagesWithoutTextOrTooSmallGiveNothing() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        #expect(try ImageExtractor().extract(from: dir.writePNG("", to: "weiss.png")).isEmpty)
        #expect(try ImageExtractor().extract(from: dir.writePNG("Hallo Welt", to: "icon.png", size: CGSize(width: 80, height: 80))).isEmpty)
    }

    @Test func onlyMeaningfulTextCounts() {
        #expect(!TextRecognizer.isMeaningful("IMG_5649"))
        #expect(!TextRecognizer.isMeaningful("Herzlich Willkommen"))
        #expect(TextRecognizer.isMeaningful("Sprint Review und Retrospektive im Team"))
    }

    @Test func imagesFormTheirOwnTypeGroup() {
        #expect(DocumentKind(fileExtension: "HEIC") == .image)
        #expect(SearchKindGroup(path: "/x/Foto.JPG") == .images)
    }

    // MARK: PowerPoint

    private let relationships = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    private func deck(slideText: String) -> [String: String] {
        [
            "ppt/presentation.xml": """
                <p:presentation xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:r="\(relationships)">
                <p:sldIdLst><p:sldId id="256" r:id="rId2"/></p:sldIdLst></p:presentation>
                """,
            "ppt/_rels/presentation.xml.rels": """
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
                <Relationship Id="rId2" Type="\(relationships)/slide" Target="slides/slide1.xml"/></Relationships>
                """,
            "ppt/slides/slide1.xml": """
                <p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:cSld><p:spTree>
                <p:sp><p:nvSpPr><p:nvPr><p:ph idx="1"/></p:nvPr></p:nvSpPr><p:txBody><a:p><a:r><a:t>\(slideText)</a:t></a:r></a:p></p:txBody></p:sp>
                <p:pic><p:blipFill><a:blip r:embed="rId5" xmlns:r="\(relationships)"/></p:blipFill></p:pic>
                </p:spTree></p:cSld></p:sld>
                """,
            "ppt/slides/_rels/slide1.xml.rels": """
                <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
                <Relationship Id="rId5" Type="\(relationships)/image" Target="../media/image1.png"/></Relationships>
                """
        ]
    }

    private func body(of document: ExtractedDocument) -> String {
        guard case .slide(_, _, let body, _) = document.sections.first else { return "" }
        return body
    }

    @Test func recognizesTextOnPictureOnlySlides() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = try dir.makeZip(
            named: "bilder.pptx", files: deck(slideText: "Folie 1"),
            binary: ["ppt/media/image1.png": TemporaryDirectory.textPNG(Self.cheatSheet)]
        )

        let document = try PowerPointExtractor().extract(from: url)
        #expect(document.method == "PowerPoint-XML + OCR")
        #expect(body(of: document).hasPrefix("Folie 1\n"))
        #expect(body(of: document).localizedCaseInsensitiveContains("Retrospektive"))

        let withoutOCR = try PowerPointExtractor(recognizeText: false).extract(from: url)
        #expect(body(of: withoutOCR) == "Folie 1")
    }

    @Test func slidesWithOwnTextAreNotRecognized() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let text = "Eine Folie mit genug eigenem Text, der deutlich länger als fünfzig Zeichen ist."
        let url = try dir.makeZip(
            named: "text.pptx", files: deck(slideText: text),
            binary: ["ppt/media/image1.png": TemporaryDirectory.textPNG(Self.cheatSheet)]
        )
        let document = try PowerPointExtractor().extract(from: url)
        #expect(document.method == "PowerPoint-XML")
        #expect(body(of: document) == text)
    }

    // MARK: Abgleich

    private struct Fixture {
        let dir: TemporaryDirectory
        let docs: URL
        let store: IndexStore
        let pipeline: IndexingPipeline

        init() throws {
            dir = try TemporaryDirectory()
            docs = dir.url.appending(path: "Dokumente", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
            pipeline = IndexingPipeline(store: store, gate: PauseGate())
        }

        func run(_ embedder: TextEmbedder, images: Bool = true) async throws -> SyncSummary {
            let configuration = ScanConfiguration(
                roots: [docs], excludedFolderNames: [], maxFileSize: 10_000_000, recognizeImageText: images
            )
            return try await pipeline.run(configuration: configuration, embedder: embedder) { _ in }
        }

        func status(_ name: String) async throws -> FileStatus? {
            try await store.allFiles().first { ($0.key as NSString).lastPathComponent == name }?.value.status
        }
    }

    @Test func readsImagesOnceAndKeepsPhotosFindableByName() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        try fixture.dir.writePNG(Self.cheatSheet, to: "Dokumente/PSM Cheat Sheet.png")
        try fixture.dir.writePNG("", to: "Dokumente/Urlaub.jpg")
        let embedder = ImageEmbedder()

        var summary = try await fixture.run(embedder)
        #expect(summary.added == 1)
        #expect(summary.imagesWithoutText == 1)
        #expect(summary.noText == 0)
        #expect(try await fixture.status("PSM Cheat Sheet.png") == .indexed)
        #expect(try await fixture.status("Urlaub.jpg") == .nameOnly)
        var stats = try await fixture.store.stats()
        #expect(stats.indexedFiles == 1)
        #expect(stats.nameOnlyFiles == 1)
        let embedded = await embedder.embeddedTexts

        // Zweiter Lauf: nichts wird neu gelesen oder eingebettet – auch das Foto ohne Text nicht.
        summary = try await fixture.run(embedder)
        #expect(!summary.changedAnything)
        #expect(await embedder.embeddedTexts == embedded)

        // Texterkennung aus: beide nur über den Namen auffindbar, nichts geht verloren.
        summary = try await fixture.run(embedder, images: false)
        #expect(try await fixture.status("PSM Cheat Sheet.png") == .nameOnly)
        #expect(try await fixture.status("Urlaub.jpg") == .nameOnly)
        stats = try await fixture.store.stats()
        #expect(stats.indexedFiles == 0)
        #expect(stats.nameOnlyFiles == 2)

        // Wieder an: das Bild mit Text wird erneut gelesen.
        summary = try await fixture.run(embedder)
        #expect(summary.added == 1)
        #expect(try await fixture.status("PSM Cheat Sheet.png") == .indexed)
    }

    @Test func imagesKnownOnlyByNameAreReadAfterTheUpdate() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let image = try fixture.dir.writePNG(Self.cheatSheet, to: "Dokumente/Sheet.png")
        let values = try image.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        // So hat N1 Bilder gespeichert: nur der Name, alter Verarbeitungsstand.
        let path = image.resolvingSymlinksInPath().path
        try await fixture.store.saveNameOnly(
            [NamedFile(path: path, size: Int64(values.fileSize ?? 0), mtime: values.contentModificationDate!.timeIntervalSince1970)],
            indexedAt: 0
        )

        let summary = try await fixture.run(ImageEmbedder())
        #expect(summary.added == 1)
        #expect(try await fixture.status("Sheet.png") == .indexed)
        #expect(try await fixture.store.stats().nameOnlyFiles == 0)
    }
}
