import AppKit
import SwiftUI

struct FoldersCard: View {
    @Environment(IndexingController.self) private var indexing
    @Environment(AppSettings.self) private var settings

    var body: some View {
        DashboardCard(title: "Ordner", systemImage: "folder") {
            Button("Ordner hinzufügen …", systemImage: "plus") { chooseFolders() }
                .buttonStyle(.borderless)
        } content: {
            if settings.folders.isEmpty {
                Text("Noch keine Ordner. Füge einen Ordner hinzu, um mit der Indexierung zu beginnen.")
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(settings.folders.enumerated()), id: \.element.id) { index, folder in
                        if index > 0 { Divider() }
                        FolderRow(folder: folder)
                    }
                }
            }

            Text("Ausgeschaltete oder entfernte Ordner werden beim nächsten Sync aus dem Index genommen. Deine Dateien bleiben unverändert.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Hinzufügen"
        panel.message = "Wähle Ordner, die MacCortex durchsuchen soll."
        guard panel.runModal() == .OK else { return }
        indexing.addFolders(panel.urls)
    }
}

private struct FolderRow: View {
    @Environment(IndexingController.self) private var indexing
    let folder: IndexedFolder

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { folder.isEnabled },
                set: { indexing.setFolder(folder, enabled: $0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()

            Image(systemName: folder.displayName == "iCloud Drive" ? "icloud" : "folder")
                .foregroundStyle(.secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(folder.displayName)
                    .foregroundStyle(folder.isEnabled ? .primary : .secondary)
                Text(folder.abbreviatedPath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            if !folder.isReachable {
                Label("Nicht erreichbar", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Menu {
                Button("Im Finder zeigen") { indexing.revealInFinder(folder.path) }
                    .disabled(!folder.isReachable)
                Divider()
                Button("Entfernen", role: .destructive) { indexing.removeFolder(folder) }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Im Finder zeigen") { indexing.revealInFinder(folder.path) }
            Button("Entfernen", role: .destructive) { indexing.removeFolder(folder) }
        }
    }
}
