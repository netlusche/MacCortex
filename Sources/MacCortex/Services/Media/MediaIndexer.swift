import Foundation

struct MediaSyncProgress: Sendable, Equatable {
    enum Phase: Sendable, Equatable {
        case listing
        case reading
        case profiles
    }

    var phase: Phase
    var processed = 0
    var total = 0
    var current: String?
}

struct MediaSyncSummary: Sendable, Equatable {
    var added = 0
    var updated = 0
    var unchanged = 0
    var removed = 0
    /// Ordner ohne Musik bzw. Filme.
    var skipped = 0
    /// Nicht lesbar – bekannte Angaben bleiben erhalten.
    var failed = 0
    /// Neu eingebettete Steckbriefe.
    var embedded = 0
    var duration: TimeInterval = 0
}

/// Gleicht eine Mediathek mit dem Index ab: Fundorte lesen, zu Einträgen zusammenführen, Steckbriefe einbetten.
///
/// Sicherheitsregeln – eine Mediathek auf einem Netzlaufwerk ist oft nicht eingebunden:
/// - Ist der Ordner nicht erreichbar oder plötzlich leer, wird **nichts** gelöscht.
/// - Unlesbare Unterordner schützen ihre bekannten Fundorte.
/// - Gelöscht wird nur, was bei einer vollständigen Ordnerliste fehlt.
struct MediaIndexer: Sendable {
    let store: IndexStore
    let gate: PauseGate
    var scanner = MediaScanner()
    var artwork: MediaArtworkStore?
    /// Einstellung „Bevorzugte Filmfassung“ – bestimmt den bevorzugten Fundort (Pfad des Steckbriefs).
    var preference: FilmVersionPreference = .original
    var batchSize = 16

    func sync(
        _ library: MediaLibrary,
        embedder: TextEmbedder,
        progress: @Sendable (MediaSyncProgress) async -> Void
    ) async throws -> MediaSyncSummary {
        let started = Date()
        var summary = MediaSyncSummary()
        var expectedDimensions = try await checkModel(embedder)

        // 1. Ordnerliste – ohne eine Datei zu öffnen.
        await progress(MediaSyncProgress(phase: .listing))
        let listing = try scanner.list(library)
        let known = try await store.mediaLocations(libraryID: library.id)
        // Leer, obwohl Fundorte bekannt sind: eher ein nicht eingebundenes Laufwerk als eine geleerte Mediathek.
        if listing.candidates.isEmpty, !known.isEmpty {
            throw MediaSyncError.libraryUnavailable(library.name)
        }

        // 2. Neue und geänderte Fundorte lesen; jeder Eintrag wird gleich durchsuchbar.
        let seen = Set(listing.candidates.map(\.path))
        // Neu, geändert oder mit älterem Stand des Scanners gelesen.
        let scanVersion = MediaScanner.scanVersion(for: library.kind)
        let changed = listing.candidates.filter { candidate in
            guard let stored = known[candidate.path] else { return true }
            return stored.signature != candidate.signature || stored.scanVersion < scanVersion
        }
        summary.unchanged = listing.candidates.count - changed.count
        var noLongerMedia: [String] = []
        for (index, candidate) in changed.enumerated() {
            await gate.waitIfPaused()
            try Task.checkCancellation()
            await progress(MediaSyncProgress(
                phase: .reading, processed: index, total: changed.count, current: Self.displayName(candidate)
            ))
            let scan: MediaLocationScan?
            do {
                scan = try await scanner.read(candidate)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                summary.failed += 1
                continue
            }
            guard let scan else {
                summary.skipped += 1
                if known[candidate.path] != nil { noLongerMedia.append(candidate.path) }
                continue
            }

            let saved = try await store.saveMediaLocation(scan, libraryID: library.id, scanVersion: scanVersion)
            if known[candidate.path] == nil { summary.added += 1 } else { summary.updated += 1 }
            if let data = scan.artwork { try await saveArtwork(data, itemID: saved.itemID, groupKey: candidate.name.groupKey) }
            for itemID in [saved.itemID] + (saved.previousItemID.map { [$0] } ?? []) {
                if try await updateProfile(itemID, embedder: embedder, expectedDimensions: &expectedDimensions) {
                    summary.embedded += 1
                }
            }
        }
        await progress(MediaSyncProgress(phase: .reading, processed: changed.count, total: changed.count))

        // 3. Verschwundene Fundorte – nur bei vollständiger Liste, unlesbare Ordner bleiben geschützt.
        let protectedFolders = listing.unreadableFolders.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        let vanished = known.keys.filter { path in
            !seen.contains(path) && !protectedFolders.contains { path.hasPrefix($0) }
        } + noLongerMedia
        try await store.deleteMediaLocations(paths: vanished.sorted())
        summary.removed = vanished.count

        // 4. Übrige Steckbriefe: betroffene Einträge, abgebrochene Läufe.
        summary.embedded += try await rebuildProfiles(
            embedder: embedder, expectedDimensions: &expectedDimensions, progress: progress
        )

        try await store.setMediaLibraryLastSync(id: library.id, date: Date())
        summary.duration = Date().timeIntervalSince(started)
        return summary
    }

    /// Erstellt fehlende oder veraltete Steckbriefe aus den gespeicherten Angaben – ohne die Laufwerke
    /// zu lesen (z. B. nach „Index neu aufbauen“). - Returns: Anzahl neu eingebetteter Steckbriefe.
    func rebuildProfiles(embedder: TextEmbedder, progress: @Sendable (MediaSyncProgress) async -> Void = { _ in }) async throws -> Int {
        var expectedDimensions = try await checkModel(embedder)
        return try await rebuildProfiles(embedder: embedder, expectedDimensions: &expectedDimensions, progress: progress)
    }

    /// Entfernt eine Mediathek; Einträge mit Fundorten in anderen Mediatheken bekommen einen neuen Steckbrief.
    func removeLibrary(_ library: MediaLibrary, embedder: TextEmbedder) async throws {
        try await store.removeMediaLibrary(id: library.id)
        _ = try await rebuildProfiles(embedder: embedder)
    }

    // MARK: Steckbriefe

    private func rebuildProfiles(
        embedder: TextEmbedder, expectedDimensions: inout Int?, progress: @Sendable (MediaSyncProgress) async -> Void
    ) async throws -> Int {
        let pending = try await store.mediaItemsNeedingProfile()
        var embedded = 0
        for (index, itemID) in pending.enumerated() {
            await gate.waitIfPaused()
            try Task.checkCancellation()
            await progress(MediaSyncProgress(phase: .profiles, processed: index, total: pending.count))
            if try await updateProfile(itemID, embedder: embedder, expectedDimensions: &expectedDimensions) {
                embedded += 1
            }
        }
        return embedded
    }

    /// Baut den Steckbrief eines Eintrags; eingebettet wird nur, wenn sich sein Text geändert hat.
    /// - Returns: `true`, wenn neu eingebettet wurde.
    private func updateProfile(_ itemID: Int64, embedder: TextEmbedder, expectedDimensions: inout Int?) async throws -> Bool {
        guard let details = try await store.mediaItemDetails(id: itemID) else { return false }
        let versions = MediaProfile.orderedVersions(details.locations, kind: details.kind, preference: preference)
        guard let preferred = versions.first?.primary,
              let summary = MediaProfile.summary(ofVersions: versions, film: details.film) else {
            return false
        }
        let chunks = MediaProfile.chunks(kind: details.kind, locations: details.locations, film: details.film)
        // Zeitraum-Filter: wann der Eintrag in die Sammlung kam – das Datum der ältesten Fassung.
        let added = details.locations.map(\.mtime).min() ?? preferred.mtime
        let contentHash = ProcessingVersion.contentHash(of: chunks)

        if let state = try await store.mediaProfileState(itemID: itemID), state.contentHash == contentHash {
            try await store.moveMediaProfile(
                itemID: itemID, to: preferred.path, size: preferred.size, mtime: added, summary: summary
            )
            return false
        }

        let vectors = try await embed(chunks.map(\.text), embedder: embedder)
        let dimensions = vectors.first?.count ?? 0
        if let expected = expectedDimensions, expected != dimensions {
            throw SyncError.dimensionMismatch(expected: expected, actual: dimensions)
        }
        if expectedDimensions == nil {
            expectedDimensions = dimensions
            try await store.setMeta(.embeddingModel, embedder.modelName)
            try await store.setMeta(.embeddingDimensions, String(dimensions))
        }
        let stored = zip(chunks, vectors).enumerated().map { ordinal, pair in
            StoredChunk(ordinal: ordinal, location: pair.0.location, text: pair.0.text, embedding: pair.1)
        }
        try await store.saveMediaProfile(
            itemID: itemID, kind: details.kind, path: preferred.path, size: preferred.size, mtime: added,
            contentHash: contentHash, chunks: stored, summary: summary
        )
        return true
    }

    // MARK: Hilfsfunktionen

    /// Passt das Embedding-Modell zum Index? - Returns: die festgelegte Dimension, falls schon bekannt.
    private func checkModel(_ embedder: TextEmbedder) async throws -> Int? {
        if let indexed = try await store.meta(.embeddingModel),
           OllamaModel.normalizedName(indexed) != OllamaModel.normalizedName(embedder.modelName),
           try await store.stats().hasEmbeddings {
            throw SyncError.embeddingModelMismatch(indexed: indexed, selected: embedder.modelName)
        }
        return try await store.meta(.embeddingDimensions).flatMap(Int.init)
    }

    private func embed(_ texts: [String], embedder: TextEmbedder) async throws -> [[Float]] {
        var vectors: [[Float]] = []
        var start = 0
        while start < texts.count {
            try Task.checkCancellation()
            let batch = Array(texts[start..<min(start + batchSize, texts.count)])
            do {
                vectors += try await embedder.embed(batch)
            } catch OllamaError.notReachable {
                throw SyncError.ollamaUnavailable
            } catch OllamaError.modelNotFound {
                throw SyncError.embeddingModelMissing(embedder.modelName)
            }
            start += batchSize
        }
        guard vectors.count == texts.count else { throw OllamaError.invalidResponse }
        return vectors
    }

    /// Cover nur einmal je Eintrag speichern.
    private func saveArtwork(_ data: Data, itemID: Int64, groupKey: String) async throws {
        guard let artwork, try await store.mediaItemDetails(id: itemID)?.artworkFile == nil,
              let file = artwork.save(data, groupKey: groupKey) else { return }
        try await store.setMediaArtwork(itemID: itemID, file: file)
    }

    private static func displayName(_ candidate: MediaCandidate) -> String {
        switch candidate.name {
        case .album(let artist, let album): "\(artist) – \(album)"
        case .film(let title, let year): year.map { "\(title) (\($0))" } ?? title
        }
    }
}
