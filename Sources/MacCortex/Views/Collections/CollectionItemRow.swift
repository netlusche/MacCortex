import AppKit
import SwiftUI

/// Ein Dokument in der Mappe: Datei, Fundstelle, Relevanz und die Entscheidung per Knopf.
struct CollectionItemRow: View {
    let item: CollectionItem
    let terms: [String]
    let isMissing: Bool
    /// Größe der Auswahl, zu der diese Zeile gehört (1 = nur diese Zeile) – ✓ und ✕ wirken auf alle.
    var selectionCount = 1
    let onDecide: (CollectionItemStatus) -> Void
    let onReveal: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                .resizable()
                .frame(width: 32, height: 32)
                .opacity(isMissing ? 0.4 : 1)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.fileName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if item.isNew && item.status == .suggested {
                        NewBadge()
                    }
                    Spacer(minLength: 8)
                    if item.isKeywordMatch {
                        KeywordBadge()
                    }
                    if let name = item.folderMatch {
                        NameMatchBadge(name: name, isFileName: name == item.fileName)
                    } else if item.score <= 0 {
                        AddedByUserBadge()
                    } else {
                        RelevanceBadge(score: item.score)
                    }
                }

                if isMissing {
                    Label("File not found – moved or deleted?", systemImage: "exclamationmark.triangle.fill")
                        .font(.detail)
                        .foregroundStyle(.orange)
                } else {
                    HStack(spacing: 6) {
                        Text(item.folderPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !item.copies.isEmpty {
                            Text(item.copies.count == 1 ? String(localized: "+ 1 copy") : String(localized: "+ \(item.copies.count) copies"))
                                .fixedSize()
                                .padding(.horizontal, 5)
                                .overlay(Capsule().strokeBorder(.tertiary))
                                .help(copiesHelp)
                                .accessibilityLabel(copiesHelp)
                        }
                    }
                    .font(.detail)
                    .foregroundStyle(.secondary)
                }

                // Fundstelle in eigener Zeile (wie in der Suche) – lange Überschriften werden gekürzt statt umbrochen.
                VStack(alignment: .leading, spacing: 3) {
                    if let location = item.location {
                        Text(PassageLocation.displayName(location))
                            .font(.badge.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(.quaternary))
                            .help(location)
                    }
                    Text(SnippetBuilder.highlighted(SnippetBuilder.snippet(from: item.passage, terms: terms, maxLength: 240), terms: terms))
                        .font(.hint)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
            }

            actions
        }
        .padding(.vertical, 6)
    }

    private var copiesHelp: String {
        let folders = item.copies.map { (URL(fileURLWithPath: $0).deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }
        return String(localized: "Identical file also in:\n\(folders.joined(separator: "\n"))")
    }

    private var actions: some View {
        HStack(spacing: 2) {
            if item.status != .accepted {
                decisionButton(
                    .accepted, systemImage: "checkmark.circle",
                    help: selectionCount > 1 ? String(localized: "Add all \(selectionCount) selected (⏎)") : String(localized: "Add to collection (⏎)"),
                    tint: .green
                )
            }
            if item.status != .rejected {
                decisionButton(
                    .rejected, systemImage: "xmark.circle",
                    help: selectionCount > 1 ? String(localized: "Exclude all \(selectionCount) selected (⌫)") : String(localized: "Exclude (⌫)"),
                    tint: .secondary
                )
            }
            Button(action: onReveal) {
                Image(systemName: "folder")
                    .font(.title3)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(isMissing)
            .help("Reveal in Finder")
            .accessibilityLabel("Reveal in Finder")
        }
    }

    private func decisionButton(_ status: CollectionItemStatus, systemImage: String, help: String, tint: Color) -> some View {
        Button {
            onDecide(status)
        } label: {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Notfallmappe: nur über den Ordner- oder Dateinamen gefunden – statt einer Relevanz.
struct NameMatchBadge: View {
    let name: String
    let isFileName: Bool

    private var help: String {
        isFileName
            ? String(localized: "Found via the file name – the content may not match.")
            : String(localized: "Found because the file is in the folder “\(name)” – the content may not match.")
    }

    var body: some View {
        Label(isFileName ? String(localized: "File Name") : String(localized: "Folder"), systemImage: isFileName ? "doc" : "folder")
            .font(.badge.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(.secondary)
            .overlay(Capsule().strokeBorder(.tertiary))
            .help(help)
            .accessibilityLabel(help)
    }
}

/// Aus Suche oder Chat in die Mappe aufgenommen – die Suche der Mappe hat das Dokument (noch) nicht gefunden.
struct AddedByUserBadge: View {
    var body: some View {
        Label("Added by You", systemImage: "hand.point.up.left")
            .font(.badge.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(.secondary)
            .overlay(Capsule().strokeBorder(.tertiary))
            .help("You added this document from search or chat – the collection’s own search didn’t find it.")
    }
}
