import Foundation

/// Mediensammlungen (Musik-Playlists, Filmsammlungen) – in derselben Datei wie die Mappen, damit
/// „Index zurücksetzen“ sie nicht löscht. Einträge verweisen über die feste Kennung auf den Index, nicht über Pfade.
extension CollectionStore {
    static func createMediaCollectionTables(in database: SQLiteDatabase) throws {
        try database.execute("""
            CREATE TABLE IF NOT EXISTS media_collections (
                id         INTEGER PRIMARY KEY,
                kind       TEXT NOT NULL,
                name       TEXT NOT NULL,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL
            );

            -- Song: track_title/track_disc gesetzt; ganzes Album bzw. Film: '' und 0 (damit UNIQUE greift).
            CREATE TABLE IF NOT EXISTS media_collection_entries (
                id            INTEGER PRIMARY KEY,
                collection_id INTEGER NOT NULL REFERENCES media_collections(id) ON DELETE CASCADE,
                position      INTEGER NOT NULL,
                item_key      TEXT    NOT NULL,
                track_title   TEXT    NOT NULL DEFAULT '',
                track_disc    INTEGER NOT NULL DEFAULT 0,
                title         TEXT    NOT NULL,
                artist        TEXT,
                album         TEXT,
                year          INTEGER,
                artwork       TEXT,
                added_at      REAL    NOT NULL,
                UNIQUE (collection_id, item_key, track_title, track_disc)
            );
            CREATE INDEX IF NOT EXISTS media_collection_entries_order
                ON media_collection_entries(collection_id, position);
            """)
    }

    // MARK: Sammlungen

    func mediaCollections() throws -> [MediaCollectionSummary] {
        let statement = try database.prepare("""
            SELECT c.id, c.kind, c.name, c.created_at, c.updated_at,
                   COUNT(e.id), COALESCE(SUM(e.track_title <> ''), 0)
            FROM media_collections c LEFT JOIN media_collection_entries e ON e.collection_id = c.id
            GROUP BY c.id ORDER BY c.updated_at DESC
            """)
        try statement.bind([])
        var result: [MediaCollectionSummary] = []
        while try statement.step() {
            guard let collection = Self.mediaCollection(statement) else { continue }
            result.append(MediaCollectionSummary(
                collection: collection, entryCount: statement.int(5), songCount: statement.int(6), artworks: []
            ))
        }
        // Bis zu vier verschiedene Cover je Sammlung, in der Reihenfolge der Einträge.
        let artworks = try database.prepare("""
            SELECT collection_id, artwork FROM media_collection_entries
            WHERE artwork IS NOT NULL AND artwork <> '' ORDER BY collection_id, position
            """)
        try artworks.bind([])
        var byCollection: [Int64: [String]] = [:]
        while try artworks.step() {
            guard let file = artworks.text(1) else { continue }
            let id = artworks.int64(0)
            if byCollection[id, default: []].count < 4, !byCollection[id, default: []].contains(file) {
                byCollection[id, default: []].append(file)
            }
        }
        return result.map { summary in
            var summary = summary
            summary.artworks = byCollection[summary.id] ?? []
            return summary
        }
    }

    func mediaCollection(id: Int64) throws -> MediaCollection? {
        let statement = try database.prepare("SELECT id, kind, name, created_at, updated_at FROM media_collections WHERE id = ?")
        try statement.bind([.int(id)])
        guard try statement.step() else { return nil }
        return Self.mediaCollection(statement)
    }

    func createMediaCollection(kind: MediaCollectionKind, name: String, now: Date = .now) throws -> MediaCollection {
        try database.prepare("INSERT INTO media_collections(kind, name, created_at, updated_at) VALUES (?, ?, ?, ?)")
            .run([.text(kind.rawValue), .text(name), .double(now.timeIntervalSince1970), .double(now.timeIntervalSince1970)])
        let id = try lastInsertedID()
        return MediaCollection(id: id, kind: kind, name: name, createdAt: now, updatedAt: now)
    }

    func renameMediaCollection(id: Int64, to name: String, now: Date = .now) throws {
        try database.prepare("UPDATE media_collections SET name = ?, updated_at = ? WHERE id = ?")
            .run([.text(name), .double(now.timeIntervalSince1970), .int(id)])
    }

    func deleteMediaCollection(id: Int64) throws {
        try database.prepare("DELETE FROM media_collections WHERE id = ?").run([.int(id)])
    }

    // MARK: Einträge

    func mediaCollectionEntries(collectionID: Int64) throws -> [MediaCollectionEntry] {
        let statement = try database.prepare("""
            SELECT id, position, item_key, track_title, track_disc, title, artist, album, year, artwork, added_at
            FROM media_collection_entries WHERE collection_id = ? ORDER BY position, id
            """)
        try statement.bind([.int(collectionID)])
        var result: [MediaCollectionEntry] = []
        while try statement.step() {
            let track = statement.text(3) ?? ""
            let disc = statement.int(4)
            result.append(MediaCollectionEntry(
                id: statement.int64(0),
                position: statement.int(1),
                candidate: MediaCollectionCandidate(
                    itemKey: statement.text(2) ?? "",
                    trackTitle: track.isEmpty ? nil : track,
                    trackDisc: track.isEmpty || disc == 0 ? nil : disc,
                    title: statement.text(5) ?? "",
                    artist: statement.text(6),
                    album: statement.text(7),
                    year: statement.optionalInt(8),
                    artwork: statement.text(9)
                ),
                addedAt: Date(timeIntervalSince1970: statement.double(10))
            ))
        }
        return result
    }

    /// Hängt den Eintrag ans Ende an. - Returns: false, wenn er schon in der Sammlung liegt.
    @discardableResult
    func addMediaCollectionEntry(_ candidate: MediaCollectionCandidate, to collectionID: Int64, now: Date = .now) throws -> Bool {
        try addMediaCollectionEntries([candidate], to: collectionID, now: now) > 0
    }

    /// Hängt mehrere Einträge in dieser Reihenfolge an (z. B. alle Songs eines Albums); schon vorhandene werden
    /// übersprungen. - Returns: Anzahl der neuen Einträge.
    @discardableResult
    func addMediaCollectionEntries(_ candidates: [MediaCollectionCandidate], to collectionID: Int64, now: Date = .now) throws -> Int {
        try database.transaction {
            let next = try database.prepare("SELECT COALESCE(MAX(position), -1) + 1 FROM media_collection_entries WHERE collection_id = ?")
            try next.bind([.int(collectionID)])
            var position = try next.step() ? next.int(0) : 0
            var added = 0
            for candidate in candidates where try insertEntry(candidate, at: position, in: collectionID, now: now) {
                position += 1
                added += 1
            }
            if added > 0 { try touchMediaCollection(collectionID, now: now) }
            return added
        }
    }

    /// Ein ganzes Album an seiner Stelle durch seine Songs ersetzen (ältere Playlists).
    func expandMediaCollectionEntry(_ entryID: Int64, into songs: [MediaCollectionCandidate], collectionID: Int64) throws {
        try database.transaction {
            let find = try database.prepare("SELECT position FROM media_collection_entries WHERE id = ? AND collection_id = ?")
            try find.bind([.int(entryID), .int(collectionID)])
            guard try find.step() else { return }
            let position = find.int(0)
            try database.prepare("DELETE FROM media_collection_entries WHERE id = ?").run([.int(entryID)])
            // Platz schaffen: alles dahinter rückt um die Zahl der Songs nach hinten.
            try database.prepare("""
                UPDATE media_collection_entries SET position = position + ? WHERE collection_id = ? AND position > ?
                """)
                .run([.int(Int64(songs.count)), .int(collectionID), .int(Int64(position))])
            var next = position
            for song in songs where try insertEntry(song, at: next, in: collectionID, now: .now) { next += 1 }
        }
    }

    /// Fügt einen Eintrag ein (ohne eigene Transaktion). - Returns: false, wenn er schon in der Sammlung liegt.
    private func insertEntry(_ candidate: MediaCollectionCandidate, at position: Int, in collectionID: Int64, now: Date) throws -> Bool {
        try database.prepare("""
            INSERT OR IGNORE INTO media_collection_entries(collection_id, position, item_key, track_title, track_disc,
                title, artist, album, year, artwork, added_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """)
            .run([
                .int(collectionID), .int(Int64(position)), .text(candidate.itemKey), .text(candidate.trackTitle ?? ""),
                .int(Int64(candidate.trackDisc ?? 0)), .text(candidate.title), .optionalText(candidate.artist),
                .optionalText(candidate.album), candidate.year.map { .int(Int64($0)) } ?? .null,
                .optionalText(candidate.artwork), .double(now.timeIntervalSince1970)
            ])
        return try changes() > 0
    }

    /// Nimmt Einträge (über ihre Kennung) aus der Sammlung – für das Häkchen im Menü, z. B. alle Songs eines Albums.
    func removeMediaCollectionEntries(_ candidates: [MediaCollectionCandidate], from collectionID: Int64, now: Date = .now) throws {
        try database.transaction {
            let delete = try database.prepare("""
                DELETE FROM media_collection_entries
                WHERE collection_id = ? AND item_key = ? AND track_title = ? AND track_disc = ?
                """)
            for candidate in candidates {
                try delete.run([
                    .int(collectionID), .text(candidate.itemKey), .text(candidate.trackTitle ?? ""), .int(Int64(candidate.trackDisc ?? 0))
                ])
            }
            try touchMediaCollection(collectionID, now: now)
        }
    }

    func removeMediaCollectionEntries(ids: [Int64], from collectionID: Int64, now: Date = .now) throws {
        try database.transaction {
            let delete = try database.prepare("DELETE FROM media_collection_entries WHERE id = ? AND collection_id = ?")
            for id in ids { try delete.run([.int(id), .int(collectionID)]) }
            try touchMediaCollection(collectionID, now: now)
        }
    }

    /// Neue Reihenfolge: die Einträge in dieser Folge.
    func reorderMediaCollection(_ collectionID: Int64, entryIDs: [Int64], now: Date = .now) throws {
        try database.transaction {
            let update = try database.prepare("UPDATE media_collection_entries SET position = ? WHERE id = ? AND collection_id = ?")
            for (position, id) in entryIDs.enumerated() { try update.run([.int(Int64(position)), .int(id), .int(collectionID)]) }
            try touchMediaCollection(collectionID, now: now)
        }
    }

    /// Momentaufnahme auffrischen (z. B. ein neues Cover), ohne die Sammlung als geändert zu markieren.
    func updateMediaCollectionSnapshots(_ entries: [MediaCollectionEntry]) throws {
        try database.transaction {
            let update = try database.prepare("""
                UPDATE media_collection_entries SET title = ?, artist = ?, album = ?, year = ?, artwork = ? WHERE id = ?
                """)
            for entry in entries {
                let candidate = entry.candidate
                try update.run([
                    .text(candidate.title), .optionalText(candidate.artist), .optionalText(candidate.album),
                    candidate.year.map { .int(Int64($0)) } ?? .null, .optionalText(candidate.artwork), .int(entry.id)
                ])
            }
        }
    }

    /// Mitgliedschaften für die Häkchen im Menü: Schlüssel → Sammlungen.
    func mediaCollectionMemberships() throws -> [String: Set<Int64>] {
        let statement = try database.prepare("SELECT collection_id, item_key, track_title, track_disc FROM media_collection_entries")
        try statement.bind([])
        var result: [String: Set<Int64>] = [:]
        while try statement.step() {
            let track = statement.text(2) ?? ""
            let disc = statement.int(3)
            let key = MediaCollectionEntry.membershipKey(
                itemKey: statement.text(1) ?? "", trackTitle: track.isEmpty ? nil : track, trackDisc: track.isEmpty || disc == 0 ? nil : disc
            )
            result[key, default: []].insert(statement.int64(0))
        }
        return result
    }

    // MARK: Hilfen

    private func touchMediaCollection(_ id: Int64, now: Date) throws {
        try database.prepare("UPDATE media_collections SET updated_at = ? WHERE id = ?")
            .run([.double(now.timeIntervalSince1970), .int(id)])
    }

    private func lastInsertedID() throws -> Int64 {
        let statement = try database.prepare("SELECT last_insert_rowid()")
        try statement.bind([])
        return try statement.step() ? statement.int64(0) : 0
    }

    private func changes() throws -> Int {
        let statement = try database.prepare("SELECT changes()")
        try statement.bind([])
        return try statement.step() ? statement.int(0) : 0
    }

    private static func mediaCollection(_ statement: SQLiteStatement) -> MediaCollection? {
        guard let kind = MediaCollectionKind(rawValue: statement.text(1) ?? "") else { return nil }
        return MediaCollection(
            id: statement.int64(0), kind: kind, name: statement.text(2) ?? "",
            createdAt: Date(timeIntervalSince1970: statement.double(3)),
            updatedAt: Date(timeIntervalSince1970: statement.double(4))
        )
    }
}
