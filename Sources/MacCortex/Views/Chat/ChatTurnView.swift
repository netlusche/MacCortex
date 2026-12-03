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
                    // Ohne Quellen: fester Hinweis in der aktuellen Sprache (auch für ältere Chats).
                    Text(turn.state == .noSources ? AttributedString(ChatPrompt.noSourcesAnswer) : renderedAnswer)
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
                    Text("Stopped")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !turn.sources.isEmpty && turn.state != .retrieving {
                    SourceList(turnID: turn.id, sources: turn.sources, cited: ChatPrompt.citedNumbers(in: turn.text), isFinal: !turn.isInProgress)
                }
            }
            Spacer(minLength: 40)
        }
    }

    @ViewBuilder
    private var status: some View {
        switch turn.state {
        case .retrieving:
            Label("Searching for matching passages …", systemImage: "magnifyingglass")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .generating where turn.text.isEmpty:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Writing answer from \(turn.sources.count) sources …")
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
        var markdown = ChatPrompt.linkifiedMarkdown(ChatPrompt.displayMarkdown(turn.text), validNumbers: valid, turnID: turn.id)
        if turn.state == .generating { markdown += " ▍" }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(turn.text)
    }
}

private struct SourceList: View {
    let turnID: ChatTurn.ID
    let sources: [ChatSource]
    let cited: Set<Int>
    let isFinal: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Sources")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(groups, id: \.path) { group in
                SourceFileGroup(turnID: turnID, sources: group.sources, cited: cited, isFinal: isFinal)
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
    let turnID: ChatTurn.ID
    let sources: [ChatSource]
    let cited: Set<Int>
    let isFinal: Bool

    private var first: ChatSource { sources[0] }
    private var anyCited: Bool { sources.contains { cited.contains($0.number) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                chat.showPreview(first, in: turnID)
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
            .help("Show in Preview")
            .opacity(isFinal && !anyCited ? 0.55 : 1)

            FlowLayout(spacing: 4, lineSpacing: 4) {
                ForEach(sources) { source in
                    SourceChip(turnID: turnID, source: source, isCited: cited.contains(source.number), isFinal: isFinal)
                }
            }
            .padding(.leading, 20)
        }
        .contextMenu {
            Button("Show in Preview") { chat.showPreview(first, in: turnID) }
            Button("Open") { chat.openSource(first) }
            Button("Reveal in Finder") { chat.revealSource(first) }
        }
    }
}

private struct SourceChip: View {
    @Environment(ChatController.self) private var chat
    let turnID: ChatTurn.ID
    let source: ChatSource
    let isCited: Bool
    let isFinal: Bool

    var body: some View {
        Button {
            chat.showPreview(source, in: turnID)
        } label: {
            HStack(spacing: 3) {
                Text("[\(source.number)]")
                    .monospacedDigit()
                    .fontWeight(.semibold)
                if let location = source.location {
                    Text(PassageLocation.displayName(location))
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
            .overlay(Capsule().strokeBorder(Color.accentColor, lineWidth: isPreviewed ? 1 : 0))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isFinal && !isCited && !isPreviewed ? 0.6 : 1)
        .help(String(source.text.prefix(300)))
    }

    private var isPreviewed: Bool {
        chat.isPreviewVisible && chat.previewedSource == .init(turnID: turnID, number: source.number)
    }
}
