import PDFKit
import SwiftUI

/// PDF-Vorschau: springt zur Seite der Fundstelle und markiert die Suchbegriffe dort.
struct PDFPreview: View {
    let target: PreviewTarget

    @State private var loaded: LoadedPDF?
    @State private var failure: String?
    @State private var pageHasNoText = false

    var body: some View {
        Group {
            if let loaded, loaded.path == target.path {
                PDFKitView(document: loaded.document, target: target)
                    .overlay(alignment: .bottom) {
                        if pageHasNoText { scannedHint }
                    }
            } else if let failure, loaded == nil {
                PassageFallbackView(target: target, notice: failure)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: target.path) { await load() }
        .task(id: TargetKey(target)) { updateScannedHint() }
    }

    private var scannedHint: some View {
        Label("This page is mostly an image or scan – terms on it can’t be highlighted.", systemImage: "doc.viewfinder")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.regularMaterial, in: Capsule())
            .padding(.bottom, 12)
            .transition(.opacity)
    }

    private func load() async {
        failure = nil
        let path = target.path
        let result = await Task.detached(priority: .userInitiated) { () -> Result<LoadedPDF, PreviewError> in
            guard FileManager.default.fileExists(atPath: path) else { return .failure(.missing) }
            guard let document = PDFDocument(url: URL(fileURLWithPath: path)) else { return .failure(.unreadable) }
            if document.isLocked { return .failure(.locked) }
            return .success(LoadedPDF(path: path, document: document))
        }.value
        guard !Task.isCancelled, path == target.path else { return }
        switch result {
        case .success(let pdf):
            loaded = pdf
        case .failure(let error):
            loaded = nil
            failure = error.message
        }
        updateScannedHint()
    }

    /// Hinweis, wenn die Zielseite keine Textebene hat (Scan) – dort kann nichts markiert werden.
    private func updateScannedHint() {
        guard let loaded, loaded.path == target.path,
              let pages = target.pages, !target.terms.isEmpty,
              let page = loaded.document.page(at: pages.lowerBound - 1)
        else {
            pageHasNoText = false
            return
        }
        let textLength = page.string?.trimmingCharacters(in: .whitespacesAndNewlines).count ?? 0
        withAnimation(.easeInOut(duration: 0.2)) {
            pageHasNoText = textLength < PDFExtractor.minimumTextLength
        }
    }

    private struct TargetKey: Hashable {
        let path: String
        let location: String?
        init(_ target: PreviewTarget) {
            path = target.path
            location = target.location
        }
    }
}

/// PDFDocument ist nicht `Sendable`; wird nur im Hintergrund erzeugt und danach ausschließlich
/// auf dem Main Thread benutzt.
final class LoadedPDF: @unchecked Sendable, Equatable {
    let path: String
    let document: PDFDocument

    init(path: String, document: PDFDocument) {
        self.path = path
        self.document = document
    }

    static func == (lhs: LoadedPDF, rhs: LoadedPDF) -> Bool { lhs === rhs }
}

enum PreviewError: Error {
    case missing, unreadable, locked

    var message: String {
        switch self {
        case .missing: String(localized: "The file was not found – maybe it was moved or deleted.")
        case .unreadable: String(localized: "The file can’t be displayed – maybe it’s only in iCloud.")
        case .locked: String(localized: "The document is password-protected.")
        }
    }
}

// MARK: - PDFView

private struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument
    let target: PreviewTarget

    /// Höchstens so viele Seiten einer Fundstelle werden nach Suchbegriffen durchsucht.
    private static let maxHighlightedPages = 10

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.backgroundColor = .underPageBackgroundColor
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document {
            view.document = document
            context.coordinator.lastTarget = nil
        }
        guard context.coordinator.lastTarget != target else { return }
        context.coordinator.lastTarget = target

        let selections = highlights()
        view.highlightedSelections = selections.isEmpty ? nil : selections

        guard let pages = target.pages, let page = document.page(at: min(pages.lowerBound, document.pageCount) - 1) else {
            return
        }
        // Erst nach dem Layout springen, sonst landet PDFKit bei frisch gesetztem Dokument oben.
        let destination = Self.destination(on: page, highlight: selections.first, displayBox: view.displayBox)
        DispatchQueue.main.async {
            view.go(to: destination)
        }
    }

    /// Ziel: der erste markierte Begriff mit etwas Luft darüber, sonst der Seitenanfang.
    private static func destination(on page: PDFPage, highlight: PDFSelection?, displayBox: PDFDisplayBox) -> PDFDestination {
        let box = page.bounds(for: displayBox)
        if let highlight, let highlightPage = highlight.pages.first {
            let bounds = highlight.bounds(for: highlightPage)
            let top = min(bounds.maxY + 80, highlightPage.bounds(for: displayBox).maxY)
            return PDFDestination(page: highlightPage, at: CGPoint(x: box.minX, y: top))
        }
        return PDFDestination(page: page, at: CGPoint(x: box.minX, y: box.maxY))
    }

    private func highlights() -> [PDFSelection] {
        guard let pages = target.pages, !target.terms.isEmpty, document.pageCount > 0 else { return [] }
        let first = min(pages.lowerBound, document.pageCount)
        let last = min(pages.upperBound, document.pageCount, first + Self.maxHighlightedPages - 1)
        var result: [PDFSelection] = []
        for number in first...last {
            guard let page = document.page(at: number - 1), let text = page.string else { continue }
            for range in TermMatcher.ranges(of: target.terms, in: text) {
                guard let selection = page.selection(for: range) else { continue }
                selection.color = .findHighlightColor
                result.append(selection)
            }
        }
        return result
    }

    final class Coordinator {
        var lastTarget: PreviewTarget?
    }
}
