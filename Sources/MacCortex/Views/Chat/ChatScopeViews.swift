import SwiftUI

/// Bereich des Chats links in der Eingabezeile: grau bei „Alle Dokumente“, hervorgehoben bei Ordner oder Mappe.
/// Das Menü bietet alle Dokumente, die Mappen, eine Ordnerauswahl und die zuletzt benutzten Bereiche.
struct ChatScopeChip: View {
    @Environment(ChatController.self) private var chat
    @Environment(CollectionsController.self) private var collections
    @Environment(AppSettings.self) private var settings

    private var scope: ChatScope { chat.scope }

    var body: some View {
        ScopeChip(
            title: scope.title, systemImage: scope.systemImage, isActive: !scope.isAll,
            help: helpText, clearHelp: String(localized: "Search all documents again"),
            accessibilityLabel: String(localized: "Search scope: \(scope.title)"),
            onClear: { chat.setScope(.all) }
        ) {
            menuContent
        }
        .task { if !collections.isLoaded { await collections.loadList() } }
    }

    private var helpText: String {
        switch scope {
        case .all:
            String(localized: "The chat searches all documents in the index. Click to limit it to a collection or folders.")
        case .folders(let folders):
            String(localized: "The chat only searches in: \(folders.map { ($0 as NSString).abbreviatingWithTildeInPath }.joined(separator: ", "))")
        case .collection(_, let name):
            String(localized: "The chat only searches the documents in the collection “\(name)”.")
        }
    }

    @ViewBuilder
    private var menuContent: some View {
        Button {
            chat.setScope(.all)
        } label: {
            if scope.isAll {
                Label("All Documents", systemImage: "checkmark")
            } else {
                Text("All Documents")
            }
        }

        if case .folders(let folders) = scope, folders.count > 1 {
            Divider()
            SelectedFoldersSection(
                folders: folders,
                onRemove: { chat.removeScopeFolder($0) },
                onOnly: { chat.setScope(.folders([$0])) }
            )
            Divider()
        }

        Menu("Collections") {
            ForEach(collections.summaries) { summary in
                let candidate = ChatScope.collection(id: summary.collection.id, name: summary.collection.name)
                Button {
                    chat.setScope(candidate)
                } label: {
                    if scope == candidate {
                        Label(summary.collection.name, systemImage: "checkmark")
                    } else {
                        Text(summary.collection.name)
                    }
                }
            }
        }
        .disabled(collections.summaries.isEmpty)

        // Ein Eintrag für den Finder-Dialog: bei Ordnern „hinzufügen“ (ergänzt), sonst „wählen“.
        if case .folders = scope {
            Button("Add Folders …", action: addFolders)
        } else {
            Button("Choose Folders …", action: chooseFolders)
        }

        let recent = settings.recentChatScopes.filter { $0 != scope }
        if !recent.isEmpty {
            Divider()
            Section("Recently Used") {
                ForEach(recent, id: \.self) { candidate in
                    Button {
                        chat.setScope(candidate)
                    } label: {
                        Label(candidate.title, systemImage: candidate.systemImage)
                    }
                }
            }
        }
    }

    private func addFolders() {
        guard let choice = ScopeFolders.choose(
            message: String(localized: "Choose folders to add to the selection."),
            roots: ScopeFolders.indexedRoots(settings)
        ) else { return }
        chat.addScopeFolders(choice.accepted, rejected: choice.rejected)
    }

    private func chooseFolders() {
        guard let choice = ScopeFolders.choose(
            message: String(localized: "Choose folders from your index for the chat to search."),
            roots: ScopeFolders.indexedRoots(settings)
        ) else { return }
        chat.reportRejectedFolders(choice.rejected)
        let folders = CollectionFolders.withoutNested(choice.accepted)
        if !folders.isEmpty { chat.setScope(.folders(folders)) }
    }
}

/// Dezente Zeile im Verlauf, wo sich der Bereich ändert: „Ab hier: nur Mappe ‚Scrum‘“.
struct ChatScopeChangeRow: View {
    let scope: ChatScope
    let isFirst: Bool

    var body: some View {
        HStack(spacing: 8) {
            line
            Label(text, systemImage: scope.systemImage)
                .font(.badge)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            line
        }
        .accessibilityElement(children: .combine)
    }

    private var line: some View {
        Rectangle().fill(.quaternary).frame(height: 1)
    }

    private var text: String {
        if scope.isAll { return String(localized: "From here: all documents") }
        return isFirst
            ? String(localized: "Only “\(scope.title)”")
            : String(localized: "From here: only “\(scope.title)”")
    }
}
