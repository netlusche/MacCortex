import AppKit
import SwiftUI

struct ChatView: View {
    @Environment(ChatController.self) private var chat
    @Environment(CollectionsController.self) private var collections
    @Environment(LargePreviewController.self) private var largePreview
    @Environment(SearchController.self) private var search
    @Environment(AppCoordinator.self) private var coordinator
    @FocusState private var inputFocused: Bool
    @AppStorage("chatHistoryVisible") private var isHistoryVisible = true

    var onShowDashboard: () -> Void

    private let examples = [
        String(localized: "Summarize the key points on a topic from my notes."),
        String(localized: "Which numbers or facts do my spreadsheets contain about …?"),
        String(localized: "What did I write down about …?")
    ]

    var body: some View {
        @Bindable var chat = chat

        HStack(spacing: 0) {
            if isHistoryVisible {
                ChatHistoryList()
                    .frame(width: 230)
                Divider()
            }
            conversation
        }
        .inspector(isPresented: $chat.isPreviewVisible) {
            DocumentPreview(
                target: chat.preview,
                placeholder: "Click a source to view it here.",
                headerAccessory: chat.preview.map { target in
                    AnyView(AddToCollectionMenu(
                        document: CollectionDocument(path: target.path, location: target.location, passage: target.passageText),
                        origin: .chat, style: .icon
                    ))
                },
                onEnlarge: {
                    guard let sequence = chat.previewSequence() else { return }
                    largePreview.present(sequence.targets, at: sequence.index, from: .chat, onMove: sequence.select)
                },
                onSimilar: { target in
                    search.showSimilar(to: target.path)
                    coordinator.show(.search)
                }
            )
                .inspectorColumnWidth(min: 280, ideal: 400, max: 800)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    ChatExportMenuItems(chatID: chat.currentChatID)
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .help("Export Chat")
                .disabled(chat.turns.isEmpty || chat.isRespondingHere)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    withAnimation { chat.isPreviewVisible.toggle() }
                } label: {
                    Label("Preview", systemImage: "sidebar.trailing")
                }
                .help(chat.isPreviewVisible ? String(localized: "Hide Preview") : String(localized: "Show Preview"))
                .disabled(chat.preview == nil)
            }
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    isHistoryVisible.toggle()
                } label: {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                .help(isHistoryVisible ? String(localized: "Hide History") : String(localized: "Show History"))
                Button("New Chat", systemImage: "square.and.pencil") {
                    chat.newChat()
                    inputFocused = true
                }
                .disabled(chat.turns.isEmpty)
                .help("New Chat")
            }
        }
        .task {
            if !chat.isLoaded { await chat.loadChats() }
        }
        .newCategoryPrompt(for: .chat)
        .onChange(of: chat.turns.count) { collections.dismissAddition(from: .chat) }
        .onChange(of: chat.currentChatID) { collections.dismissAddition(from: .chat) }
        .onAppear { inputFocused = true }
    }

    /// Der sichtbare Chat mit Eingabe. Alte Chats bleiben lesbar, auch ohne passenden Index.
    private var conversation: some View {
        VStack(spacing: 0) {
            mainContent
                .collectionAdditionNotice(for: .chat)

            Divider()
            notices
            inputBar
        }
    }

    /// Verlauf, leerer Zustand oder Hinweis auf einen fehlenden Index.
    @ViewBuilder
    private var mainContent: some View {
        if !chat.turns.isEmpty {
            transcript
        } else if chat.modelMismatch {
            ContentUnavailableView {
                Label("Index doesn’t match the embedding model", systemImage: "arrow.triangle.2.circlepath")
            } description: {
                Text("Rebuild the index in the overview with the selected model.")
            } actions: {
                Button("Go to Overview", action: onShowDashboard)
            }
        } else if !chat.hasIndex {
            ContentUnavailableView {
                Label("Nothing indexed yet", systemImage: "books.vertical")
            } description: {
                Text("Add a folder in the overview. Then you can ask questions about your documents here.")
            } actions: {
                Button("Go to Overview", action: onShowDashboard)
            }
        } else {
            emptyState
        }
    }

    // MARK: Hinweise über der Eingabe

    @ViewBuilder
    private var notices: some View {
        if let title = chat.respondingElsewhereTitle {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Answer in “\(title)” is still running.")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button("Show") {
                    if let id = chat.activeResponse?.chatID { Task { await chat.open(id) } }
                }
                .buttonStyle(.link)
                Button("Stop") { chat.stop() }
                    .buttonStyle(.link)
                Spacer(minLength: 0)
            }
            .font(.hint)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .frame(maxWidth: ContentWidth.reading)
            .frame(maxWidth: .infinity)
        } else if !chat.turns.isEmpty && !chat.canWrite {
            Text(chat.modelMismatch
                 ? String(localized: "To ask more, rebuild the index in the overview with the selected model.")
                 : String(localized: "To ask more, first index a folder in the overview."))
                .font(.hint)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .frame(maxWidth: ContentWidth.reading, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        if let notice = chat.scopeNotice {
            Label(notice, systemImage: "info.circle")
                .font(.hint)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .frame(maxWidth: ContentWidth.reading, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        if let file = chat.exportedFile {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("“\(file.lastPathComponent)” saved")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                }
                .buttonStyle(.link)
                Spacer(minLength: 0)
                Button {
                    chat.dismissExportNotice()
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close")
                .accessibilityLabel("Close")
            }
            .font(.hint)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .frame(maxWidth: ContentWidth.reading)
            .frame(maxWidth: .infinity)
        }
        if let error = chat.exportError {
            Label("Export failed: \(error)", systemImage: "exclamationmark.triangle")
                .font(.hint)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .frame(maxWidth: ContentWidth.reading, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        if let error = chat.storeError {
            Label("History could not be saved: \(error)", systemImage: "exclamationmark.triangle")
                .font(.hint)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .frame(maxWidth: ContentWidth.reading, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: Leerer Zustand

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text("Ask your documents")
                .font(.title3.weight(.semibold))
            Text(chat.scope.isAll
                 ? "Answers rely only on your indexed files – with source references.\nModel: \(chat.chatModelName.isEmpty ? "–" : chat.chatModelName)"
                 : "Answers rely only on “\(chat.scope.title)” – with source references.\nModel: \(chat.chatModelName.isEmpty ? "–" : chat.chatModelName)")
                .font(.hint)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            VStack(spacing: 6) {
                ForEach(examples, id: \.self) { example in
                    Button {
                        chat.input = example
                        inputFocused = true
                    } label: {
                        Text(example)
                            .font(.hint)
                            .frame(maxWidth: 420, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Verlauf

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(chat.turns) { turn in
                        if let change = chat.scopeChange(before: turn) {
                            ChatScopeChangeRow(scope: change.scope, isFirst: change.isFirst)
                        }
                        ChatTurnView(turn: turn)
                            .id(turn.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
                .frame(maxWidth: ContentWidth.reading)
                .frame(maxWidth: .infinity)
            }
            .id(chat.currentChatID)
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: chat.currentChatID) { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: chat.turns.last?.text) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: chat.turns.count) {
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    // MARK: Eingabe

    private var inputBar: some View {
        @Bindable var chat = chat

        return HStack(alignment: .bottom, spacing: 10) {
            // Bereich (Chip) und Eingabe teilen sich ein Feld: Man sieht beim Tippen, worauf sich die Frage stützt.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                ChatScopeChip()
                TextField("Ask your documents …", text: $chat.input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .lineLimit(1...6)
                    .focused($inputFocused)
                    .onSubmit { chat.send() }
                    .onKeyPress(.return, phases: .down) { press in
                        // ⇧⏎ = Zeilenumbruch an der Cursorposition (wie in gängigen KI-Chats); ⏎ allein sendet.
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                        return .handled
                    }
            }
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.separator.opacity(0.6))
                )
                .disabled(!chat.canWrite)

            if chat.isRespondingHere {
                Button {
                    chat.stop()
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 24))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Stop Answer")
                .accessibilityLabel("Stop Answer")
            } else {
                Button {
                    chat.send()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 24))
                }
                .buttonStyle(.plain)
                .foregroundStyle(chat.canSend ? Color.accentColor : Color.secondary)
                .disabled(!chat.canSend)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Send (⏎)")
                .accessibilityLabel("Send")
            }
        }
        // Gleicher Rand und gleiche Spalte wie der Verlauf – das Feld steht bündig unter den Antworten.
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .overlay(alignment: .bottomLeading) {
            Text("⏎ send · ⇧⏎ new line")
                .font(.badge)
                .foregroundStyle(.tertiary)
                .padding(.leading, 38)
                .padding(.bottom, 1)
                .opacity(chat.input.isEmpty ? 0 : 1)
        }
        .frame(maxWidth: ContentWidth.reading)
        .frame(maxWidth: .infinity)
    }
}
