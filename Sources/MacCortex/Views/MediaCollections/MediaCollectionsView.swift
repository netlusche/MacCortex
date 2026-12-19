import SwiftUI

/// Mediensammlungen: Liste der Musik-Playlists und Filmsammlungen → Detail einer Sammlung.
struct MediaCollectionsView: View {
    @Environment(MediaCollectionsController.self) private var mediaCollections
    @Environment(AppCoordinator.self) private var coordinator

    /// Wie bei den Mappen: Beim Wechsel in einen anderen Bereich bleibt die geöffnete Sammlung offen.
    private var path: Binding<[Int64]> {
        Binding(
            get: { mediaCollections.path },
            set: { newValue in
                guard coordinator.selection == .mediaCollections else { return }
                mediaCollections.path = newValue
            }
        )
    }

    var body: some View {
        NavigationStack(path: path) {
            MediaCollectionListView()
                .navigationDestination(for: Int64.self) { id in
                    MediaCollectionDetailView(id: id)
                }
        }
        .task { await mediaCollections.loadList() }
    }
}

private struct MediaCollectionListView: View {
    @Environment(MediaCollectionsController.self) private var mediaCollections
    @State private var deleting: MediaCollection?
    @State private var exporting: MediaCollection?

    var body: some View {
        content
            .navigationTitle("Media Collections")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("New Music Playlist …") { mediaCollections.promptNew(.music) }
                            .keyboardShortcut("n", modifiers: .command)
                        Button("New Film Collection …") { mediaCollections.promptNew(.films) }
                    } label: {
                        Label("New Media Collection", systemImage: "plus")
                    }
                    .menuIndicator(.hidden)
                    .help("New music playlist (⌘N) or film collection")
                }
            }
            .mediaCollectionDeleteConfirmation(item: $deleting) { collection in
                Task { await mediaCollections.delete(collection) }
            }
            // Jede Ansicht öffnet ihr Export-Fenster selbst – ein an der Liste hängendes Fenster erscheint nicht,
            // solange eine Sammlung (mit Vorschau-Spalte) offen ist.
            .sheet(item: $exporting) { collection in
                MediaCollectionExportSheet(collection: collection)
            }
    }

    @ViewBuilder
    private var content: some View {
        if let error = mediaCollections.loadError {
            ContentUnavailableView("Media collections could not be loaded", systemImage: "exclamationmark.triangle", description: Text(error))
        } else if !mediaCollections.isLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if mediaCollections.summaries.isEmpty {
            ContentUnavailableView {
                Label("No media collections yet", systemImage: "rectangle.stack")
            } description: {
                Text("Collect songs in music playlists and films in film collections – right-click a song, an album or a film in the search, the preview or the chat. A playlist plays in one go, in your order.")
            } actions: {
                HStack {
                    Button("New Music Playlist") { mediaCollections.promptNew(.music) }
                        .buttonStyle(.borderedProminent)
                    Button("New Film Collection") { mediaCollections.promptNew(.films) }
                }
            }
        } else {
            List {
                section(.music, title: "Music Playlists")
                section(.films, title: "Film Collections")
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: ContentWidth.reading)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func section(_ kind: MediaCollectionKind, title: LocalizedStringKey) -> some View {
        let summaries = mediaCollections.summaries(of: kind)
        if !summaries.isEmpty {
            Section(title) {
                ForEach(summaries) { summary in
                    HStack(spacing: 10) {
                        // Knopf statt NavigationLink – wie bei den Mappen (sonst lässt sich nach „Zurück“
                        // dieselbe Sammlung nicht erneut öffnen).
                        Button {
                            mediaCollections.path = [summary.id]
                        } label: {
                            MediaCollectionSummaryRow(summary: summary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Menu {
                            actions(for: summary)
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(summary.collection.kind == .music ? "Play, rename, export or delete" : "Rename, export or delete")
                        .accessibilityLabel("Actions for “\(summary.collection.name)”")
                    }
                    .contextMenu { actions(for: summary) }
                }
            }
        }
    }

    /// Dieselben Aktionen im „⋯“-Menü der Zeile und im Rechtsklick-Menü.
    @ViewBuilder
    private func actions(for summary: MediaCollectionSummary) -> some View {
        if summary.collection.kind == .music {
            Button("Play") {
                Task {
                    await mediaCollections.open(summary.id)
                    mediaCollections.path = [summary.id]
                    mediaCollections.playAll()
                }
            }
            .disabled(summary.entryCount == 0)
        }
        Button("Rename …") { mediaCollections.promptRename(summary.collection) }
        Button("Export …") { exporting = summary.collection }
            .disabled(summary.entryCount == 0)
        Divider()
        Button("Delete …", role: .destructive) { deleting = summary.collection }
    }
}

private struct MediaCollectionSummaryRow: View {
    let summary: MediaCollectionSummary

    var body: some View {
        HStack(spacing: 12) {
            ArtworkMosaic(files: summary.artworks, kind: summary.collection.kind.itemKind, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(summary.collection.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(details)
                    .font(.detail)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var details: String {
        var parts: [String] = []
        switch summary.collection.kind {
        case .music:
            let songs = summary.songCount
            let albums = summary.entryCount - songs
            if songs > 0 { parts.append(songs == 1 ? String(localized: "1 song") : String(localized: "\(songs) songs")) }
            if albums > 0 { parts.append(albums == 1 ? String(localized: "1 album") : String(localized: "\(albums) albums")) }
            if parts.isEmpty { parts.append(String(localized: "Empty playlist")) }
        case .films:
            let films = summary.entryCount
            parts.append(films == 0 ? String(localized: "No films yet") : films == 1 ? String(localized: "1 film") : String(localized: "\(films) films"))
        }
        parts.append(String(localized: "changed \(summary.collection.updatedAt.formatted(.relative(presentation: .named)))"))
        return parts.joined(separator: " · ")
    }
}

/// Bis zu vier Cover bzw. Poster als kleines Mosaik.
struct ArtworkMosaic: View {
    let files: [String]
    let kind: MediaItemKind
    let size: CGFloat

    var body: some View {
        Group {
            if files.count >= 4 {
                let half = size / 2
                VStack(spacing: 0) {
                    HStack(spacing: 0) { tile(files[0], half); tile(files[1], half) }
                    HStack(spacing: 0) { tile(files[2], half); tile(files[3], half) }
                }
            } else if let first = files.first {
                MediaArtwork(file: first, kind: kind, size: size)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.12, style: .continuous).fill(.quaternary)
                    Image(systemName: kind == .album ? "music.note.list" : "film.stack")
                        .font(.system(size: size * 0.4))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.12, style: .continuous))
    }

    private func tile(_ file: String, _ side: CGFloat) -> some View {
        Group {
            if let image = MediaArtworkCache.image(named: file) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: side, height: side)
        .clipped()
    }
}

/// Name für eine neue Sammlung – oder zum Umbenennen.
struct MediaCollectionNameSheet: View {
    let prompt: MediaCollectionsController.NamePrompt
    let onSubmit: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.headline)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)
            if let hint = pendingHint {
                Text(hint)
                    .font(.hint)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(prompt.renaming == nil ? "Create" : "Rename", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { name = prompt.renaming?.name ?? prompt.suggestedName ?? "" }
    }

    /// Was hinzukommt: „„Paranoid“ wird hinzugefügt – 8 Songs.“ bzw. „8 Songs werden hinzugefügt.“
    private var pendingHint: String? {
        let count = prompt.pending.count
        guard count > 0 else { return nil }
        if let title = prompt.pendingTitle {
            return count == 1 ? String(localized: "“\(title)” will be added.") : String(localized: "“\(title)” will be added – \(count) songs.")
        }
        if prompt.kind == .films {
            return count == 1 ? String(localized: "1 film will be added.") : String(localized: "\(count) films will be added.")
        }
        return count == 1 ? String(localized: "1 song will be added.") : String(localized: "\(count) songs will be added.")
    }

    private var title: String {
        if let collection = prompt.renaming { return String(localized: "Rename “\(collection.name)”") }
        return prompt.kind == .music ? String(localized: "New Music Playlist") : String(localized: "New Film Collection")
    }

    private func submit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSubmit(trimmed)
        dismiss()
    }
}

extension View {
    /// Rückfrage vor dem Löschen einer Mediensammlung – Musik und Filme selbst bleiben unberührt.
    func mediaCollectionDeleteConfirmation(
        item: Binding<MediaCollection?>,
        onDelete: @escaping (MediaCollection) -> Void
    ) -> some View {
        confirmationDialog(
            String(localized: "Delete “\(item.wrappedValue?.name ?? "")”?"),
            isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
            presenting: item.wrappedValue
        ) { collection in
            Button(collection.kind == .music ? "Delete Playlist" : "Delete Film Collection", role: .destructive) {
                onDelete(collection)
            }
        } message: { _ in
            Text("Only the list is deleted. Your music and films remain unchanged.")
        }
    }
}
