import SwiftUI

struct OllamaCard: View {
    @Environment(OllamaController.self) private var ollama
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings

        DashboardCard(title: "Ollama", systemImage: "cpu") {
            HStack(alignment: .firstTextBaseline) {
                StatusDot(state: ollama.state)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ollama.state.title)
                        .font(.headline)
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer()
                actionButton
            }

            if let error = ollama.lastError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            Divider()

            LabeledContent("Embedding Model") {
                if ollama.embeddingModels.isEmpty {
                    Text(ollama.state.isConnected ? String(localized: "No embedding model installed") : "–")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Embedding Model", selection: $settings.embeddingModel) {
                        ForEach(ollama.embeddingModels) { model in
                            Text(model.displayName).tag(model.name)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            if ollama.isPreferredEmbeddingModelMissing {
                HintRow(
                    text: String(localized: "Recommended for multilingual documents: bge-m3"),
                    command: "ollama pull bge-m3"
                )
            }

            LabeledContent("Installed Models") {
                Text(modelSummary)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var subtitle: String {
        switch ollama.state {
        case .connected(let version):
            String(localized: "Version \(version) · \(settings.ollamaBaseURL.absoluteString)")
        case .notInstalled:
            String(localized: "The Ollama app was not found in /Applications.")
        case .starting:
            String(localized: "The Ollama app is opening in the background.")
        default:
            settings.ollamaBaseURL.absoluteString
        }
    }

    private var modelSummary: String {
        guard ollama.state.isConnected else { return "–" }
        return String(localized: "\(ollama.chatModels.count) chat · \(ollama.embeddingModels.count) embedding")
    }

    @ViewBuilder
    private var actionButton: some View {
        switch ollama.state {
        case .unreachable where ollama.canLaunch:
            Button("Start Ollama") {
                Task { await ollama.launchOllama() }
            }
        case .starting:
            ProgressView().controlSize(.small)
        case .connected:
            Button {
                Task { await ollama.reloadModels() }
            } label: {
                Label("Refresh Models", systemImage: "arrow.clockwise")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Reload model list")
        default:
            EmptyView()
        }
    }
}

private struct HintRow: View {
    let text: String
    let command: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lightbulb")
                .foregroundStyle(.yellow)
            Text(text)
            Spacer()
            Text(command)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy command")
        }
        .font(.callout)
    }
}
