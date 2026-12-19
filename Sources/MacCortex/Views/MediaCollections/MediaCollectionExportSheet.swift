import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Export einer Mediensammlung: Format wählen (M3U8, CSV, PDF), Speicherort wählen.
struct MediaCollectionExportSheet: View {
    let collection: MediaCollection

    @Environment(MediaCollectionsController.self) private var mediaCollections
    @Environment(\.dismiss) private var dismiss
    @AppStorage("mediaCollectionExportFormat") private var format: MediaCollectionExportFormat = .m3u
    @State private var items: [MediaCollectionExportItem]?
    @State private var isExporting = false
    @State private var exportError: String?
    @State private var result: URL?

    private var missingCount: Int { items?.filter { $0.hit == nil }.count ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let result {
                finished(result)
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    formatChoice
                    if let exportError {
                        Label(exportError, systemImage: "exclamationmark.triangle.fill")
                            .font(.hint)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(24)
                .disabled(isExporting)
                Divider()
                footer
            }
        }
        .frame(width: 480)
        .task { items = await mediaCollections.exportItems(for: collection.id) }
    }

    // MARK: Kopf

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Export “\(collection.name)”")
                .font(.title3.weight(.semibold))
            if let items {
                Text(countText(items.count))
                    .font(.hint)
                    .foregroundStyle(.secondary)
                if missingCount > 0 {
                    Label(
                        missingCount == 1
                            ? String(localized: "1 entry is no longer in your media library – it is left out of the M3U8 playlist.")
                            : String(localized: "\(missingCount) entries are no longer in your media library – they are left out of the M3U8 playlist."),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.hint)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private func countText(_ count: Int) -> String {
        switch collection.kind {
        case .music: count == 1 ? String(localized: "1 song") : String(localized: "\(count) songs")
        case .films: count == 1 ? String(localized: "1 film") : String(localized: "\(count) films")
        }
    }

    // MARK: Format

    private var formatChoice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Format")
                .font(.headline)
            ForEach(MediaCollectionExportFormat.allCases) { option in
                Button {
                    format = option
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: option == format ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(option == format ? Color.accentColor : .secondary)
                            .font(.body)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                                .fontWeight(.medium)
                            Text(option.explanation)
                                .font(.hint)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(option == format ? Color.accentColor.opacity(0.10) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == format ? .isSelected : [])
            }
        }
    }

    // MARK: Fuß

    private var footer: some View {
        HStack {
            if isExporting {
                ProgressView()
                    .controlSize(.small)
                Text("Exporting …")
                    .font(.hint)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Export …") { chooseDestination() }
                .keyboardShortcut(.defaultAction)
                .disabled(items?.isEmpty ?? true || isExporting)
        }
        .padding(16)
    }

    private func finished(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Exported", systemImage: "checkmark.circle.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.green)
            Text(url.lastPathComponent)
                .font(.body.weight(.medium))
            Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                .font(.hint)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
    }

    // MARK: Export

    private func chooseDestination() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = CollectionsController.fileSafeName(collection.name) + "." + format.fileExtension
        panel.allowedContentTypes = [contentType]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url, let items else { return }
        isExporting = true
        exportError = nil
        Task {
            do {
                try await write(items, to: destination)
                result = destination
            } catch {
                exportError = error.localizedDescription
            }
            isExporting = false
        }
    }

    private var contentType: UTType {
        switch format {
        case .m3u: UTType(filenameExtension: "m3u8") ?? .plainText
        case .csv: .commaSeparatedText
        case .pdf: .pdf
        }
    }

    private func write(_ items: [MediaCollectionExportItem], to url: URL) async throws {
        switch format {
        case .m3u:
            let text = MediaCollectionExport.m3u(name: collection.name, items: items).text
            try Data(text.utf8).write(to: url, options: .atomic)
        case .csv:
            let text = MediaCollectionExport.csv(kind: collection.kind, items: items)
            try Data(text.utf8).write(to: url, options: .atomic)
        case .pdf:
            let name = collection.name
            let kind = collection.kind
            // Cover verkleinern kostet etwas – nicht im Hauptthread.
            let html = await Task.detached(priority: .userInitiated) {
                MediaCollectionExport.html(name: name, kind: kind, items: items, artwork: MediaCollectionExport.embeddedArtwork)
            }.value
            try await OverviewPDFRenderer.render(html: html, to: url)
        }
    }
}
