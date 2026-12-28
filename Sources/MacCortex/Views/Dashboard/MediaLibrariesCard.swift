import AppKit
import SwiftUI

/// Mediatheken (Musik, Filme) – lokal oder auf Netzlaufwerken.
struct MediaLibrariesCard: View {
    @Environment(MediaController.self) private var media
    @Environment(AppSettings.self) private var settings
    @State private var pendingFolder: PendingFolder?
    @State private var addProblem: String?
    @State private var removal: MediaLibrary?
    @State private var isReviewingFilms = false

    var body: some View {
        DashboardCard(title: "Media Libraries", systemImage: "play.square.stack") {
            Button("Add Media Library …", systemImage: "plus") { chooseFolder() }
                .buttonStyle(.borderless)
        } content: {
            if media.libraries.isEmpty {
                Text("Make your music and films searchable – from local folders or network drives. MacCortex only reads them.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(media.libraries.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider() }
                        MediaLibraryRow(row: row) { removal = row.library }
                    }
                }
            }

            if case .enriching(let processed, let total) = media.activity {
                MediaProgress(
                    text: total > 0
                        ? String(localized: "Loading film details from TMDb \(min(processed + 1, total)) of \(total) …")
                        : String(localized: "Loading film details from TMDb …"),
                    value: total > 0 ? Double(processed) / Double(total) : nil
                )
            }

            // Kein Zugriff auf den Schlüssel (Abfrage abgelehnt) – nicht „kein Schlüssel“.
            if media.tmdbKeyAccessDenied, settings.tmdbEnabled {
                NoticeRow(
                    systemImage: "key", tint: .orange,
                    text: TMDbError.keychainDenied.localizedDescription
                ) {
                    Button("Try Again") { media.retryTMDbKeyAccess() }
                }
            }

            // Auch während eines Abgleichs – Korrekturen stören ihn nicht.
            if media.filmReviewCount > 0 {
                NoticeRow(
                    systemImage: "questionmark.circle", tint: .accentColor,
                    text: media.filmReviewCount == 1
                        ? String(localized: "TMDb found no clear match for 1 film.")
                        : String(localized: "TMDb found no clear match for \(media.filmReviewCount) films.")
                ) {
                    Button("Check Films …") { isReviewingFilms = true }
                }
            }

            if case .profiles(let processed, let total) = media.activity {
                MediaProgress(
                    text: media.rewritesProfilesForLanguage
                        ? (total > 0
                            ? String(localized: "Rewriting media profiles in the new language \(min(processed + 1, total)) of \(total) …")
                            : String(localized: "Rewriting media profiles in the new language …"))
                        : (total > 0
                            ? String(localized: "Updating media profiles \(min(processed + 1, total)) of \(total) …")
                            : String(localized: "Updating media profiles …")),
                    value: total > 0 ? Double(processed) / Double(total) : nil
                )
            }

            if let addProblem {
                NoticeRow(systemImage: "exclamationmark.triangle", tint: .orange, text: addProblem) {
                    Button("OK") { self.addProblem = nil }
                }
            }

            if let notice = media.notice {
                noticeView(notice)
            }
        }
        // Erreichbarkeit beim Öffnen der Übersicht neu prüfen (z. B. Ordner umbenannt und zurückbenannt).
        .task { await media.refresh() }
        .sheet(isPresented: $isReviewingFilms) { FilmReviewSheet() }
        .sheet(item: $pendingFolder) { folder in
            AddMediaLibrarySheet(folder: folder.url)
        }
        .confirmationDialog(
            removal.map { String(localized: "Remove “\($0.name)”?") } ?? "",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
            presenting: removal
        ) { library in
            Button("Remove", role: .destructive) { Task { await media.remove(library) } }
        } message: { _ in
            Text("Its albums and films are removed from MacCortex. Your files remain unchanged.")
        }
    }

    @ViewBuilder
    private func noticeView(_ notice: MediaController.Notice) -> some View {
        switch notice {
        case .ollamaUnavailable:
            NoticeRow(systemImage: "bolt.horizontal.circle", tint: .orange,
                      text: String(localized: "Ollama is not reachable – the media sync continues as soon as it runs."))
        case .unavailable(let name):
            NoticeRow(systemImage: "externaldrive.badge.xmark", tint: .orange,
                      text: String(localized: "“\(name)” is not available – nothing was changed."))
        case .connectionLost(let name):
            NoticeRow(systemImage: "wifi.exclamationmark", tint: .orange,
                      text: String(localized: "The connection to “\(name)” was lost during the sync. Nothing was deleted – sync again once it is connected."))
        case .cancelled:
            NoticeRow(systemImage: "stop.circle", tint: .secondary,
                      text: String(localized: "Media sync cancelled. Everything read so far is kept."))
        case .failed(let message):
            NoticeRow(systemImage: "xmark.octagon", tint: .red, text: message)
        }
    }

    private func chooseFolder() {
        addProblem = nil
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose a folder with music or films.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let problem = media.problem(adding: url) {
            addProblem = problem
        } else {
            pendingFolder = PendingFolder(url: url)
        }
    }
}

private struct PendingFolder: Identifiable {
    let url: URL
    var id: String { url.path }
}

// MARK: Zeile

private struct MediaLibraryRow: View {
    @Environment(MediaController.self) private var media
    let row: MediaController.LibraryRow
    let onRemove: () -> Void

    private var library: MediaLibrary { row.library }
    private var isActive: Bool { media.activity.libraryID == library.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: library.kind == .music ? "music.note.list" : "film")
                    .foregroundStyle(.secondary)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text(library.name)
                        .foregroundStyle(row.isAvailable ? .primary : .secondary)
                    Text(details)
                        .font(.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                status
                menu
            }

            if isActive {
                progress
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .contextMenu { menuItems }
    }

    /// „2.938 Alben · /Volumes/datenwolke/Music“
    private var details: String {
        let count = switch (library.kind, row.itemCount) {
        case (.music, 1): String(localized: "1 album")
        case (.music, let count): String(localized: "\(count) albums")
        case (.films, 1): String(localized: "1 film")
        case (.films, let count): String(localized: "\(count) films")
        }
        let path = (library.rootPath as NSString).abbreviatingWithTildeInPath
        return "\(count) · \(path)"
    }

    @ViewBuilder
    private var status: some View {
        if !row.isAvailable {
            HStack(spacing: 8) {
                // Netzlaufwerk: „Nicht verbunden“ (mit „Verbinden“); lokaler Ordner: „Nicht erreichbar“ wie bei den Ordnern.
                Group {
                    if library.remountURL != nil {
                        Label("Not Connected", systemImage: "externaldrive.badge.xmark")
                    } else {
                        Label("Not Reachable", systemImage: "exclamationmark.triangle")
                    }
                }
                .font(.detail)
                .foregroundStyle(.orange)
                if library.remountURL != nil {
                    if media.connecting.contains(library.id) {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Connect") { Task { await media.connect(library) } }
                            .controlSize(.small)
                    }
                }
            }
        } else if !isActive {
            Text(statusText)
                .font(.detail)
                .foregroundStyle(.secondary)
        }
    }

    private var statusText: String {
        if media.isQueued(library) { return String(localized: "Waiting …") }
        guard let lastSync = library.lastSync else { return String(localized: "Not synced yet") }
        return String(localized: "Synced \(lastSync.formatted(.relative(presentation: .named)))")
    }

    private var menu: some View {
        Menu { menuItems } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
    }

    @ViewBuilder
    private var menuItems: some View {
        // Auch bei nicht erreichbarer Mediathek klickbar: Der Abgleich prüft neu und ändert nichts, wenn sie fehlt.
        Button("Sync Now") { media.sync(library) }
            .disabled(isActive || media.isQueued(library))
        Button("Show in Finder") { media.revealInFinder(library) }
            .disabled(!row.isAvailable)
        Divider()
        Button("Remove …", role: .destructive, action: onRemove)
            .disabled(isActive)
    }

    @ViewBuilder
    private var progress: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch media.activity {
            case .reading(_, let processed, let total, let current) where total > 0:
                MediaProgress(text: readingText(processed: processed, total: total, current: current),
                              value: Double(processed) / Double(total))
            default:
                MediaProgress(text: media.isYieldingToDocuments
                              ? String(localized: "Waiting for the document sync …")
                              : String(localized: "Listing folders …"), value: nil)
            }
            HStack {
                if media.isPaused {
                    Button("Resume", systemImage: "play.fill") { media.resume() }
                } else {
                    Button("Pause", systemImage: "pause.fill") { media.pause() }
                }
                Button("Cancel", role: .cancel) { media.cancel() }
            }
            .controlSize(.small)
        }
        .padding(.leading, 28)
    }

    private func readingText(processed: Int, total: Int, current: String?) -> String {
        if media.isYieldingToDocuments { return String(localized: "Waiting for the document sync …") }
        let position = min(processed + 1, total)
        let count = media.isPaused
            ? String(localized: "Paused at \(position) of \(total)")
            : String(localized: "Reading \(position) of \(total)")
        guard let current, processed < total else { return count }
        return "\(count) · \(current)"
    }
}

/// Fortschrittsbalken mit Text darunter; ohne Wert unbestimmt.
private struct MediaProgress: View {
    let text: String
    let value: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let value {
                ProgressView(value: value)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            Text(text)
                .font(.hint)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
