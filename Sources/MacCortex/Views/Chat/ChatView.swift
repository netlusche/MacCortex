import AppKit
import SwiftUI

struct ChatView: View {
    @Environment(ChatController.self) private var chat
    @FocusState private var inputFocused: Bool
    @AppStorage("chatHistoryVisible") private var isHistoryVisible = true

    var onShowDashboard: () -> Void

    private let examples = [
        "Fasse die wichtigsten Punkte zu einem Thema aus meinen Notizen zusammen.",
        "Welche Zahlen oder Fakten stehen in meinen Tabellen zu …?",
        "Was habe ich mir zu … aufgeschrieben?"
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
            DocumentPreview(target: chat.preview, placeholder: "Klicke auf eine Quelle, um sie hier anzusehen.")
                .inspectorColumnWidth(min: 280, ideal: 400, max: 800)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    withAnimation { chat.isPreviewVisible.toggle() }
                } label: {
                    Label("Vorschau", systemImage: "sidebar.trailing")
                }
                .help(chat.isPreviewVisible ? "Vorschau ausblenden" : "Vorschau einblenden")
                .disabled(chat.preview == nil)
            }
            ToolbarItemGroup(placement: .navigation) {
                Button {
                    isHistoryVisible.toggle()
                } label: {
                    Label("Verlauf", systemImage: "clock.arrow.circlepath")
                }
                .help(isHistoryVisible ? "Verlauf ausblenden" : "Verlauf einblenden")
                Button("Neuer Chat", systemImage: "square.and.pencil") {
                    chat.newChat()
                    inputFocused = true
                }
                .disabled(chat.turns.isEmpty)
                .help("Neuer Chat")
            }
        }
        .task {
            if !chat.isLoaded { await chat.loadChats() }
        }
        .onAppear { inputFocused = true }
    }

    /// Der sichtbare Chat mit Eingabe. Alte Chats bleiben lesbar, auch ohne passenden Index.
    private var conversation: some View {
        VStack(spacing: 0) {
            if !chat.turns.isEmpty {
                transcript
            } else if chat.modelMismatch {
                ContentUnavailableView {
                    Label("Index passt nicht zum Embedding-Modell", systemImage: "arrow.triangle.2.circlepath")
                } description: {
                    Text("Baue den Index in der Übersicht mit dem gewählten Modell neu auf.")
                } actions: {
                    Button("Zur Übersicht", action: onShowDashboard)
                }
            } else if !chat.hasIndex {
                ContentUnavailableView {
                    Label("Noch nichts indexiert", systemImage: "books.vertical")
                } description: {
                    Text("Füge in der Übersicht einen Ordner hinzu. Danach kannst du hier Fragen zu deinen Dokumenten stellen.")
                } actions: {
                    Button("Zur Übersicht", action: onShowDashboard)
                }
            } else {
                emptyState
            }

            Divider()
            notices
            inputBar
        }
    }

    // MARK: Hinweise über der Eingabe

    @ViewBuilder
    private var notices: some View {
        if let title = chat.respondingElsewhereTitle {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Antwort in „\(title)“ läuft noch.")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button("Anzeigen") {
                    if let id = chat.activeResponse?.chatID { Task { await chat.open(id) } }
                }
                .buttonStyle(.link)
                Button("Stoppen") { chat.stop() }
                    .buttonStyle(.link)
                Spacer(minLength: 0)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .frame(maxWidth: ContentWidth.reading)
            .frame(maxWidth: .infinity)
        } else if !chat.turns.isEmpty && !chat.canWrite {
            Text(chat.modelMismatch
                 ? "Zum Weiterfragen den Index in der Übersicht mit dem gewählten Modell neu aufbauen."
                 : "Zum Weiterfragen zuerst in der Übersicht einen Ordner indexieren.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .frame(maxWidth: ContentWidth.reading, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        if let error = chat.storeError {
            Label("Verlauf konnte nicht gespeichert werden: \(error)", systemImage: "exclamationmark.triangle")
                .font(.callout)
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
            Text("Frag deine Dokumente")
                .font(.title3.weight(.semibold))
            Text("Antworten stützen sich nur auf deine indexierten Dateien – mit Quellenangaben.\nModell: \(chat.chatModelName.isEmpty ? "–" : chat.chatModelName)")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            VStack(spacing: 6) {
                ForEach(examples, id: \.self) { example in
                    Button {
                        chat.input = example
                        inputFocused = true
                    } label: {
                        Text(example)
                            .font(.callout)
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
            TextField("Frag deine Dokumente …", text: $chat.input, axis: .vertical)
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
                .help("Antwort abbrechen")
                .accessibilityLabel("Antwort abbrechen")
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
                .help("Senden (⏎)")
                .accessibilityLabel("Senden")
            }
        }
        // Gleicher Rand und gleiche Spalte wie der Verlauf – das Feld steht bündig unter den Antworten.
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .overlay(alignment: .bottomLeading) {
            Text("⏎ senden · ⇧⏎ neue Zeile")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.leading, 38)
                .padding(.bottom, 1)
                .opacity(chat.input.isEmpty ? 0 : 1)
        }
        .frame(maxWidth: ContentWidth.reading)
        .frame(maxWidth: .infinity)
    }
}
