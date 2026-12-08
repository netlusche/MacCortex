import AppKit
import SwiftUI

struct SearchResultRow: View {
    @Environment(SearchController.self) private var search
    @State private var showMore = false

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
                        if result.best.isKeywordMatch {
                            KeywordBadge()
                        }
                        RelevanceBadge(score: result.score)
                    }
                }

                folderLine
                    .font(.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                PassageView(passage: result.best, terms: terms, lineLimit: 3, isPreviewed: previewedPassageID == result.best.id)
                    .padding(.top, 2)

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
