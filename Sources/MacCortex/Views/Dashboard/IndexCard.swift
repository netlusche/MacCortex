import SwiftUI

struct IndexCard: View {
    @Environment(IndexingController.self) private var indexing
    @Environment(AppSettings.self) private var settings
    @State private var confirmReset = false

    var body: some View {
        DashboardCard(title: "Knowledge Index", systemImage: "books.vertical") {
            Menu {
                Button("Reset Index …", role: .destructive) { confirmReset = true }
                    .disabled(indexing.isSyncing)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More Actions")
        } content: {
            metrics

            if indexing.stats.nameOnlyFiles > 0 {
                Text("Plus \(indexing.stats.nameOnlyFiles.formatted()) other files (such as images), searchable by name")
                    .font(.detail)
                    .foregroundStyle(.secondary)
                    .help("Their content isn’t read – MacCortex finds them by their file name.")
            }

            if let storeError = indexing.storeError {
                NoticeRow(systemImage: "xmark.octagon", tint: .red, text: storeError)
            }

            if let mismatch = indexing.modelMismatch {
                NoticeRow(
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .orange,
                    text: String(localized: "The index was built with “\(OllamaModel.normalizedName(mismatch.indexed))”. It must be rebuilt for “\(OllamaModel.normalizedName(mismatch.selected))”.")
                ) {
                    Button("Rebuild") { confirmReset = true }
                        .disabled(indexing.isSyncing)
                }
            }

            if let notice = indexing.notice {
                noticeView(notice)
            }

            Divider()

            if indexing.isSyncing {
                LargeSyncNotice()
                syncProgress
            } else {
                idleFooter
            }
        }
        .confirmationDialog("Reset Index?", isPresented: $confirmReset) {
            Button("Reset and Rebuild", role: .destructive) {
                Task { await indexing.resetIndex() }
            }
        } message: {
            Text("All indexed content will be deleted and recomputed with “\(OllamaModel.normalizedName(settings.embeddingModel))”. Your files remain unchanged.")
        }
    }

    // MARK: Kennzahlen

    private var metrics: some View {
        HStack(alignment: .top, spacing: 0) {
            Metric(value: indexing.stats.indexedFiles.formatted(), label: "Files")
            Metric(value: indexing.stats.chunkCount.formatted(), label: "Chunks")
            Metric(value: lastSyncText, label: "Last Sync")
            Metric(
                value: ByteCountFormatter.string(fromByteCount: indexing.stats.databaseBytes, countStyle: .file),
                label: "Storage"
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
                    .font(.hint)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            default:
                ProgressView()
                    .progressViewStyle(.linear)
                Text("Scanning folders …")
                    .font(.hint)
                    .foregroundStyle(.secondary)
            }

            HStack {
                if indexing.isPaused {
                    Button("Resume", systemImage: "play.fill") { indexing.resume() }
                } else {
                    Button("Pause", systemImage: "pause.fill") { indexing.pause() }
                }
                Button("Cancel", role: .cancel) { indexing.cancel() }
            }
            .controlSize(.small)
        }
    }

    private func progressText(processed: Int, total: Int, file: String?) -> String {
        let position = min(processed + 1, total)
        let count = indexing.isPaused
            ? String(localized: "Paused at \(position) of \(total)")
            : String(localized: "Indexing \(position) of \(total)")
        guard let file, processed < total else { return count }
        return "\(count) · \(file)"
    }

    // MARK: Ruhezustand

    private var idleFooter: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                if let autoSyncText {
                    Text(autoSyncText)
                }
                if let summary = indexing.lastSummary {
                    Text(summaryText(summary))
                }
                if let model = indexing.indexedModel {
                    Text("Embedding model of the index: \(OllamaModel.normalizedName(model))")
                }
            }
            .font(.hint)
            .foregroundStyle(.secondary)

            Spacer()

            if !settings.hasEnabledFolders {
                Label("Turn on a folder below first", systemImage: "arrow.down.circle")
                    .font(.hint)
                    .foregroundStyle(.orange)
            }

            Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                indexing.sync()
            }
            .disabled(!settings.hasEnabledFolders || indexing.modelMismatch != nil)
            .help(syncButtonHelp)
        }
    }

    private var autoSyncText: String? {
        guard settings.autoSync, settings.hasEnabledFolders else { return nil }
        switch indexing.autoSyncWaiting {
        case .ollama: return String(localized: "Automatic sync is waiting for Ollama")
        case .lowPower: return String(localized: "Automatic sync is waiting until Low Power Mode is off")
        case nil: return String(localized: "Automatic sync is on")
        }
    }

    private var syncButtonHelp: String {
        if !settings.hasEnabledFolders { return String(localized: "Turn on at least one folder below to sync.") }
        if indexing.modelMismatch != nil { return String(localized: "The index must first be rebuilt with the selected embedding model.") }
        return String(localized: "Index new and changed files")
    }

    private func summaryText(_ summary: SyncSummary) -> String {
        guard summary.changedAnything else { return String(localized: "Last sync: everything up to date") }
        var parts: [String] = []
        if summary.added > 0 { parts.append(String(localized: "\(summary.added) new")) }
        if summary.updated > 0 { parts.append(String(localized: "\(summary.updated) updated")) }
        if summary.deleted > 0 { parts.append(String(localized: "\(summary.deleted) removed")) }
        if summary.moved > 0 { parts.append(String(localized: "\(summary.moved) moved")) }
        if summary.renamed > 0 { parts.append(String(localized: "\(summary.renamed) renamed")) }
        if summary.copied > 0 { parts.append(String(localized: "\(summary.copied) copies reused")) }
        let afterUpdate = summary.reprocessed + summary.refreshed
        if afterUpdate > 0 { parts.append(String(localized: "\(afterUpdate) rechecked after update (\(summary.reprocessed) re-embedded)")) }
        let problems = summary.failed + summary.noText + summary.skipped
        if problems > 0 { parts.append(String(localized: "\(problems) with notices")) }
        if summary.imagesWithoutText > 0 { parts.append(String(localized: "\(summary.imagesWithoutText) images without text")) }
        if summary.namesChanged > 0 { parts.append(String(localized: "\(summary.namesChanged) other files by name")) }
        return String(localized: "Last sync: \(parts.joined(separator: ", "))")
    }

    @ViewBuilder
    private func noticeView(_ notice: IndexingController.Notice) -> some View {
        switch notice {
        case .ollamaUnavailable:
            NoticeRow(systemImage: "pause.circle", tint: .orange, text: String(localized: "Sync paused – Ollama is not reachable.")) {
                Button("Try Again") { indexing.sync() }
            }
        case .cancelled:
            NoticeRow(systemImage: "stop.circle", tint: .secondary, text: String(localized: "Sync cancelled. Files already processed stay in the index."))
        case .failed(let message):
            NoticeRow(systemImage: "exclamationmark.triangle", tint: .red, text: message)
        }
    }
}

private struct Metric: View {
    let value: String
    let label: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.detail)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
