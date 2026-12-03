import Quartz
import SwiftUI

/// Vorschau für Formate ohne Sprungmöglichkeit (PowerPoint, Tabellen, iWork):
/// Fundstelle oben, darunter das Dokument per Quick Look.
struct QuickLookPreview: View {
    let target: PreviewTarget

    var body: some View {
        if FileManager.default.fileExists(atPath: target.path) {
            VStack(alignment: .leading, spacing: 0) {
                passage
                Divider()
                QuickLookView(url: target.url)
            }
        } else {
            PassageFallbackView(target: target, notice: PreviewError.missing.message)
        }
    }

    private var passage: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(SnippetBuilder.highlighted(SnippetBuilder.snippet(from: target.passageText, terms: target.terms), terms: target.terms))
                .font(.callout)
                .lineLimit(5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var hint: String {
        if let location = target.location {
            return String(localized: "Passage: \(PassageLocation.displayName(location)) – the preview starts at the beginning of the document.")
        }
        return String(localized: "The preview starts at the beginning of the document.")
    }
}

private struct QuickLookView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView {
        guard let view = QLPreviewView(frame: .zero, style: .normal) else { return NSView() }
        view.autostarts = true
        view.previewItem = url as NSURL
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? QLPreviewView, (view.previewItem as? NSURL) != url as NSURL else { return }
        view.previewItem = url as NSURL
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        (nsView as? QLPreviewView)?.close()
    }
}
