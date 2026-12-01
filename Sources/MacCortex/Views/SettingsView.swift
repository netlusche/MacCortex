import SwiftUI

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(OllamaController.self) private var ollama
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(LoginItem.self) private var loginItem
    @State private var exclusionsText = ""

    var body: some View {
        @Bindable var settings = settings

        Form {
            Section("Allgemein") {
                Picker("Kurzbefehl für die Suche", selection: $settings.hotKey) {
                    ForEach(HotKeyShortcut.allCases) { shortcut in
                        Text(shortcut.title).tag(shortcut)
                    }
                }
                .onChange(of: settings.hotKey) { coordinator.applyHotKey() }

                if SystemShortcuts.conflict(for: settings.hotKey) {
                    Label("Dieses Kürzel ist auf deinem Mac bereits mit einem Systemkurzbefehl belegt (Systemeinstellungen → Tastatur → Tastaturkurzbefehle).", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                } else if !coordinator.hotKeyRegistered {
                    Label("Das Kürzel konnte nicht registriert werden – vermutlich nutzt eine andere App es bereits.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }

                Text("Auch andere Apps (z. B. Gemini, Raycast, Alfred) können dasselbe Kürzel belegen. Reagiert es nicht, wähle ein anderes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Beim Anmelden starten", isOn: Binding(
                    get: { loginItem.isEnabled || loginItem.needsApproval },
                    set: { loginItem.setEnabled($0) }
                ))

                if loginItem.needsApproval {
                    HStack {
                        Text("macOS muss den Start noch erlauben.")
                        Spacer()
                        Button("Anmeldeobjekte öffnen") { loginItem.openSystemSettings() }
                    }
                    .font(.callout)
                }
                if let error = loginItem.lastError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                if loginItem.isRunningFromBuildFolder {
                    Text("Tipp: Für den Start bei Anmeldung MacCortex mit „scripts/build-app.sh --install“ nach ~/Applications installieren und von dort starten.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Toggle("Im Dock anzeigen", isOn: $settings.showInDock)
                    .onChange(of: settings.showInDock) { coordinator.applyDockPolicy() }

                Text("Beim Start per Anmeldung öffnet MacCortex kein Fenster und startet Ollama nicht – erst wenn du suchst oder chattest. Das Menüleisten-Symbol bleibt immer sichtbar.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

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
        .onAppear {
            exclusionsText = settings.excludedFolderNames.joined(separator: ", ")
            loginItem.refresh()
        }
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
