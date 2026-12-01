import AppKit
import SwiftUI

@main
struct MacCortexApp: App {
    @State private var settings: AppSettings
    @State private var ollama: OllamaController
    @State private var indexing: IndexingController
    @State private var search: SearchController
    @State private var chat: ChatController

    init() {
        // Sorgt auch bei `swift run` (ohne App-Bundle) für ein normales Fenster mit Dock-Icon.
        NSApplication.shared.setActivationPolicy(.regular)

        let settings = AppSettings()
        let ollama = OllamaController(settings: settings)
        let indexing = IndexingController(settings: settings, ollama: ollama)
        let search = SearchController(settings: settings, ollama: ollama, indexing: indexing)
        indexing.onIndexChanged = { [weak search] in search?.reloadIndex() }

        _settings = State(initialValue: settings)
        _ollama = State(initialValue: ollama)
        _indexing = State(initialValue: indexing)
        _search = State(initialValue: search)
        _chat = State(initialValue: ChatController(settings: settings, ollama: ollama, indexing: indexing, search: search))
    }

    var body: some Scene {
        Window("MacCortex", id: "main") {
            ContentView()
                .environment(settings)
                .environment(ollama)
                .environment(indexing)
                .environment(search)
                .environment(chat)
                .task {
                    search.reloadIndex()
                    await ollama.start()
                    await indexing.start()
                }
        }
        .defaultSize(width: 980, height: 700)
        .windowToolbarStyle(.unified)

        Settings {
            SettingsView()
                .environment(settings)
                .environment(ollama)
                .environment(indexing)
        }
    }
}
