import AppKit
import SwiftUI

@main
struct MacCortexApp: App {
    @State private var settings: AppSettings
    @State private var ollama: OllamaController

    init() {
        // Sorgt auch bei `swift run` (ohne App-Bundle) für ein normales Fenster mit Dock-Icon.
        NSApplication.shared.setActivationPolicy(.regular)

        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _ollama = State(initialValue: OllamaController(settings: settings))
    }

    var body: some Scene {
        Window("MacCortex", id: "main") {
            ContentView()
                .environment(settings)
                .environment(ollama)
                .task { await ollama.start() }
        }
        .defaultSize(width: 980, height: 660)
        .windowToolbarStyle(.unified)

        Settings {
            SettingsView()
                .environment(settings)
                .environment(ollama)
        }
    }
}
