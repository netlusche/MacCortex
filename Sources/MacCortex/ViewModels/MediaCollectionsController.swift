import Foundation
import Observation

/// Mediensammlungen: Musik-Playlists und Filmsammlungen – Liste, geöffnete Sammlung, Hinzufügen und Abspielen.
@MainActor
@Observable
final class MediaCollectionsController {
    /// Navigationspfad: leer = Liste der Sammlungen, sonst die geöffnete Sammlung.
    var path: [Int64] = []
    private(set) var summaries: [MediaCollectionSummary] = []
    private(set) var isLoaded = false
    private(set) var loadError: String?

    private(set) var openCollection: MediaCollection?
    private(set) var entries: [MediaCollectionEntry] = []
    /// Einträge des Index je Kennung. Fehlt eine Kennung, wird sie noch geladen; `hit == nil` = nicht mehr da.
    private(set) var resolved: [String: ResolvedItem] = [:]
    /// Für die Häkchen im Menü: Schlüssel (`MediaCollectionCandidate.membershipKey`) → Sammlungen.
    private(set) var memberships: [String: Set<Int64>] = [:]
    /// Kurzer Hinweis, z. B. beim Abspielen („3 Einträge übersprungen“).
    var notice: String?
    /// Name für eine neue Sammlung oder zum Umbenennen wird abgefragt.
    var namePrompt: NamePrompt?

    struct ResolvedItem: Equatable {
        var hit: MediaHit?
        /// Pfad des Steckbriefs – für die Vorschau.
        var profilePath: String?
    }

    struct NamePrompt: Identifiable, Equatable {
        let id = UUID()
        let kind: MediaCollectionKind
        /// Umbenennen statt Neu.
        var renaming: MediaCollection?
        /// Nach dem Anlegen gleich hinzufügen (aus dem Menü „… zu einer Playlist hinzufügen“) – ein Song,
        /// alle Songs eines Albums oder ein Film.
        var pending: [MediaCollectionCandidate] = []
        /// Name dessen, was hinzukommt (Song, Album oder Film) – für den Hinweis im Dialog.
        var pendingTitle: String?
        /// Vorschlag für den Namen (z. B. die Frage im Chat).
        var suggestedName: String?
    }

    @ObservationIgnored private let store: CollectionStore?
    @ObservationIgnored private let indexing: IndexingController
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var resolveTask: Task<Void, Never>?

    init(store: CollectionStore?, indexing: IndexingController, settings: AppSettings) {
        self.store = store
        self.indexing = indexing
        self.settings = settings
        if store == nil { loadError = String(localized: "Media collections can’t be opened.") }
    }

    func summaries(of kind: MediaCollectionKind) -> [MediaCollectionSummary] {
        summaries.filter { $0.collection.kind == kind }
    }

    /// Wie viele der Einträge (z. B. Songs eines Albums) schon in der Sammlung liegen – für Häkchen bzw. „3 von 10“.
    func containedCount(_ candidates: [MediaCollectionCandidate], in collectionID: Int64) -> Int {
        candidates.filter { memberships[$0.membershipKey]?.contains(collectionID) ?? false }.count
    }

    // MARK: Laden

    func loadList() async {
        guard let store else { return }
        do {
            summaries = try await store.mediaCollections()
            memberships = try await store.mediaCollectionMemberships()
            isLoaded = true
        } catch {
            loadError = error.localizedDescription
        }
    }

    func open(_ id: Int64) async {
        guard let store else { return }
        do {
            guard let collection = try await store.mediaCollection(id: id) else { return }
            if openCollection?.id != id { notice = nil }
            openCollection = collection
            entries = try await store.mediaCollectionEntries(collectionID: id)
            resolveMissing()
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Einträge im Index nachschlagen – im Hintergrund, der Index kann gerade beschäftigt sein.
    private func resolveMissing() {
        let keys = Array(Set(entries.map(\.itemKey)).subtracting(resolved.keys))
        guard !keys.isEmpty, let index = indexing.store else { return }
        let preference = settings.filmVersionPreference
        resolveTask = Task { [weak self] in
            let found = await Self.resolve(keys: keys, index: index, preference: preference)
            guard let self else { return }
            resolved.merge(found) { _, new in new }
            await expandAlbums()
            await refreshSnapshots()
        }
    }

    /// Kennungen im Index nachschlagen – abseits des Hauptthreads (Erreichbarkeit der Laufwerke).
    nonisolated private static func resolve(
        keys: [String], index: IndexStore, preference: FilmVersionPreference
    ) async -> [String: ResolvedItem] {
        await Task.detached(priority: .userInitiated) {
            guard let ids = try? await index.mediaItemIDs(groupKeys: keys) else { return [:] }
            let paths = (try? await index.mediaProfilePaths(itemIDs: Array(ids.values))) ?? [:]
            var result: [String: ResolvedItem] = [:]
            for key in keys {
                guard let id = ids[key] else {
                    result[key] = ResolvedItem(hit: nil, profilePath: nil)
                    continue
                }
                let hit = try? await SearchService.mediaHit(itemID: id, store: index, preference: preference, query: nil)
                result[key] = ResolvedItem(hit: hit, profilePath: paths[id])
            }
            return result
        }.value
    }

    /// Für den Export: alle Einträge einer Sammlung samt Eintrag des Index (abgewartet).
    func exportItems(for collectionID: Int64) async -> [MediaCollectionExportItem] {
        guard let store, let entries = try? await store.mediaCollectionEntries(collectionID: collectionID) else { return [] }
        let missing = Array(Set(entries.map(\.itemKey)).subtracting(resolved.keys))
        if !missing.isEmpty, let index = indexing.store {
            let found = await Self.resolve(keys: missing, index: index, preference: settings.filmVersionPreference)
            resolved.merge(found) { _, new in new }
        }
        return entries.map { MediaCollectionExportItem(candidate: $0.candidate, hit: resolved[$0.itemKey]?.hit) }
    }

    /// Ältere Playlists mit ganzen Alben: jedes Album an seiner Stelle durch seine Songs ersetzen.
    private func expandAlbums() async {
        guard let store, let collection = openCollection, collection.kind == .music else { return }
        var expanded = false
        for entry in entries where !entry.isSong {
            guard let hit = resolved[entry.itemKey]?.hit else { continue }
            let songs = MediaCollectionCandidate.songs(of: hit)
            guard !songs.isEmpty else { continue }
            try? await store.expandMediaCollectionEntry(entry.id, into: songs, collectionID: collection.id)
            expanded = true
        }
        guard expanded, let reloaded = try? await store.mediaCollectionEntries(collectionID: collection.id) else { return }
        entries = reloaded
        await loadList()
    }

    /// Neues Cover, korrigierter Titel …: die Momentaufnahme der Einträge nachziehen.
    private func refreshSnapshots() async {
        guard let store else { return }
        var changed: [MediaCollectionEntry] = []
        entries = entries.map { entry in
            guard let hit = resolved[entry.itemKey]?.hit else { return entry }
            var fresh: MediaCollectionCandidate
            if let title = entry.candidate.trackTitle {
                guard let track = MediaCollectionPlayback.track(titled: title, disc: entry.candidate.trackDisc, in: hit.tracks)
                else { return entry }
                fresh = .song(track, of: hit)
                fresh.trackDisc = entry.candidate.trackDisc
            } else {
                fresh = .item(hit)
            }
            guard fresh != entry.candidate else { return entry }
            var updated = entry
            updated.candidate = fresh
            changed.append(updated)
            return updated
        }
        guard !changed.isEmpty else { return }
        try? await store.updateMediaCollectionSnapshots(changed)
        summaries = (try? await store.mediaCollections()) ?? summaries
    }

    func resolvedItem(for entry: MediaCollectionEntry) -> ResolvedItem? { resolved[entry.itemKey] }

    // MARK: Sammlungen anlegen, umbenennen, löschen

    func promptNew(
        _ kind: MediaCollectionKind, adding candidates: [MediaCollectionCandidate] = [], title: String? = nil,
        suggestedName: String? = nil
    ) {
        namePrompt = NamePrompt(kind: kind, pending: candidates, pendingTitle: title, suggestedName: suggestedName)
    }

    func promptRename(_ collection: MediaCollection) {
        namePrompt = NamePrompt(kind: collection.kind, renaming: collection)
    }

    /// Antwort auf den Namensdialog.
    func submitName(_ name: String, for prompt: NamePrompt) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let store else { return }
        do {
            if let collection = prompt.renaming {
                try await store.renameMediaCollection(id: collection.id, to: name)
                if openCollection?.id == collection.id { openCollection?.name = name }
            } else {
                let collection = try await store.createMediaCollection(kind: prompt.kind, name: name)
                if !prompt.pending.isEmpty {
                    try await store.addMediaCollectionEntries(prompt.pending, to: collection.id)
                }
            }
            await loadList()
        } catch {
            loadError = error.localizedDescription
        }
    }

    func delete(_ collection: MediaCollection) async {
        guard let store else { return }
        do {
            try await store.deleteMediaCollection(id: collection.id)
            if openCollection?.id == collection.id {
                openCollection = nil
                entries = []
                path = []
            }
            await loadList()
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: Einträge

    /// Menü „… zu einer Playlist hinzufügen“: Liegt schon alles drin (Häkchen), wird es herausgenommen –
    /// sonst kommt hinzu, was fehlt (bei einem Album die fehlenden Songs, in Album-Reihenfolge).
    func toggle(_ candidates: [MediaCollectionCandidate], in collectionID: Int64) async {
        guard let store, !candidates.isEmpty else { return }
        do {
            if containedCount(candidates, in: collectionID) == candidates.count {
                try await store.removeMediaCollectionEntries(candidates, from: collectionID)
            } else {
                try await store.addMediaCollectionEntries(candidates, to: collectionID)
            }
            await loadList()
            if openCollection?.id == collectionID { await open(collectionID) }
        } catch {
            loadError = error.localizedDescription
        }
    }

    func remove(_ ids: Set<Int64>) async {
        guard let store, let collection = openCollection, !ids.isEmpty else { return }
        do {
            try await store.removeMediaCollectionEntries(ids: Array(ids), from: collection.id)
            entries.removeAll { ids.contains($0.id) }
            await loadList()
        } catch {
            loadError = error.localizedDescription
        }
    }

    func move(from source: IndexSet, to destination: Int) async {
        guard let store, let collection = openCollection else { return }
        entries.move(fromOffsets: source, toOffset: destination)
        do {
            try await store.reorderMediaCollection(collection.id, entryIDs: entries.map(\.id))
            await loadList()
        } catch {
            loadError = error.localizedDescription
        }
    }

    // MARK: Abspielen

    func play(_ entry: MediaCollectionEntry) {
        play([entry])
    }

    /// Ganze Playlist bzw. ausgewählte Einträge in VLC (Reihenfolge der Sammlung).
    func play(_ selection: [MediaCollectionEntry]) {
        let hits = resolved.compactMapValues(\.hit)
        let (urls, skipped) = MediaCollectionPlayback.urls(for: selection, hits: hits)
        guard !urls.isEmpty else {
            notice = String(localized: "Nothing can be played right now – is the media library connected?")
            return
        }
        MediaPlayer.play(urls)
        if urls.count > 1, !MediaPlayer.isVLCInstalled {
            notice = String(localized: "Only the first title is playing. Install VLC to play the whole list.")
        } else if skipped > 0 {
            notice = skipped == 1
                ? String(localized: "1 entry was skipped – not in the media library or not connected.")
                : String(localized: "\(skipped) entries were skipped – not in the media library or not connected.")
        } else {
            notice = nil
        }
    }

    func playAll() {
        play(entries)
    }
}
