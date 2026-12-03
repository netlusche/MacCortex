import SwiftUI

/// Label des Menüleisten-Symbols. Merkt sich nebenbei die Aktion zum Öffnen des Hauptfensters,
/// damit Hotkey und Menü es auch öffnen können, wenn es geschlossen ist.
struct MenuBarLabel: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: "brain")
            .onAppear {
                coordinator.registerOpenWindow { openWindow(id: "main") }
            }
    }
}

struct MenuBarContent: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(OllamaController.self) private var ollama
    @Environment(IndexingController.self) private var indexing
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Text(ollama.state.title)
        Text(indexSummary)

        Divider()

        Button(searchTitle) { coordinator.show(.search) }
        Button("Chat …") { coordinator.show(.chat) }
        Button("Overview") { coordinator.show(.dashboard) }

        Divider()

        if indexing.isSyncing {
            Button(syncProgressTitle) {}
                .disabled(true)
        } else {
            Button("Sync Now") { indexing.sync() }
                .disabled(!settings.hasEnabledFolders)
        }

        Divider()

        SettingsLink {
            Text("Settings …")
        }
        .keyboardShortcut(",")

        Button("Quit MacCortex") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var searchTitle: String {
        guard let shortcut = settings.hotKey.shortTitle else { return String(localized: "Search …") }
        return String(localized: "Search …  (\(shortcut))")
    }

    private var indexSummary: String {
        let files = indexing.stats.indexedFiles
        return files == 1 ? String(localized: "1 file indexed") : String(localized: "\(files.formatted()) files indexed")
    }

    private var syncProgressTitle: String {
        if case .indexing(let processed, let total, _) = indexing.activity, total > 0 {
            return String(localized: "Syncing … \(min(processed + 1, total)) of \(total)")
        }
        return String(localized: "Syncing …")
    }
}
