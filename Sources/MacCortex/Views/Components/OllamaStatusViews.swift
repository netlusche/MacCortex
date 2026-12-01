import SwiftUI

/// Kleiner farbiger Statuspunkt.
struct StatusDot: View {
    let state: OllamaConnectionState

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch state {
        case .connected: .green
        case .starting, .unknown: .yellow
        case .unreachable, .notInstalled: .secondary
        }
    }
}

/// Statusanzeige für die Toolbar.
struct OllamaStatusBadge: View {
    @Environment(OllamaController.self) private var ollama

    var body: some View {
        HStack(spacing: 6) {
            StatusDot(state: ollama.state)
            Text(shortTitle)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
        .help(ollama.state.title)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(ollama.state.title)
    }

    private var shortTitle: String {
        switch ollama.state {
        case .connected: "Ollama"
        case .starting: "Startet …"
        case .unknown: "Prüfe …"
        case .unreachable: "Offline"
        case .notInstalled: "Fehlt"
        }
    }
}

/// Auswahl des Chat-Modells in der Toolbar.
struct ChatModelPicker: View {
    @Environment(OllamaController.self) private var ollama
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings

        Picker("Chat-Modell", selection: $settings.chatModel) {
            if ollama.chatModels.isEmpty {
                Text("Kein Modell").tag(settings.chatModel)
            }
            ForEach(ollama.chatModels) { model in
                Text(model.displayName).tag(model.name)
            }
        }
        .pickerStyle(.menu)
        .frame(minWidth: 160)
        .disabled(ollama.chatModels.isEmpty)
        .help("Modell für den Chat")
    }
}
