import SwiftUI

/// Verlaufsspalte links im Chat: Suchfeld, angepinnte Chats oben, darunter nach Zeit gruppiert.
/// Mit ⌘/⇧-Klick lassen sich mehrere Chats auswählen; Aktionen gelten dann für die ganze Auswahl.
struct ChatHistoryList: View {
    @Environment(ChatController.self) private var chat
    @State private var renaming: ChatSummary?
    @State private var renameText = ""
    @State private var deleting: [ChatSummary] = []
    @State private var query = ""
    /// Treffer der Suche; `nil` = keine Suche aktiv.
    @State private var matches: Set<UUID>?

    private var visibleChats: [ChatSummary] {
        guard let matches else { return chat.chats }
        return chat.chats.filter { matches.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !chat.chats.isEmpty {
                searchField
            }
            if !chat.savesChats {
                Label("Neue Chats werden nicht gespeichert.", systemImage: "nosign")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .help("Einstellungen → Chat-Verlauf → Chats speichern")
            }
            if chat.chats.isEmpty {
                placeholder(title: "Noch keine Chats", text: chat.savesChats ? "Deine Chats werden hier gespeichert." : nil)
            } else if visibleChats.isEmpty && matches != nil {
                placeholder(title: "Keine Treffer", text: "Kein Chat enthält „\(query.trimmingCharacters(in: .whitespaces))“.")
            } else {
                list
            }
        }
        // Erneut suchen, wenn sich die Anfrage oder die Zahl der Chats ändert; kurz warten beim Tippen.
        .task(id: "\(query)|\(chat.chats.count)") {
            guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
                matches = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            matches = await chat.search(query)
        }
        .alert("Chat umbenennen", isPresented: isPresented($renaming), presenting: renaming) { summary in
            TextField("Titel", text: $renameText)
            Button("Umbenennen") {
                Task { await chat.rename(summary.id, to: renameText) }
            }
            .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Abbrechen", role: .cancel) {}
        }
        .confirmationDialog(
            deleteTitle,
            isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } }),
            presenting: deleting
        ) { summaries in
            Button(summaries.count == 1 ? "Chat löschen" : "\(summaries.count) Chats löschen", role: .destructive) {
                Task { await chat.delete(Set(summaries.map(\.id))) }
            }
        } message: { summaries in
            Text(summaries.count == 1
                 ? "Der Chat wird endgültig gelöscht. Deine Dateien bleiben unverändert."
                 : "Die Chats werden endgültig gelöscht. Deine Dateien bleiben unverändert.")
        }
    }

    // MARK: Suche

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Chats durchsuchen", text: $query)
                .textFieldStyle(.plain)
                .onExitCommand { query = "" }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Suche löschen")
                .accessibilityLabel("Suche löschen")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.separator.opacity(0.6)))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func placeholder(title: String, text: String?) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.callout.weight(.medium))
            if let text {
                Text(text)
                    .font(.callout)
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(.secondary)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Liste

    private var deleteTitle: String {
        deleting.count == 1 ? "„\(deleting[0].title)“ löschen?" : "\(deleting.count) Chats löschen?"
    }

    private var list: some View {
        let pinned = visibleChats.filter(\.isPinned)
        let groups = Dictionary(grouping: visibleChats.filter { !$0.isPinned }) { ChatDateGroup.of($0.updatedAt) }

        return List(selection: Binding(get: { chat.selection }, set: { chat.select($0) })) {
            if !pinned.isEmpty {
                Section {
                    ForEach(pinned) { row($0) }
                } header: {
                    Label("Angepinnt", systemImage: "pin.fill")
                }
            }
            ForEach(groups.keys.sorted(), id: \.self) { group in
                Section(group.title) {
                    ForEach(groups[group] ?? []) { row($0) }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            if chat.selection.count > 1 {
                Text("\(chat.selection.count) ausgewählt")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
            }
        }
        .onDeleteCommand {
            let selected = chat.selectedChats
            if !selected.isEmpty { deleting = selected }
        }
    }

    private func row(_ summary: ChatSummary) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.title)
                    .lineLimit(2)
                Text(Self.dateText(summary.updatedAt, dayInHeader: !summary.isPinned))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if chat.activeResponse?.chatID == summary.id {
                ProgressView()
                    .controlSize(.small)
                    .help("Antwort läuft")
                    .accessibilityLabel("Antwort läuft")
            }
            Menu {
                actions(for: summary)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Anpinnen, umbenennen oder löschen")
            .accessibilityLabel("Aktionen für „\(summary.title)“")
        }
        .padding(.vertical, 2)
        .tag(summary.id)
        .contextMenu { actions(for: summary) }
    }

    /// Gilt für die ganze Auswahl, wenn der Chat dazugehört – sonst nur für ihn.
    @ViewBuilder
    private func actions(for summary: ChatSummary) -> some View {
        let targets = chat.targets(for: summary)
        let ids = Set(targets.map(\.id))
        let allPinned = targets.allSatisfy(\.isPinned)

        Button(allPinned ? "Lösen" : "Anpinnen") {
            Task { await chat.setPinned(!allPinned, ids: ids) }
        }
        if targets.count == 1 {
            Button("Umbenennen …") {
                renameText = summary.title
                renaming = summary
            }
        }
        Divider()
        Button(targets.count == 1 ? "Löschen …" : "\(targets.count) Chats löschen …", role: .destructive) {
            deleting = targets
        }
    }

    private func isPresented(_ item: Binding<ChatSummary?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }

    /// Heute: Uhrzeit · gestern ebenso, wenn die Abschnittsüberschrift den Tag nennt · sonst Datum.
    static func dateText(_ date: Date, dayInHeader: Bool) -> String {
        Calendar.current.isDateInToday(date) || (dayInHeader && Calendar.current.isDateInYesterday(date))
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .omitted)
    }
}
