import AppKit
import SwiftUI

struct FoldersCard: View {
    @Environment(IndexingController.self) private var indexing
    @Environment(AppSettings.self) private var settings

    var body: some View {
        DashboardCard(title: "Folders", systemImage: "folder") {
            Button("Add Folder …", systemImage: "plus") { chooseFolders() }
                .buttonStyle(.borderless)
        } content: {
            if settings.folders.isEmpty {
                Text("No folders yet. Add a folder to start indexing.")
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(settings.folders.enumerated()), id: \.element.id) { index, folder in
                        if index > 0 { Divider() }
                        FolderRow(folder: folder)
                    }
                }
            }

            Text("Folders that are turned off or removed are taken out of the index at the next sync. Your files remain unchanged.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Add")
        panel.message = String(localized: "Choose folders for MacCortex to search.")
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
                Label("Not Reachable", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            Menu {
                Button("Show in Finder") { indexing.revealInFinder(folder.path) }
                    .disabled(!folder.isReachable)
                Divider()
                Button("Remove", role: .destructive) { indexing.removeFolder(folder) }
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
            Button("Show in Finder") { indexing.revealInFinder(folder.path) }
            Button("Remove", role: .destructive) { indexing.removeFolder(folder) }
        }
    }
}
