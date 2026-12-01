import AppKit
import SwiftUI

struct SearchResultRow: View {
    @Environment(SearchController.self) private var search
    @State private var showMore = false

    let result: DocumentResult
    let terms: [String]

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
                    if result.best.isKeywordMatch {
                        KeywordBadge()
                    }
                    RelevanceBadge(score: result.score)
                }

                Text(result.folderPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                PassageView(passage: result.best, terms: terms, lineLimit: 3)
                    .padding(.top, 2)

                if !result.more.isEmpty {
                    // Eigener Button statt DisclosureGroup: In einer Liste mit Auswahl
                    // fängt sonst die Zeile den Klick ab (und ein Doppelklick öffnet das Dokument).
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showMore.toggle() }
                    } label: {
                        Label(moreTitle, systemImage: showMore ? "chevron.down" : "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .padding(.top, 2)

                    if showMore {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(result.more) { passage in
                                PassageView(passage: passage, terms: terms, lineLimit: 2, showsScore: true)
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
            .help("Im Finder anzeigen (⌘⏎)")
            .accessibilityLabel("Im Finder anzeigen")
        }
        .padding(.vertical, 6)
    }

    private var moreTitle: String {
        if showMore { return "Weitere Stellen ausblenden" }
        return result.more.count == 1 ? "1 weitere Stelle anzeigen" : "\(result.more.count) weitere Stellen anzeigen"
    }
}

private struct PassageView: View {
    let passage: SearchPassage
    let terms: [String]
    let lineLimit: Int
    var showsScore = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if let location = passage.location {
                    Text(location)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                }
                if showsScore {
                    Text("\(RelevanceBadge.percent(passage.score)) %")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            Text(SnippetBuilder.highlighted(SnippetBuilder.snippet(from: passage.text, terms: terms), terms: terms))
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Kennzeichnet Treffer, die die Suchbegriffe wörtlich enthalten.
struct KeywordBadge: View {
    var body: some View {
        Text("wörtlich")
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(.secondary)
            .overlay(Capsule().strokeBorder(.tertiary))
            .help("Enthält die Suchbegriffe wörtlich – deshalb weit oben, auch bei niedrigerer Bedeutungs-Ähnlichkeit.")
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
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .help("Relevanz (Ähnlichkeit zur Anfrage)")
        .accessibilityLabel("Relevanz \(Self.percent(score)) Prozent")
    }

    private var tint: Color {
        switch score {
        case 0.6...: .green
        case 0.5..<0.6: .accentColor
        default: .secondary
        }
    }
}
