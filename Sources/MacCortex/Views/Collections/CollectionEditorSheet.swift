import SwiftUI

/// Anlegen oder Bearbeiten einer Themenmappe: Name und Thema.
struct CollectionEditorSheet: View {
    enum Mode {
        case create
        case edit
    }

    let mode: Mode
    var initialName = ""
    var initialTopic = ""
    var initialSearchFolders: [String] = []
    /// `searchFolders`: leer = ganzer Index.
    let onSave: (_ name: String, _ topic: String, _ searchFolders: [String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var topic = ""
    @State private var isRestricted = false
    @State private var searchFolders: [String] = []
    @FocusState private var topicFocused: Bool

    private var canSave: Bool {
        !topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !(isRestricted && searchFolders.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(mode == .create ? "Neue Themenmappe" : "Mappe bearbeiten")
                    .font(.title2.weight(.semibold))
                Text(mode == .create
                     ? "MacCortex schlägt passende Dokumente vor – du entscheidest, was in die Mappe kommt."
                     : "Ändert sich das Thema, sucht MacCortex gleich nach neuen passenden Dokumenten.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Worum geht es?")
                    .font(.headline)
                TextField("z. B. Agiles Projektmanagement, Scrum, Kanban, Retrospektiven", text: $topic, axis: .vertical)
                    .lineLimit(3...6)
                    .textFieldStyle(.roundedBorder)
                    .focused($topicFocused)
                Text("Mehrere Begriffe mit Komma trennen – MacCortex sucht nach jedem einzeln und nach allem zusammen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let hint = TopicHint.message(for: topic) {
                    Label {
                        Text(hint)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "lightbulb")
                            .foregroundStyle(.yellow)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                    .transition(.opacity)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Name")
                    .font(.headline)
                TextField(CollectionsController.resolvedName("", topic: topic), text: $name)
                    .textFieldStyle(.roundedBorder)
                Text("Optional – ohne Namen heißt die Mappe wie der erste Begriff.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            SearchScopeSection(isRestricted: $isRestricted, folders: $searchFolders)

            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(mode == .create ? "Dokumente suchen" : "Sichern") {
                    onSave(name, topic, isRestricted ? searchFolders : [])
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(!canSave)
            }
        }
        .padding(24)
        .frame(width: 480)
        .animation(.easeInOut(duration: 0.2), value: TopicHint.message(for: topic) == nil)
        .onAppear {
            name = initialName
            topic = initialTopic
            searchFolders = initialSearchFolders
            isRestricted = !initialSearchFolders.isEmpty
            topicFocused = true
        }
    }
}
