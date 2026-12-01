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
        Button("Übersicht") { coordinator.show(.dashboard) }

        Divider()

        if indexing.isSyncing {
            Button(syncProgressTitle) {}
                .disabled(true)
        } else {
            Button("Jetzt synchronisieren") { indexing.sync() }
                .disabled(!settings.hasEnabledFolders)
        }

        Divider()

        SettingsLink {
            Text("Einstellungen …")
        }
        .keyboardShortcut(",")

        Button("MacCortex beenden") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var searchTitle: String {
        guard let shortcut = settings.hotKey.shortTitle else { return "Suchen …" }
        return "Suchen …  (\(shortcut))"
    }

    private var indexSummary: String {
        let files = indexing.stats.indexedFiles
        return files == 1 ? "1 Datei indexiert" : "\(files.formatted()) Dateien indexiert"
    }

    private var syncProgressTitle: String {
        if case .indexing(let processed, let total, _) = indexing.activity, total > 0 {
            return "Synchronisiere … \(min(processed + 1, total)) von \(total)"
        }
        return "Synchronisiere …"
    }
}
