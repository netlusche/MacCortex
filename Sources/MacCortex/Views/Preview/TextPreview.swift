import AppKit
import SwiftUI

/// Vorschau für Text, Markdown, RTF, Word und ODT: zeigt das Dokument, scrollt zur Passage
/// und hebt sie samt Suchbegriffen hervor.
struct TextPreview: View {
    let target: PreviewTarget

    @State private var loaded: LoadedText?
    @State private var failure: String?
    @State private var match: TextMatch?

    var body: some View {
        Group {
            if let loaded, loaded.path == target.path {
                TextKitView(text: loaded.text, match: match?.passageText == target.passageText ? match : nil)
                    .overlay(alignment: .bottom) {
                        if let match, match.passageText == target.passageText, match.passage == nil {
                            notFoundHint(hasTerms: !match.terms.isEmpty)
                        }
                    }
            } else if let failure, loaded == nil {
                PassageFallbackView(target: target, notice: failure)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: target.path) { await load() }
        .task(id: target.passageText) { await findPassage() }
    }

    private func notFoundHint(hasTerms: Bool) -> some View {
        Label(
            hasTerms ? String(localized: "Passage not found exactly – search terms are highlighted.") : String(localized: "Passage not found exactly in the document."),
            systemImage: "text.magnifyingglass"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .padding(.bottom, 12)
    }

    private func load() async {
        failure = nil
        match = nil
        let path = target.path
        let kind = target.kind
        let result = await Task.detached(priority: .userInitiated) { () -> Result<LoadedText, PreviewError> in
            guard FileManager.default.fileExists(atPath: path) else { return .failure(.missing) }
            guard let kind, let text = try? TextDocumentLoader.load(URL(fileURLWithPath: path), kind: kind) else {
                return .failure(.unreadable)
            }
            return .success(LoadedText(path: path, text: text))
        }.value
        guard !Task.isCancelled, path == target.path else { return }
        switch result {
        case .success(let text):
            loaded = text
            await findPassage()
        case .failure(let error):
            loaded = nil
            failure = error.message
        }
    }

    /// Sucht die Passage im Hintergrund – bei großen Textdateien kann das einen Moment dauern.
    private func findPassage() async {
        guard let loaded, loaded.path == target.path else { return }
        let string = loaded.text.string
        let passageText = target.passageText
        let terms = target.terms
        let found = await Task.detached(priority: .userInitiated) {
            TextMatch.find(passage: passageText, terms: terms, in: string)
        }.value
        guard !Task.isCancelled, loaded.path == target.path, passageText == target.passageText else { return }
        match = found
    }
}

/// Fundstelle im geladenen Text.
struct TextMatch: Equatable, Sendable {
    let passageText: String
    let passage: NSRange?
    let terms: [NSRange]

    static func find(passage passageText: String, terms: [String], in text: String) -> TextMatch {
        let passage = PassageFinder.range(of: passageText, in: text)
        var termRanges = TermMatcher.ranges(of: terms, in: text)
        if let passage {
            // Nur Begriffe innerhalb der Passage – sonst wird das ganze Dokument gelb.
            termRanges = termRanges.filter { NSIntersectionRange($0, passage).length == $0.length }
        }
        return TextMatch(passageText: passageText, passage: passage, terms: termRanges)
    }

    /// Wohin gescrollt wird: Passage, sonst erster Suchbegriff.
    var scrollTarget: NSRange? { passage ?? terms.first }
}

/// NSAttributedString ist nicht `Sendable`; wird nur im Hintergrund erzeugt und danach
/// ausschließlich auf dem Main Thread benutzt.
final class LoadedText: @unchecked Sendable, Equatable {
    let path: String
    let text: NSAttributedString

    init(path: String, text: NSAttributedString) {
        self.path = path
        self.text = text
    }

    static func == (lhs: LoadedText, rhs: LoadedText) -> Bool { lhs === rhs }
}

enum TextDocumentLoader {
    static func load(_ url: URL, kind: DocumentKind) throws -> NSAttributedString {
        switch kind {
        case .plainText, .markdown:
            let text = try PlainTextExtractor.readText(url)
            return NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.textColor])
        default:
            guard let extractor = AttributedStringExtractor(kind: kind) else { throw ExtractionError.unsupported }
            return try NSAttributedString(
                url: url,
                options: [.documentType: AttributedStringExtractor.sniffedType(at: url) ?? extractor.documentType],
                documentAttributes: nil
            )
        }
    }

    static func supports(_ kind: DocumentKind) -> Bool {
        [.plainText, .markdown, .docx, .doc, .rtf, .odt].contains(kind)
    }
}

// MARK: - NSTextView

private struct TextKitView: NSViewRepresentable {
    let text: NSAttributedString
    let match: TextMatch?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1, damit sich Passagen ohne Änderung des Textes markieren und anspringen lassen.
        let textView = NSTextView(usingTextLayoutManager: false)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = true
        // „Papier“: Dokumente erscheinen wie gedruckt – mit ihren eigenen Farben, auch im Dunkelmodus.
        textView.appearance = NSAppearance(named: .aqua)
        textView.backgroundColor = .white
        textView.textContainerInset = NSSize(width: 18, height: 18)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .white
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView,
              let layoutManager = textView.layoutManager,
              let storage = textView.textStorage
        else { return }
        let coordinator = context.coordinator

        if coordinator.text !== text {
            coordinator.text = text
            coordinator.match = nil
            storage.setAttributedString(text)
            textView.scroll(.zero)
        }
        guard coordinator.match != match else { return }
        coordinator.match = match

        let everything = NSRange(location: 0, length: storage.length)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: everything)
        guard let match else { return }
        if let passage = match.passage {
            layoutManager.addTemporaryAttribute(
                .backgroundColor, value: NSColor.controlAccentColor.withAlphaComponent(0.14), forCharacterRange: passage
            )
        }
        for range in match.terms {
            layoutManager.addTemporaryAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.55), forCharacterRange: range)
        }

        guard let target = match.scrollTarget, target.upperBound <= storage.length else { return }
        // Nach dem Layout springen: Passage oben mit etwas Luft.
        DispatchQueue.main.async {
            guard let container = textView.textContainer else { return }
            layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: target.upperBound))
            // Höhe der Textansicht an das Layout anpassen – sonst begrenzt die Scrollansicht den Sprung.
            textView.sizeToFit()
            let glyphs = layoutManager.glyphRange(forCharacterRange: target, actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
            let y = max(0, rect.minY + textView.textContainerOrigin.y - 24)
            textView.scroll(NSPoint(x: 0, y: y))
        }
    }

    final class Coordinator {
        var text: NSAttributedString?
        var match: TextMatch?
    }
}
