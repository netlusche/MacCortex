import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(OllamaController.self) private var ollama

    var body: some View {
        @Bindable var settings = settings

        Form {
            Section("Ollama") {
                TextField("Adresse", text: $settings.ollamaBaseURLString, prompt: Text("http://localhost:11434"))
                    .onSubmit { Task { await ollama.refreshStatus() } }

                Toggle("Ollama bei Bedarf automatisch starten", isOn: $settings.autoStartOllama)
                    .disabled(!ollama.canLaunch)

                Text("Startet die Ollama-App beim Öffnen von MacCortex oder wenn du suchst, chattest oder synchronisierst – nie im Hintergrund. MacCortex beendet Ollama nicht.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
