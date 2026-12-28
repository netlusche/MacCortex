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
                .font(.hint)
                .lineLimit(5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Text(hint)
                .font(.detail)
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

struct QuickLookView: NSViewRepresentable {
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

/// Vorschau einer Datei, von der nur der Name durchsucht wird (z. B. ein Bild): Hinweis oben, darunter die
/// Schnellansicht von macOS. Liegt die Datei nur in der Cloud, wird nichts geladen – sonst lädt macOS sie herunter.
struct NameOnlyPreview: View {
    let target: PreviewTarget
    let status: FileStatus

    var body: some View {
        if status == .cloudOnly {
            ContentUnavailableView {
                Label("Only in the Cloud", systemImage: "icloud")
            } description: {
                Text("This file isn’t downloaded. MacCortex found it by its name; open it to download it.")
            }
        } else if FileManager.default.fileExists(atPath: target.path) {
            VStack(alignment: .leading, spacing: 0) {
                Text(NameOnlyNote.text(for: status))
                    .font(.detail)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                Divider()
                QuickLookView(url: target.url)
            }
        } else {
            ContentUnavailableView {
                Label("File Not Found", systemImage: "questionmark.folder")
            } description: {
                Text(PreviewError.missing.message)
            }
        }
    }
}

/// Hinweis bei Treffern, von denen nur der Dateiname durchsucht wird.
enum NameOnlyNote {
    static func text(for status: FileStatus) -> String {
        switch status {
        case .cloudOnly: String(localized: "Only in the cloud – found by its file name")
        case .tooLarge: String(localized: "Above the size limit – found by its file name")
        case .noText: String(localized: "No readable text – found by its file name")
        case .failed: String(localized: "Could not be read – found by its file name")
        case .nameOnly, .indexed: String(localized: "Only the file name is searched")
        }
    }
}
