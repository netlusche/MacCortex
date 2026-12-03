import AppKit
import SwiftUI

/// Inhalt der Vorschau-Seitenleiste: Kopf mit Datei und Fundstelle, darunter das Dokument.
struct DocumentPreview: View {
    let target: PreviewTarget?
    /// Hinweis, wenn nichts ausgewählt ist.
    var placeholder: LocalizedStringKey = "Select a result to view it here."
    /// Zusätzlicher Knopf im Kopf (z. B. „Ordner ausschließen“ in Mappen).
    var headerAccessory: AnyView?

    var body: some View {
        if let target {
            VStack(spacing: 0) {
                PreviewHeader(target: target, accessory: headerAccessory)
                Divider()
                content(for: target)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            ContentUnavailableView {
                Label("Preview", systemImage: "doc.text.magnifyingglass")
            } description: {
                Text(placeholder)
            }
        }
    }

    @ViewBuilder
    private func content(for target: PreviewTarget) -> some View {
        switch target.kind {
        case .pdf:
            PDFPreview(target: target)
        case let kind? where TextDocumentLoader.supports(kind):
            TextPreview(target: target)
        case .some:
            QuickLookPreview(target: target)
        case nil:
            PassageFallbackView(target: target)
        }
    }
}

private struct PreviewHeader: View {
    let target: PreviewTarget
    var accessory: AnyView?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: target.path))
                .resizable()
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(target.fileName)
                    .font(.headline)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(target.path)
                if let location = target.location {
                    Text(PassageLocation.displayName(location))
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                if let accessory { accessory }

                Button {
                    NSWorkspace.shared.open(target.url)
                } label: {
                    Image(systemName: "arrow.up.forward.app")
                }
                .help("Open")
                .accessibilityLabel("Open")

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([target.url])
                } label: {
                    Image(systemName: "folder")
                }
                .help("Reveal in Finder")
                .accessibilityLabel("Reveal in Finder")
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// Zeigt den Text der Fundstelle aus dem Index – für Formate ohne eigene Vorschau
/// oder wenn sich die Datei nicht öffnen lässt.
struct PassageFallbackView: View {
    let target: PreviewTarget
    var notice: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let notice {
                    Label(notice, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text("Passage")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(SnippetBuilder.highlighted(target.passageText, terms: target.terms))
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
    }
}
