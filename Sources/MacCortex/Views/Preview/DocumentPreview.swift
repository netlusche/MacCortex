import AppKit
import SwiftUI

/// Inhalt der Vorschau-Seitenleiste: Kopf mit Datei und Fundstelle, darunter das Dokument.
struct DocumentPreview: View {
    let target: PreviewTarget?
    /// Hinweis, wenn nichts ausgewählt ist.
    var placeholder: LocalizedStringKey = "Select a result to view it here."
    /// Zusätzlicher Knopf im Kopf (z. B. „Ordner ausschließen“ in Mappen).
    var headerAccessory: AnyView?
    /// Große Vorschau öffnen (Knopf „Vergrößern“, ⌘Y, Doppelklick auf den Kopf); nil = nicht angeboten.
    var onEnlarge: (() -> Void)?
    /// „Ähnliche Dokumente“ zum gezeigten Dokument; nil = nicht angeboten.
    var onSimilar: ((PreviewTarget) -> Void)?

    var body: some View {
        if let target {
            VStack(spacing: 0) {
                PreviewHeader(target: target, accessory: headerAccessory, onEnlarge: onEnlarge, onSimilar: onSimilar)
                Divider()
                DocumentPreviewContent(target: target)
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

}

/// Lädt den Medien-Eintrag zum Pfad; ist es keiner, folgt `fallback`. Lädt neu, wenn sich die
/// Erreichbarkeit der Mediatheken ändert (z. B. nach „Verbinden“).
private struct MediaPreviewLoader<Fallback: View>: View {
    @Environment(MediaController.self) private var media
    let target: PreviewTarget
    let wide: Bool
    @ViewBuilder let fallback: () -> Fallback
    @State private var loaded: (key: String, hit: MediaHit?)?

    private var key: String {
        // Mit den Begriffen: Ein anderer Song desselben Albums (Chat) wird neu markiert.
        target.path + "|" + target.terms.joined(separator: " ") + "|" + media.libraries.map { "\($0.id):\($0.isAvailable)" }.joined(separator: ",")
    }

    var body: some View {
        Group {
            if let loaded, loaded.key == key {
                if let hit = loaded.hit {
                    MediaPreview(hit: hit, wide: wide)
                } else {
                    fallback()
                }
            } else if loaded?.hit != nil, loaded.map({ $0.key.hasPrefix(target.path + "|") }) == true, let hit = loaded?.hit {
                // Gleicher Eintrag, nur die Erreichbarkeit hat sich geändert: bis zum Neuladen weiter zeigen.
                MediaPreview(hit: hit, wide: wide)
            } else {
                Color.clear
            }
        }
        .task(id: key) {
            let key = key
            let hit = await media.hit(forPath: target.path, terms: target.terms)
            loaded = (key, hit)
        }
    }
}

/// Das Dokument selbst – PDF, Text oder die Schnellansicht von macOS.
/// `readableWidth`: Text als Papierspalte mit begrenzter Zeilenlänge (große Vorschau); PDFs und Bilder nutzen die volle Fläche.
struct DocumentPreviewContent: View {
    let target: PreviewTarget
    var readableWidth = false

    var body: some View {
        if let status = target.unsearchedContent {
            NameOnlyPreview(target: target, status: status)
        } else {
            documentContent
        }
    }

    @ViewBuilder
    private var documentContent: some View {
        switch target.kind {
        case .pdf:
            PDFPreview(target: target)
        case let kind? where TextDocumentLoader.supports(kind):
            paper(TextPreview(target: target))
        case .some:
            QuickLookPreview(target: target)
        case nil:
            // Album- oder Filmordner bzw. Filmdatei aus einer Mediathek – sonst nur die Fundstelle.
            MediaPreviewLoader(target: target, wide: readableWidth) {
                paper(PassageFallbackView(target: target))
            }
        }
    }

    @ViewBuilder
    private func paper(_ content: some View) -> some View {
        if readableWidth {
            content
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity)
                .background(Color(nsColor: .underPageBackgroundColor))
        } else {
            content
        }
    }
}

private struct PreviewHeader: View {
    let target: PreviewTarget
    var accessory: AnyView?
    var onEnlarge: (() -> Void)?
    var onSimilar: ((PreviewTarget) -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            PreviewIcon(target: target, size: 28)

            VStack(alignment: .leading, spacing: 3) {
                PreviewTitle(target: target)
                    .font(.headline)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(target.path)
                if let location = target.location {
                    Text(PassageLocation.displayName(location))
                        .font(.badge.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                if let accessory { accessory }

                if let onSimilar, target.unsearchedContent == nil {
                    Button {
                        onSimilar(target)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .help("Similar Documents")
                    .accessibilityLabel("Similar Documents")
                }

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

                if let onEnlarge {
                    Button(action: onEnlarge) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .keyboardShortcut("y", modifiers: .command)
                    .help("Enlarge (⌘Y)")
                    .accessibilityLabel("Enlarge")
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        // Doppelklick auf den Kopf vergrößert – im Dokument selbst markiert ein Doppelklick ein Wort.
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onEnlarge?() }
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
                        .font(.hint)
                        .foregroundStyle(.secondary)
                }
                Text("Passage")
                    .font(.detail.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(SnippetBuilder.highlighted(target.passageText, terms: target.terms))
                    .font(.hint)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
    }
}

// MARK: Kopf: Datei oder Medien-Eintrag

/// Bei Alben und Filmen ihr Titel („Heavy Metal Thunder“) statt des Ordner- bzw. Dateinamens.
struct PreviewTitle: View {
    @Environment(MediaController.self) private var media
    let target: PreviewTarget
    @State private var label: (path: String, title: String?)?

    var body: some View {
        Text(label?.path == target.path ? label?.title ?? target.fileName : target.fileName)
            .task(id: target.path) {
                let path = target.path
                label = (path, await media.label(forPath: path)?.title)
            }
    }
}

/// Bei Alben und Filmen ein Symbol (Musik bzw. Film) statt des Ordner- bzw. Dateisymbols.
struct PreviewIcon: View {
    @Environment(MediaController.self) private var media
    let target: PreviewTarget
    let size: CGFloat
    @State private var kind: (path: String, kind: MediaItemKind?)?

    var body: some View {
        Group {
            if kind?.path == target.path, let mediaKind = kind?.kind {
                Image(systemName: mediaKind == .album ? "music.note.list" : "film")
                    .font(.system(size: size * 0.6))
                    .foregroundStyle(.secondary)
                    .frame(width: size, height: size)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: target.path))
                    .resizable()
                    .frame(width: size, height: size)
            }
        }
        .task(id: target.path) {
            let path = target.path
            kind = (path, await media.label(forPath: path)?.kind)
        }
    }
}
