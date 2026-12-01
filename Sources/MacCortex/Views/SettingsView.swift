import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(OllamaController.self) private var ollama
    @State private var exclusionsText = ""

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

            Section("Indexierung") {
                TextField("Ausgeschlossene Ordner", text: $exclusionsText, prompt: Text("node_modules, DerivedData"))
                    .onSubmit(applyExclusions)

                Stepper(value: $settings.maxFileSizeMB, in: 5...500, step: 5) {
                    LabeledContent("Maximale Dateigröße", value: "\(settings.maxFileSizeMB) MB")
                }

                Text("Ordnernamen durch Komma trennen und mit ⏎ bestätigen. Versteckte Dateien und Office-Sperrdateien werden immer übersprungen. Änderungen gelten ab dem nächsten Sync.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { exclusionsText = settings.excludedFolderNames.joined(separator: ", ") }
        .onDisappear(perform: applyExclusions)
    }

    private func applyExclusions() {
        let names = exclusionsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var unique: [String] = []
        for name in names where !unique.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            unique.append(name)
        }
        if unique != settings.excludedFolderNames {
            settings.excludedFolderNames = unique
        }
        exclusionsText = unique.joined(separator: ", ")
    }
}
