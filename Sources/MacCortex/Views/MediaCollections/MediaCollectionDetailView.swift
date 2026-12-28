import SwiftUI

/// Eine Musik-Playlist oder Filmsammlung: Einträge in eigener Reihenfolge, abspielen, Vorschau rechts.
struct MediaCollectionDetailView: View {
    let id: Int64
    @Environment(MediaCollectionsController.self) private var mediaCollections
    @State private var selection: Set<Int64> = []
    @State private var isPreviewVisible = true
    @State private var deleting: MediaCollection?
    @State private var exporting: MediaCollection?

    private var collection: MediaCollection? {
        mediaCollections.openCollection?.id == id ? mediaCollections.openCollection : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if let collection {
                header(collection)
                if let notice = mediaCollections.notice {
                    noticeBar(notice)
                }
                Divider()
                list(collection)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // Kopf immer oben – auch wenn die Sammlung leer ist.
        .frame(maxHeight: .infinity, alignment: .top)
        .navigationTitle(collection?.name ?? "")
        .task(id: id) {
            selection = []
            await mediaCollections.open(id)
        }
        .inspector(isPresented: $isPreviewVisible) {
            DocumentPreview(target: previewTarget, placeholder: "Select an entry to view it here.")
                .inspectorColumnWidth(min: 280, ideal: 360, max: 700)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isPreviewVisible.toggle()
                } label: {
                    Label("Preview", systemImage: "sidebar.right")
                }
                .help(isPreviewVisible ? "Hide preview" : "Show preview")
            }
        }
        .mediaCollectionDeleteConfirmation(item: $deleting) { collection in
            Task { await mediaCollections.delete(collection) }
        }
        .sheet(item: $exporting) { collection in
            MediaCollectionExportSheet(collection: collection)
        }
    }

    // MARK: Kopf

    private func header(_ collection: MediaCollection) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(collection.name)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                Text(countText(collection.kind))
                    .font(.detail)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            if collection.kind == .music {
                Button {
                    mediaCollections.playAll()
                } label: {
                    Label("Play All", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(mediaCollections.entries.isEmpty)
                .help("Plays the whole playlist in VLC, in this order")
            }
            Menu {
                Button("Rename …") { mediaCollections.promptRename(collection) }
                Button("Export …") { exporting = collection }
                    .disabled(mediaCollections.entries.isEmpty)
                Divider()
                Button("Delete …", role: .destructive) { deleting = collection }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Rename, export or delete")
            .accessibilityLabel("Actions for “\(collection.name)”")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: ContentWidth.list)
        .frame(maxWidth: .infinity)
    }

    private func noticeBar(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text(text)
                .font(.detail)
            Spacer()
            Button {
                mediaCollections.notice = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
        .frame(maxWidth: ContentWidth.list)
        .frame(maxWidth: .infinity)
    }

    private func countText(_ kind: MediaCollectionKind) -> String {
        let entries = mediaCollections.entries
        switch kind {
        case .music:
            let songs = entries.filter(\.isSong).count
            let albums = entries.count - songs
            var parts: [String] = []
            if songs > 0 { parts.append(songs == 1 ? String(localized: "1 song") : String(localized: "\(songs) songs")) }
            if albums > 0 { parts.append(albums == 1 ? String(localized: "1 album") : String(localized: "\(albums) albums")) }
            return parts.isEmpty ? String(localized: "Empty playlist") : parts.joined(separator: " · ")
        case .films:
            return entries.count == 1 ? String(localized: "1 film") : String(localized: "\(entries.count) films")
        }
    }

    // MARK: Liste

    @ViewBuilder
    private func list(_ collection: MediaCollection) -> some View {
        if mediaCollections.entries.isEmpty {
            ContentUnavailableView {
                Label(collection.kind == .music ? "This playlist is empty" : "This film collection is empty",
                      systemImage: collection.kind == .music ? "music.note.list" : "film.stack")
            } description: {
                Text(collection.kind == .music
                     ? "Right-click a song or an album in the search, the preview or the chat: “Add Song to a Playlist” or “Add Album to a Playlist”."
                     : "Right-click a film in the search, or use the symbol in its preview: “Add to a Film Collection”.")
            }
            .frame(maxHeight: .infinity)
        } else {
            List(selection: $selection) {
                ForEach(mediaCollections.entries) { entry in
                    MediaCollectionEntryRow(entry: entry, resolved: mediaCollections.resolvedItem(for: entry)) {
                        mediaCollections.play(entry)
                    }
                    .tag(entry.id)
                }
                .onMove { source, destination in
                    Task { await mediaCollections.move(from: source, to: destination) }
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: Int64.self) { ids in
                Button("Play") { mediaCollections.play(entries(ids)) }
                    .disabled(ids.isEmpty)
                Divider()
                Button(collection.kind == .music ? "Remove from Playlist" : "Remove from Film Collection", role: .destructive) {
                    Task { await mediaCollections.remove(ids) }
                }
                .disabled(ids.isEmpty)
            } primaryAction: { ids in
                // Doppelklick bzw. ⏎ – wie in der Suche: abspielen.
                mediaCollections.play(entries(ids))
            }
            .onDeleteCommand {
                let ids = selection
                selection = []
                Task { await mediaCollections.remove(ids) }
            }
            .frame(maxWidth: ContentWidth.list)
            .frame(maxWidth: .infinity)
        }
    }

    /// Ausgewählte Einträge in der Reihenfolge der Sammlung.
    private func entries(_ ids: Set<Int64>) -> [MediaCollectionEntry] {
        mediaCollections.entries.filter { ids.contains($0.id) }
    }

    /// Vorschau: das Album bzw. der Film des gewählten Eintrags – bei Songs mit markiertem Titel.
    private var previewTarget: PreviewTarget? {
        guard selection.count == 1, let entry = mediaCollections.entries.first(where: { selection.contains($0.id) }),
              let path = mediaCollections.resolvedItem(for: entry)?.profilePath else { return nil }
        return PreviewTarget(path: path, location: nil, passageText: "", terms: entry.candidate.trackTitle.map { [$0] } ?? [])
    }
}

/// Ein Eintrag: Cover, Titel, Angaben und ▶︎ – ausgegraut, wenn es ihn in der Mediathek nicht mehr gibt.
private struct MediaCollectionEntryRow: View {
    let entry: MediaCollectionEntry
    let resolved: MediaCollectionsController.ResolvedItem?
    let onPlay: () -> Void

    private var candidate: MediaCollectionCandidate { entry.candidate }
    private var hit: MediaHit? { resolved?.hit }
    private var isMissing: Bool { resolved != nil && hit == nil }

    var body: some View {
        HStack(spacing: 12) {
            MediaArtwork(
                file: candidate.artwork.flatMap { $0.isEmpty ? nil : $0 },
                kind: candidate.kind.itemKind, size: 36
            )
            .opacity(isMissing ? 0.4 : 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if isMissing {
                    Label("No longer in your media library", systemImage: "exclamationmark.triangle.fill")
                        .font(.detail)
                        .foregroundStyle(.orange)
                }
            }
            .opacity(isMissing ? 0.6 : 1)

            Spacer(minLength: 8)

            Button(action: onPlay) {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.borderless)
            .disabled(hit?.playableVersion == nil)
            .help(candidate.isSong ? "Play Song" : candidate.kind == .films ? "Play Film" : "Play Album")
        }
        .padding(.vertical, 3)
    }

    private var title: String {
        if candidate.isSong { return "♪ " + candidate.title }
        if candidate.kind == .films { return candidate.year.map { "\(candidate.title) (\($0))" } ?? candidate.title }
        return candidate.title
    }

    private var subtitle: String {
        if candidate.isSong {
            var text = [candidate.artist, candidate.album].compactMap { $0 }.joined(separator: " – ")
            if let year = candidate.year { text += " (\(year))" }
            return text
        }
        if candidate.kind == .films {
            var parts: [String] = []
            if let genres = hit?.details.film?.localizedGenres(), !genres.isEmpty { parts.append(genres.prefix(3).joined(separator: ", ")) }
            if let minutes = hit?.details.film?.runtime ?? hit?.summary.duration.map({ Int($0 / 60) }), minutes > 0 {
                parts.append(Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
            }
            return parts.joined(separator: " · ")
        }
        var parts = [candidate.artist, candidate.year.map(String.init)].compactMap { $0 }
        if let count = hit?.tracks.count, count > 0 {
            parts.append(count == 1 ? String(localized: "1 title") : String(localized: "\(count) titles"))
        }
        return parts.joined(separator: " · ")
    }
}
