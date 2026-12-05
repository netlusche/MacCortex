import AppKit
import SwiftUI

/// Große Vorschau über dem ganzen Fenster: abgedunkelter Hintergrund, darüber das Dokument als Karte.
/// Schließen mit Esc, Leertaste, ✕ oder einem Klick daneben; ← → blättert durch die Einträge der Liste dahinter.
struct LargePreviewOverlay: View {
    @Environment(LargePreviewController.self) private var preview

    var body: some View {
        ZStack {
            if let target = preview.current {
                Color.black.opacity(0.3)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { preview.close() }
                    .transition(.opacity)
                LargePreviewCard(target: target)
                    .padding(24)
                    .transition(.scale(scale: 0.97).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.2), value: preview.isPresented)
    }
}

private struct LargePreviewCard: View {
    @Environment(LargePreviewController.self) private var preview
    let target: PreviewTarget
    @FocusState private var isFocused: Bool

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            DocumentPreviewContent(target: target, readableWidth: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let origin = preview.additionOrigin {
                CollectionAdditionNotice(origin: origin, dismissesOnDisappear: false)
            }
        }
        .background(.background, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.separator.opacity(0.6)))
        .shadow(color: .black.opacity(0.25), radius: 24, y: 8)
        // Die Karte nimmt die Tastatur, damit Tasten nicht in der Liste dahinter landen.
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear { isFocused = true }
        .onKeyPress(.space) {
            preview.close()
            return .handled
        }
        .accessibilityAddTraits(.isModal)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: target.path))
                .resizable()
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 3) {
                Text(target.fileName)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(target.path)
                HStack(spacing: 6) {
                    if let location = target.location {
                        Text(PassageLocation.displayName(location))
                            .font(.badge.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                    Text((target.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                        .font(.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 12)

            if preview.targets.count > 1 {
                HStack(spacing: 6) {
                    Button {
                        preview.move(by: -1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(!preview.canMoveBack)
                    .help("Previous (←)")
                    .accessibilityLabel("Previous")

                    Text("\(preview.index + 1) of \(preview.targets.count)")
                        .font(.detail)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    Button {
                        preview.move(by: 1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(!preview.canMoveForward)
                    .help("Next (→)")
                    .accessibilityLabel("Next")
                }
                .buttonStyle(.borderless)
                .padding(.trailing, 6)
            }

            Button {
                NSWorkspace.shared.open(target.url)
            } label: {
                Label("Open", systemImage: "arrow.up.forward.app")
            }
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([target.url])
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
            if let origin = preview.additionOrigin {
                AddToCollectionMenu(
                    document: CollectionDocument(path: target.path, location: target.location, passage: target.passageText),
                    origin: origin, style: .labeled
                )
            }

            Button {
                preview.close()
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.cancelAction)
            .help("Close (Esc)")
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
