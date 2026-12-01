import AppKit
import SwiftUI

struct ChatTurnView: View {
    @Environment(ChatController.self) private var chat
    let turn: ChatTurn

    var body: some View {
        switch turn.role {
        case .user:
            HStack {
                Spacer(minLength: 80)
                Text(turn.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        case .assistant:
            assistant
        }
    }

    private var assistant: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "brain")
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 10) {
                status
                if !turn.text.isEmpty {
                    Text(renderedAnswer)
                        .textSelection(.enabled)
                        .foregroundStyle(turn.state == .noSources ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .environment(\.openURL, OpenURLAction { url in
                            chat.handleSourceLink(url, in: turn.id) ? .handled : .systemAction
                        })
                }
                if case .failed(let message) = turn.state {
                    NoticeRow(systemImage: "exclamationmark.triangle", tint: .orange, text: message)
                }
                if turn.state == .stopped {
                    Text("Abgebrochen")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !turn.sources.isEmpty && turn.state != .retrieving {
                    SourceList(sources: turn.sources, cited: ChatPrompt.citedNumbers(in: turn.text), isFinal: !turn.isInProgress)
                }
            }
            Spacer(minLength: 40)
        }
    }

    @ViewBuilder
    private var status: some View {
        switch turn.state {
        case .retrieving:
            Label("Suche passende Stellen …", systemImage: "magnifyingglass")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .generating where turn.text.isEmpty:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Formuliere Antwort aus \(turn.sources.count) Quellen …")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        default:
            EmptyView()
        }
    }

    /// Markdown (inline) mit klickbaren Quellenverweisen; während des Streamings mit Schreibmarke.
    private var renderedAnswer: AttributedString {
        let valid = Set(turn.sources.map(\.number))
        var markdown = ChatPrompt.linkifiedMarkdown(ChatPrompt.displayMarkdown(turn.text), validNumbers: valid)
        if turn.state == .generating { markdown += " ▍" }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(turn.text)
    }
}

private struct SourceList: View {
    @Environment(ChatController.self) private var chat
    let sources: [ChatSource]
    let cited: Set<Int>
    let isFinal: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Quellen")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(groups, id: \.path) { group in
                SourceFileGroup(sources: group.sources, cited: cited, isFinal: isFinal)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// Quellen nach Datei, in der Reihenfolge ihrer besten Quelle.
    private var groups: [(path: String, sources: [ChatSource])] {
        var order: [String] = []
        var byPath: [String: [ChatSource]] = [:]
        for source in sources {
            if byPath[source.path] == nil { order.append(source.path) }
            byPath[source.path, default: []].append(source)
        }
        return order.map { ($0, byPath[$0] ?? []) }
    }
}

/// Eine Datei mit ihren Fundstellen als Plaketten.
private struct SourceFileGroup: View {
    @Environment(ChatController.self) private var chat
    let sources: [ChatSource]
    let cited: Set<Int>
    let isFinal: Bool

    private var first: ChatSource { sources[0] }
    private var anyCited: Bool { sources.contains { cited.contains($0.number) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                chat.revealSource(first)
            } label: {
                HStack(spacing: 6) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: first.path))
                        .resizable()
                        .frame(width: 14, height: 14)
                    Text(first.fileName)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Im Finder anzeigen")
            .opacity(isFinal && !anyCited ? 0.55 : 1)

            FlowLayout(spacing: 4, lineSpacing: 4) {
                ForEach(sources) { source in
                    SourceChip(source: source, isCited: cited.contains(source.number), isFinal: isFinal)
                }
            }
            .padding(.leading, 20)
        }
        .contextMenu {
            Button("Öffnen") { chat.openSource(first) }
            Button("Im Finder anzeigen") { chat.revealSource(first) }
        }
    }
}

private struct SourceChip: View {
    @Environment(ChatController.self) private var chat
    let source: ChatSource
    let isCited: Bool
    let isFinal: Bool

    var body: some View {
        Button {
            chat.revealSource(source)
        } label: {
            HStack(spacing: 3) {
                Text("[\(source.number)]")
                    .monospacedDigit()
                    .fontWeight(.semibold)
                if let location = source.location {
                    Text(location)
                        .lineLimit(1)
                }
            }
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule().fill(isCited ? AnyShapeStyle(Color.accentColor.opacity(0.15)) : AnyShapeStyle(.quaternary))
            )
            .foregroundStyle(isCited ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isFinal && !isCited ? 0.6 : 1)
        .help(String(source.text.prefix(300)))
    }
}
