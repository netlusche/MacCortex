import SwiftUI

struct IndexCard: View {
    @Environment(IndexingController.self) private var indexing
    @Environment(AppSettings.self) private var settings
    @State private var confirmReset = false

    var body: some View {
        DashboardCard(title: "Wissensindex", systemImage: "books.vertical") {
            Menu {
                Button("Index zurücksetzen …", role: .destructive) { confirmReset = true }
                    .disabled(indexing.isSyncing)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Weitere Aktionen")
        } content: {
            metrics

            if let storeError = indexing.storeError {
                NoticeRow(systemImage: "xmark.octagon", tint: .red, text: storeError)
            }

            if let mismatch = indexing.modelMismatch {
                NoticeRow(
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .orange,
                    text: "Der Index wurde mit „\(OllamaModel.normalizedName(mismatch.indexed))“ erstellt. Für „\(OllamaModel.normalizedName(mismatch.selected))“ muss er neu aufgebaut werden."
                ) {
                    Button("Neu aufbauen") { confirmReset = true }
                        .disabled(indexing.isSyncing)
                }
            }

            if let notice = indexing.notice {
                noticeView(notice)
            }

            Divider()

            if indexing.isSyncing {
                syncProgress
            } else {
                idleFooter
            }
        }
        .confirmationDialog("Index zurücksetzen?", isPresented: $confirmReset) {
            Button("Zurücksetzen und neu aufbauen", role: .destructive) {
                Task { await indexing.resetIndex() }
            }
        } message: {
            Text("Alle indexierten Inhalte werden gelöscht und mit „\(OllamaModel.normalizedName(settings.embeddingModel))“ neu berechnet. Deine Dateien bleiben unverändert.")
        }
    }

    // MARK: Kennzahlen

    private var metrics: some View {
        HStack(alignment: .top, spacing: 0) {
            Metric(value: indexing.stats.indexedFiles.formatted(), label: "Dateien")
            Metric(value: indexing.stats.chunkCount.formatted(), label: "Chunks")
            Metric(value: lastSyncText, label: "Letzter Sync")
            Metric(
                value: ByteCountFormatter.string(fromByteCount: indexing.stats.databaseBytes, countStyle: .file),
                label: "Speicher"
            )
        }
    }

    private var lastSyncText: String {
        guard let date = indexing.stats.lastSync else { return "–" }
        return date.formatted(.relative(presentation: .named))
    }

    // MARK: Fortschritt

    @ViewBuilder
    private var syncProgress: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch indexing.activity {
            case .indexing(let processed, let total, let file) where total > 0:
                ProgressView(value: Double(processed), total: Double(total))
                Text(progressText(processed: processed, total: total, file: file))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            default:
                ProgressView()
                    .progressViewStyle(.linear)
                Text("Ordner werden durchsucht …")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack {
                if indexing.isPaused {
                    Button("Fortsetzen", systemImage: "play.fill") { indexing.resume() }
                } else {
                    Button("Pausieren", systemImage: "pause.fill") { indexing.pause() }
                }
                Button("Abbrechen", role: .cancel) { indexing.cancel() }
            }
            .controlSize(.small)
        }
    }

    private func progressText(processed: Int, total: Int, file: String?) -> String {
        let prefix = indexing.isPaused ? "Pausiert bei" : "Indexiere"
        let count = "\(prefix) \(min(processed + 1, total)) von \(total)"
        guard let file, processed < total else { return count }
        return "\(count) · \(file)"
    }

    // MARK: Ruhezustand

    private var idleFooter: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                if let summary = indexing.lastSummary {
                    Text(summaryText(summary))
                }
                if let model = indexing.indexedModel {
                    Text("Embedding-Modell des Index: \(OllamaModel.normalizedName(model))")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            Spacer()

            if !settings.hasEnabledFolders {
                Label("Erst unten einen Ordner einschalten", systemImage: "arrow.down.circle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            Button("Jetzt synchronisieren", systemImage: "arrow.triangle.2.circlepath") {
                indexing.sync()
            }
            .disabled(!settings.hasEnabledFolders || indexing.modelMismatch != nil)
            .help(syncButtonHelp)
        }
    }

    private var syncButtonHelp: String {
        if !settings.hasEnabledFolders { return "Schalte unten mindestens einen Ordner ein, um zu synchronisieren." }
        if indexing.modelMismatch != nil { return "Der Index muss zuerst mit dem gewählten Embedding-Modell neu aufgebaut werden." }
        return "Neue und geänderte Dateien indexieren"
    }

    private func summaryText(_ summary: SyncSummary) -> String {
        guard summary.changedAnything else { return "Zuletzt: alles aktuell" }
        var parts: [String] = []
        if summary.added > 0 { parts.append("\(summary.added) neu") }
        if summary.updated > 0 { parts.append("\(summary.updated) aktualisiert") }
        if summary.deleted > 0 { parts.append("\(summary.deleted) entfernt") }
        let afterUpdate = summary.reprocessed + summary.refreshed
        if afterUpdate > 0 { parts.append("\(afterUpdate) nach Update neu geprüft (\(summary.reprocessed) neu eingebettet)") }
        let problems = summary.failed + summary.noText + summary.skipped
        if problems > 0 { parts.append("\(problems) mit Hinweis") }
        return "Zuletzt: " + parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func noticeView(_ notice: IndexingController.Notice) -> some View {
        switch notice {
        case .ollamaUnavailable:
            NoticeRow(systemImage: "pause.circle", tint: .orange, text: "Sync angehalten – Ollama ist nicht erreichbar.") {
                Button("Erneut versuchen") { indexing.sync() }
            }
        case .cancelled:
            NoticeRow(systemImage: "stop.circle", tint: .secondary, text: "Sync abgebrochen. Bereits verarbeitete Dateien bleiben im Index.")
        case .failed(let message):
            NoticeRow(systemImage: "exclamationmark.triangle", tint: .red, text: message)
        }
    }
}

private struct Metric: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
