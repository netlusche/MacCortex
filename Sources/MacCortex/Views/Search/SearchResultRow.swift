import AppKit
import SwiftUI

struct SearchResultRow: View {
    @Environment(SearchController.self) private var search
    @State private var showMore = false
    @State private var showLocations = false

    let result: DocumentResult
    let terms: [String]
    /// Stelle, die gerade in der Vorschau zu sehen ist (nur beim ausgewählten Treffer).
    var previewedPassageID: SearchPassage.ID?
    var onPreviewPassage: (SearchPassage) -> Void = { _ in }
    /// Ausgangsdokument im Ähnlich-Modus: Marke statt Relevanz.
    var isSource = false

    /// Ordner und Änderungsdatum: „~/Dokumente/Steuer · 12.03.2024“ – das Datum bleibt beim Kürzen stehen.
    private var folderLine: Text {
        guard let modified = result.modified else { return Text(result.folderPath) }
        return Text(result.folderPath) + Text(verbatim: " · ") + Text(modified, format: SearchPeriod.dayFormat)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: result.path))
                .resizable()
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(result.fileName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    if isSource {
                        SourceBadge()
                    } else {
                        if result.isNameMatch {
                            FileNameBadge()
                        } else if result.best.isKeywordMatch {
                            KeywordBadge()
                        }
                        // Ohne durchsuchten Inhalt oder nur über den Namen gefunden: keine Relevanz zum Inhalt.
                        if result.unsearchedContent == nil, result.score > 0 {
                            RelevanceBadge(score: result.score)
                        }
                    }
                }

                folderLine
                    .font(.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if let status = result.unsearchedContent {
                    Label(NameOnlyNote.text(for: status), systemImage: "textformat")
                        .font(.hint)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                } else {
                    PassageView(passage: result.best, terms: terms, lineLimit: 3, isPreviewed: previewedPassageID == result.best.id)
                        .padding(.top, 2)
                }

                if !result.otherLocations.isEmpty {
                    otherLocations
                }

                if !result.more.isEmpty {
                    // Eigener Button statt DisclosureGroup: In einer Liste mit Auswahl
                    // fängt sonst die Zeile den Klick ab (und ein Doppelklick öffnet das Dokument).
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showMore.toggle() }
                    } label: {
                        Label(moreTitle, systemImage: showMore ? "chevron.down" : "chevron.right")
                            .font(.detail)
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .padding(.top, 2)

                    if showMore {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(result.more) { passage in
                                // Klick zeigt genau diese Stelle in der Vorschau.
                                Button {
                                    onPreviewPassage(passage)
                                } label: {
                                    PassageView(
                                        passage: passage, terms: terms, lineLimit: 2, showsScore: true,
                                        isPreviewed: previewedPassageID == passage.id
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Show in Preview")
                            }
                        }
                        .padding(.leading, 14)
                        .padding(.top, 2)
                        .transition(.opacity)
                    }
                }
            }

            Button {
                search.revealInFinder(result)
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.borderless)
            .help("Reveal in Finder (⌘⏎)")
            .accessibilityLabel("Reveal in Finder")
        }
        .padding(.vertical, 6)
    }

    /// Identische Kopien an anderen Orten – aufklappbar, ein Klick zeigt die Kopie im Finder.
    @ViewBuilder
    private var otherLocations: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { showLocations.toggle() }
        } label: {
            Label(locationsTitle, systemImage: showLocations ? "chevron.down" : "chevron.right")
                .font(.detail)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .padding(.top, 2)

        if showLocations {
            CopyLocationList(paths: result.otherLocations)
                .padding(.leading, 14)
                .transition(.opacity)
        }
    }

    private var locationsTitle: String { CopyLocationList.title(count: result.otherLocations.count) }

    private var moreTitle: String {
        if showMore { return String(localized: "Hide more passages") }
        return result.more.count == 1
            ? String(localized: "Show 1 more passage")
            : String(localized: "Show \(result.more.count) more passages")
    }
}

private struct PassageView: View {
    let passage: SearchPassage
    let terms: [String]
    let lineLimit: Int
    var showsScore = false
    var isPreviewed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if let location = passage.location {
                    Text(PassageLocation.displayName(location))
                        .font(.badge.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(
                            Capsule().fill(isPreviewed ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.quaternary))
                        )
                        .foregroundStyle(isPreviewed ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                }
                if showsScore {
                    Text("\(RelevanceBadge.percent(passage.score)) %")
                        .font(.badge)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            Text(SnippetBuilder.highlighted(SnippetBuilder.snippet(from: passage.text, terms: terms), terms: terms))
                .font(.hint)
                .foregroundStyle(.secondary)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Kennzeichnet Treffer, die die Suchbegriffe wörtlich enthalten.
/// Marke der ersten Zeile im Ähnlich-Modus.
struct SourceBadge: View {
    var body: some View {
        Text("Source Document")
            .font(.badge.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(.secondary)
            .background(.quaternary, in: Capsule())
            .help("The documents below are similar to this one.")
    }
}

/// Weitere Orte einer Datei (identische Kopien): Symbol für lokal, Cloud oder Laufwerk, dazu der Ordner.
/// Ein Klick zeigt die Kopie im Finder.
struct CopyLocationList: View {
    let paths: [String]

    static func title(count: Int) -> String {
        count == 1
            ? String(localized: "Also in 1 other location")
            : String(localized: "Also in \(count) other locations")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(paths, id: \.self) { path in
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                } label: {
                    Label {
                        Text(((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } icon: {
                        Image(systemName: CopyPreference.location(of: path).systemImage)
                    }
                    .font(.detail)
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Reveal in Finder")
            }
        }
    }
}

/// Kennzeichnet Treffer, die oben stehen, weil die Suche ihren Dateinamen klar trifft.
struct FileNameBadge: View {
    var body: some View {
        Text("file name")
            .font(.badge.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(.secondary)
            .overlay(Capsule().strokeBorder(.tertiary))
            .help("The search matches this file name – that’s why it’s at the top.")
    }
}

struct KeywordBadge: View {
    var body: some View {
        Text("verbatim")
            .font(.badge.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(.secondary)
            .overlay(Capsule().strokeBorder(.tertiary))
            .help("Contains the search terms verbatim – that’s why it ranks high, even with lower similarity in meaning.")
    }
}

struct RelevanceBadge: View {
    let score: Float

    static func percent(_ score: Float) -> Int {
        Int((max(0, min(1, score)) * 100).rounded())
    }

    var body: some View {
        HStack(spacing: 5) {
            Capsule()
                .fill(.quaternary)
                .frame(width: 28, height: 4)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(tint)
                        .frame(width: 28 * CGFloat(max(0, min(1, score))), height: 4)
                }
            Text("\(Self.percent(score)) %")
                .font(.detail.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .help("Relevance (similarity to the query)")
        .accessibilityLabel("Relevance \(Self.percent(score)) percent")
    }

    private var tint: Color {
        switch score {
        case 0.6...: .green
        case 0.5..<0.6: .accentColor
        default: .secondary
        }
    }
}
