import Foundation

/// Mediatheken im Index: eigene Tabellen für Mediatheken, Einträge (Album/Film), Fundorte und Titel.
/// Der Steckbrief jedes Eintrags steht als Zeile in `files` (`media_kind` gesetzt) samt Abschnitten in
/// `chunks` – so finden ihn Suche, Chat und „Ähnliche Dokumente“. Der Dokument-Abgleich sieht diese
/// Zeilen nicht (`allFiles()` lässt sie aus).
extension IndexStore {
    static func migrateMedia(_ database: SQLiteDatabase, fileColumns: Set<String>) throws {
        try database.execute("""
            CREATE TABLE IF NOT EXISTS media_libraries (
                id          INTEGER PRIMARY KEY,
                name        TEXT NOT NULL,
                kind        TEXT NOT NULL,
                root_path   TEXT NOT NULL UNIQUE,
                remount_url TEXT,
                language    TEXT,
                last_sync   REAL,
                created_at  REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS media_items (
                id            INTEGER PRIMARY KEY,
                kind          TEXT NOT NULL,
                group_key     TEXT NOT NULL UNIQUE,
                title         TEXT,
                artist        TEXT,
                year          INTEGER,
                genre         TEXT,
                duration      REAL,
                artwork_file  TEXT,
                needs_profile INTEGER NOT NULL DEFAULT 1,
                updated_at    REAL NOT NULL
            );

            CREATE TABLE IF NOT EXISTS media_locations (
                id         INTEGER PRIMARY KEY,
                item_id    INTEGER NOT NULL REFERENCES media_items(id) ON DELETE CASCADE,
                library_id INTEGER NOT NULL REFERENCES media_libraries(id) ON DELETE CASCADE,
                path       TEXT NOT NULL UNIQUE,
                signature  TEXT NOT NULL,
                mtime      REAL NOT NULL,
                size       INTEGER NOT NULL,
                title      TEXT NOT NULL,
                artist     TEXT,
                year       INTEGER,
                genre      TEXT,
                format     TEXT,
                lossless   INTEGER NOT NULL DEFAULT 0,
                duration   REAL,
                width      INTEGER,
                height     INTEGER,
                subtitles  TEXT,
                scanned_at REAL NOT NULL
            );

            CREATE INDEX IF NOT EXISTS idx_media_locations_item ON media_locations(item_id);
            CREATE INDEX IF NOT EXISTS idx_media_locations_library ON media_locations(library_id);

            CREATE TABLE IF NOT EXISTS media_tracks (
                location_id INTEGER NOT NULL REFERENCES media_locations(id) ON DELETE CASCADE,
                ordinal     INTEGER NOT NULL,
                disc        INTEGER,
                number      INTEGER,
                title       TEXT NOT NULL,
                file_name   TEXT NOT NULL,
                PRIMARY KEY (location_id, ordinal)
            );
            """)
        if !fileColumns.contains("media_kind") {
            try database.execute("""
                ALTER TABLE files ADD COLUMN media_kind TEXT;
                ALTER TABLE files ADD COLUMN media_item_id INTEGER REFERENCES media_items(id) ON DELETE CASCADE;
                UPDATE meta SET value = '\(schemaVersion)' WHERE key = '\(IndexMetaKey.schemaVersion.rawValue)' AND value = '3';
                """)
        }
        try database.execute("CREATE INDEX IF NOT EXISTS idx_files_media_item ON files(media_item_id)")
        // Filmangaben von TMDb und die Zuordnung „Name aus dem Dateinamen → TMDb-Nummer“.
        try database.execute("""
            CREATE TABLE IF NOT EXISTS media_tmdb_movies (
                tmdb_id     INTEGER PRIMARY KEY,
                data        TEXT NOT NULL,
                poster_file TEXT,
                fetched_at  REAL NOT NULL
            );
            CREATE TABLE IF NOT EXISTS media_tmdb_links (
                name_key   TEXT PRIMARY KEY,
                tmdb_id    INTEGER,
                status     TEXT NOT NULL,
                title      TEXT,
                year       INTEGER,
                updated_at REAL NOT NULL
            );
            """)
        // Embeddings der Genre-Begriffe für Musikfragen im Chat (Zwischenspeicher, je Modell).
        try database.execute("""
            CREATE TABLE IF NOT EXISTS media_genre_embeddings (
                model     TEXT NOT NULL,
                term      TEXT NOT NULL,
                embedding BLOB NOT NULL,
                PRIMARY KEY (model, term)
            )
            """)

        // Sprachen je Datei und Stand des Lesens (Schritt 1c).
        let locationColumns = try columnNames(of: "media_locations", in: database)
        if !locationColumns.contains("part") {
            // CD bzw. Teil eines Albums/Films, der auf mehrere Ordner/Dateien verteilt ist.
            try database.execute("ALTER TABLE media_locations ADD COLUMN part INTEGER")
        }
        if !locationColumns.contains("scan_version") {
            try database.execute("""
                ALTER TABLE media_locations ADD COLUMN scan_version INTEGER NOT NULL DEFAULT 1;
                ALTER TABLE media_locations ADD COLUMN audio_languages TEXT;
                ALTER TABLE media_locations ADD COLUMN subtitle_languages TEXT;
                """)
        }
    }

    // MARK: Mediatheken

    /// Legt eine Mediathek an. Der Ordner wird mit aufgelösten symbolischen Links gespeichert –
    /// so wie die Ordnerliste ihre Pfade liefert (z. B. `/private/var/…` statt `/var/…`).
    func addMediaLibrary(
        name: String, kind: MediaLibraryKind, rootPath: String, remountURL: String? = nil, language: String? = nil
    ) throws -> MediaLibrary {
        let rootPath = Self.realPath(rootPath)
        try database.prepare("""
            INSERT INTO media_libraries(name, kind, root_path, remount_url, language, created_at) VALUES (?, ?, ?, ?, ?, ?)
            """).run([
                .text(name), .text(kind.rawValue), .text(rootPath), .optionalText(remountURL), .optionalText(language),
                .double(Date().timeIntervalSince1970)
            ])
        return MediaLibrary(
            id: database.lastInsertRowID, name: name, kind: kind, rootPath: rootPath,
            remountURL: remountURL, language: language, lastSync: nil
        )
    }

    func mediaLibraries() throws -> [MediaLibrary] {
        let statement = try database.prepare(
            "SELECT id, name, kind, root_path, remount_url, language, last_sync FROM media_libraries ORDER BY id"
        )
        try statement.bind([])
        var result: [MediaLibrary] = []
        while try statement.step() {
            guard let kind = MediaLibraryKind(rawValue: statement.text(2) ?? "") else { continue }
            result.append(MediaLibrary(
                id: statement.int64(0), name: statement.text(1) ?? "", kind: kind, rootPath: statement.text(3) ?? "",
                remountURL: statement.text(4), language: statement.text(5),
                lastSync: statement.optionalDouble(6).map(Date.init(timeIntervalSince1970:))
            ))
        }
        return result
    }

    func setMediaLibraryLastSync(id: Int64, date: Date) throws {
        try database.prepare("UPDATE media_libraries SET last_sync = ? WHERE id = ?")
            .run([.double(date.timeIntervalSince1970), .int(id)])
    }

    /// Entfernt eine Mediathek samt ihren Fundorten. Einträge ohne Fundort verschwinden mit ihrem Steckbrief.
    /// - Returns: Einträge, die weitere Fundorte haben und deren Steckbrief neu entstehen muss.
    @discardableResult
    func removeMediaLibrary(id: Int64) throws -> [Int64] {
        try database.transaction {
            let affected = try itemIDs(sql: "SELECT DISTINCT item_id FROM media_locations WHERE library_id = ?", [.int(id)])
            try database.prepare("DELETE FROM media_libraries WHERE id = ?").run([.int(id)])
            try markNeedsProfile(affected)
            try deleteOrphanMediaItems()
            return try existingItems(affected)
        }
    }

    /// Anzahl der Alben bzw. Filme je Mediathek – CDs bzw. Teile eines Eintrags zählen einmal.
    func mediaLocationCounts() throws -> [Int64: Int] {
        let statement = try database.prepare("SELECT library_id, COUNT(DISTINCT item_id) FROM media_locations GROUP BY library_id")
        try statement.bind([])
        var counts: [Int64: Int] = [:]
        while try statement.step() { counts[statement.int64(0)] = statement.int(1) }
        return counts
    }

    /// Alle Steckbriefe als veraltet markieren (z. B. nach einem Sprachwechsel) – sie werden aus den
    /// gespeicherten Angaben neu gebaut, ohne die Laufwerke zu lesen.
    func markAllMediaItemsNeedProfile(kind: MediaItemKind? = nil) throws {
        if let kind {
            try database.prepare("UPDATE media_items SET needs_profile = 1 WHERE kind = ?").run([.text(kind.rawValue)])
        } else {
            try database.execute("UPDATE media_items SET needs_profile = 1")
        }
    }

    /// Niedrigster Stand des Scanners je Mediathek – liegt er unter dem aktuellen, wird neu gelesen.
    func mediaMinimumScanVersions() throws -> [Int64: Int] {
        let statement = try database.prepare("SELECT library_id, MIN(scan_version) FROM media_locations GROUP BY library_id")
        try statement.bind([])
        var result: [Int64: Int] = [:]
        while try statement.step() { result[statement.int64(0)] = statement.int(1) }
        return result
    }

    /// Aktueller Stand der Zuordnung (siehe `IndexMetaKey.mediaGroupingVersion`).
    /// 2: CDs/Teile zusammengeführt · 3: Titel mehrteiliger Einträge ohne CD-Angabe.
    static let mediaGroupingVersion = 3

    /// Ordnet vorhandene Fundorte allein anhand ihrer Pfade neu ihren Einträgen zu – ohne die Laufwerke zu
    /// lesen (z. B. CDs eines Albums in eigenen Ordnern). Betroffene Einträge bekommen einen neuen Steckbrief,
    /// leere verschwinden; Cover werden übernommen. Läuft einmal je Stand.
    /// - Returns: Anzahl neu zugeordneter Fundorte.
    @discardableResult
    func regroupMediaLocationsIfNeeded() throws -> Int {
        guard try meta(.mediaGroupingVersion).flatMap(Int.init) ?? 1 < Self.mediaGroupingVersion else { return 0 }
        return try database.transaction {
            let changed = try reassignMediaLocations()
            // Mehrteilige Einträge: Steckbrief neu (z. B. Titel ohne „(1)“) – aus den gespeicherten Angaben.
            try database.execute("""
                UPDATE media_items SET needs_profile = 1
                WHERE id IN (SELECT item_id FROM media_locations WHERE part IS NOT NULL)
                """)
            try setMeta(.mediaGroupingVersion, String(Self.mediaGroupingVersion))
            return changed
        }
    }

    /// Nach neuen oder geänderten TMDb-Zuordnungen: Filme mit derselben TMDb-Nummer zu einem Eintrag
    /// zusammenführen (bzw. wieder trennen), Poster übernehmen. - Returns: Anzahl neu zugeordneter Fundorte.
    @discardableResult
    func applyFilmLinks() throws -> Int {
        try database.transaction { try reassignMediaLocations() }
    }

    /// Ordnet alle Fundorte anhand ihrer Pfade (und der TMDb-Zuordnungen) ihren Einträgen zu – ohne Dateizugriff.
    /// Muss in einer Transaktion laufen.
    private func reassignMediaLocations() throws -> Int {
        do {
            let statement = try database.prepare("""
                SELECT l.id, l.item_id, l.path, l.part, b.kind, i.group_key, i.artwork_file FROM media_locations l
                JOIN media_libraries b ON b.id = l.library_id JOIN media_items i ON i.id = l.item_id
                """)
            try statement.bind([])
            var rows: [(id: Int64, itemID: Int64, path: String, part: Int?, kind: MediaLibraryKind, key: String, artwork: String?)] = []
            while try statement.step() {
                guard let path = statement.text(2), let kind = MediaLibraryKind(rawValue: statement.text(4) ?? "") else { continue }
                rows.append((statement.int64(0), statement.int64(1), path, statement.optionalInt(3), kind,
                             statement.text(5) ?? "", statement.text(6)))
            }

            let now = Date().timeIntervalSince1970
            let upsertItem = try database.prepare("""
                INSERT INTO media_items(kind, group_key, title, needs_profile, updated_at) VALUES (?, ?, ?, 1, ?)
                ON CONFLICT(group_key) DO UPDATE SET needs_profile = 1, updated_at = excluded.updated_at
                """)
            let moveLocation = try database.prepare("UPDATE media_locations SET item_id = ?, part = ? WHERE id = ?")
            let keepArtwork = try database.prepare(
                "UPDATE media_items SET artwork_file = ? WHERE id = ? AND artwork_file IS NULL"
            )
            var changed = 0
            var affected: [Int64] = []
            let links = try filmLinkTargets()
            for row in rows {
                let naming = MediaNaming.name(forPath: row.path, kind: row.kind)
                let key = Self.itemKey(for: naming.name, links: links)
                guard key != row.key || naming.part != row.part else { continue }
                let title: String = switch naming.name {
                case .album(_, let album): album
                case .film(let title, _): title
                }
                try upsertItem.run([.text(naming.name.itemKind.rawValue), .text(key), .text(title), .double(now)])
                let itemID = try singleID("SELECT id FROM media_items WHERE group_key = ?", [.text(key)])
                try moveLocation.run([.int(itemID), Self.optionalInt(naming.part), .int(row.id)])
                if let artwork = row.artwork { try keepArtwork.run([.text(artwork), .int(itemID)]) }
                affected += [row.itemID, itemID]
                changed += 1
            }
            try markNeedsProfile(affected)
            try deleteOrphanMediaItems()
            // Poster der TMDb-Filme als Bild des Eintrags.
            try database.execute("""
                UPDATE media_items SET artwork_file = (
                    SELECT m.poster_file FROM media_tmdb_movies m WHERE media_items.group_key = 'film|tmdb:' || m.tmdb_id
                )
                WHERE group_key LIKE 'film|tmdb:%' AND EXISTS (
                    SELECT 1 FROM media_tmdb_movies m
                    WHERE media_items.group_key = 'film|tmdb:' || m.tmdb_id AND m.poster_file IS NOT NULL
                )
                """)
            return changed
        }
    }

    // MARK: TMDb

    /// Gruppenschlüssel eines Eintrags: bei Filmen mit TMDb-Zuordnung „film|tmdb:<Nummer>“ – so werden
    /// verschieden benannte Fassungen („Alien“, „Alien – Das unheimliche Wesen …“) ein Eintrag.
    static func itemKey(for name: MediaName, links: [String: Int]) -> String {
        if case .film = name, let id = links[name.groupKey] { return "film|tmdb:\(id)" }
        return name.groupKey
    }

    /// Bestätigte Zuordnungen (automatisch eindeutig oder von Hand): Name → TMDb-Nummer.
    func filmLinkTargets() throws -> [String: Int] {
        let statement = try database.prepare(
            "SELECT name_key, tmdb_id FROM media_tmdb_links WHERE tmdb_id IS NOT NULL AND status IN ('matched', 'manual')"
        )
        try statement.bind([])
        var result: [String: Int] = [:]
        while try statement.step() {
            if let key = statement.text(0) { result[key] = statement.int(1) }
        }
        return result
    }

    /// Filme (Name aus Datei- bzw. Ordnername), für die noch nicht bei TMDb gesucht wurde.
    /// Stand der TMDb-Suche – steigt er, werden „nicht gefundene“ Filme einmal neu gesucht.
    /// 2: Umlaute in üblicher Form · 3: Zusätze im Titel entfernt, genauer Titel mit anderem Jahr → Vorschlag.
    static let filmSearchVersion = 3

    /// Einmal je neuem Suchstand: „nicht gefundene“ Filme vergessen, damit der nächste Abgleich sie neu sucht.
    /// Von Hand gesetzte, abgelehnte und gefundene Zuordnungen bleiben. Gibt die Zahl zurück.
    @discardableResult
    func resetNotFoundFilmLinksIfNeeded() throws -> Int {
        guard try meta(.filmSearchVersion).flatMap(Int.init) ?? 1 < Self.filmSearchVersion else { return 0 }
        let count = try database.transaction { () -> Int in
            let statement = try database.prepare("SELECT COUNT(*) FROM media_tmdb_links WHERE status = 'notFound'")
            try statement.bind([])
            let count = try statement.step() ? statement.int(0) : 0
            try database.prepare("DELETE FROM media_tmdb_links WHERE status = 'notFound'").run([])
            return count
        }
        try setMeta(.filmSearchVersion, String(Self.filmSearchVersion))
        return count
    }

    func filmNamesWithoutLink() throws -> [(key: String, title: String, year: Int?)] {
        let known = Set(try filmLinks().keys)
        var result: [String: (title: String, year: Int?)] = [:]
        for path in try filmLocationPaths() {
            guard case .film(let title, let year) = MediaNaming.name(forPath: path, kind: .films).name else { continue }
            let key = MediaName.film(title: title, year: year).groupKey
            if !known.contains(key) { result[key] = (title, year) }
        }
        return result.keys.sorted().map { ($0, result[$0]!.title, result[$0]!.year) }
    }

    /// Alle Zuordnungen mit Status (matched, review, notFound, manual, rejected) und vermuteter Nummer.
    func filmLinks() throws -> [String: (tmdbID: Int?, status: String)] {
        let statement = try database.prepare("SELECT name_key, tmdb_id, status FROM media_tmdb_links")
        try statement.bind([])
        var result: [String: (tmdbID: Int?, status: String)] = [:]
        while try statement.step() {
            if let key = statement.text(0) { result[key] = (statement.optionalInt(1), statement.text(2) ?? "") }
        }
        return result
    }

    func setFilmLink(nameKey: String, tmdbID: Int?, status: String, title: String? = nil, year: Int? = nil) throws {
        try database.prepare("""
            INSERT INTO media_tmdb_links(name_key, tmdb_id, status, title, year, updated_at) VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(name_key) DO UPDATE SET tmdb_id = excluded.tmdb_id, status = excluded.status,
                title = COALESCE(excluded.title, media_tmdb_links.title), year = COALESCE(excluded.year, media_tmdb_links.year),
                updated_at = excluded.updated_at
            """).run([
                .text(nameKey), tmdbID.map { .int(Int64($0)) } ?? .null, .text(status), .optionalText(title),
                Self.optionalInt(year), .double(Date().timeIntervalSince1970)
            ])
    }

    func saveTMDbMovie(_ movie: TMDbMovie, posterFile: String?) throws {
        let json = (try? JSONEncoder().encode(movie)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        try database.prepare("""
            INSERT INTO media_tmdb_movies(tmdb_id, data, poster_file, fetched_at) VALUES (?, ?, ?, ?)
            ON CONFLICT(tmdb_id) DO UPDATE SET data = excluded.data,
                poster_file = COALESCE(excluded.poster_file, media_tmdb_movies.poster_file), fetched_at = excluded.fetched_at
            """).run([.int(Int64(movie.id)), .text(json), .optionalText(posterFile), .double(Date().timeIntervalSince1970)])
    }

    /// Stand der gespeicherten Filmangaben. 2: mit englischer Handlung (`TMDbMovie.englishOverview`).
    static let filmDetailsVersion = 2

    /// Filme, deren Angaben mit einem älteren Stand geladen wurden – leer, wenn alle aktuell sind.
    func tmdbMoviesNeedingRefresh() throws -> [Int] {
        guard try meta(.filmDetailsVersion).flatMap(Int.init) ?? 1 < Self.filmDetailsVersion else { return [] }
        let statement = try database.prepare("SELECT tmdb_id FROM media_tmdb_movies ORDER BY tmdb_id")
        try statement.bind([])
        var ids: [Int] = []
        while try statement.step() { ids.append(statement.int(0)) }
        return ids
    }

    func markTMDbMoviesRefreshed() throws {
        try setMeta(.filmDetailsVersion, String(Self.filmDetailsVersion))
    }

    func tmdbMovie(id: Int) throws -> TMDbMovie? {
        let statement = try database.prepare("SELECT data FROM media_tmdb_movies WHERE tmdb_id = ?")
        try statement.bind([.int(Int64(id))])
        guard try statement.step(), let json = statement.text(0) else { return nil }
        return try? JSONDecoder().decode(TMDbMovie.self, from: Data(json.utf8))
    }

    /// Namensschlüssel der Fundorte eines Eintrags (für Korrekturen „Anderen Film wählen“).
    func filmNameKeys(itemID: Int64) throws -> [String] {
        let statement = try database.prepare("SELECT path FROM media_locations WHERE item_id = ?")
        try statement.bind([.int(itemID)])
        var keys = Set<String>()
        while try statement.step() {
            guard let path = statement.text(0) else { continue }
            keys.insert(MediaNaming.name(forPath: path, kind: .films).name.groupKey)
        }
        return keys.sorted()
    }

    /// Einträge mit unsicherer Zuordnung („Filme prüfen“) samt vermuteter TMDb-Nummer.
    func filmsToReview() throws -> [(itemID: Int64, guess: Int?)] {
        // Unsichere Vorschläge und nicht gefundene Filme (ohne Vorschlag – zum Suchen oder „ohne Angaben“).
        let review = try filmLinks().filter { $0.value.status == "review" || $0.value.status == "notFound" }
        guard !review.isEmpty else { return [] }
        let statement = try database.prepare("""
            SELECT l.item_id, l.path FROM media_locations l JOIN media_libraries b ON b.id = l.library_id
            WHERE b.kind = 'films'
            """)
        try statement.bind([])
        var result: [Int64: Int?] = [:]
        while try statement.step() {
            guard let path = statement.text(1) else { continue }
            let key = MediaNaming.name(forPath: path, kind: .films).name.groupKey
            if let link = review[key] { result[statement.int64(0)] = link.tmdbID }
        }
        return result.keys.sorted().map { ($0, result[$0] ?? nil) }
    }

    private func filmLocationPaths() throws -> [String] {
        let statement = try database.prepare("""
            SELECT l.path FROM media_locations l JOIN media_libraries b ON b.id = l.library_id WHERE b.kind = 'films'
            """)
        try statement.bind([])
        var paths: [String] = []
        while try statement.step() { if let path = statement.text(0) { paths.append(path) } }
        return paths
    }

    // MARK: Fundorte

    /// Bekannte Fundorte einer Mediathek, nach Pfad.
    func mediaLocations(libraryID: Int64) throws -> [String: StoredMediaLocation] {
        let statement = try database.prepare(
            "SELECT id, item_id, path, signature, scan_version FROM media_locations WHERE library_id = ?"
        )
        try statement.bind([.int(libraryID)])
        var result: [String: StoredMediaLocation] = [:]
        while try statement.step() {
            guard let path = statement.text(2) else { continue }
            result[path] = StoredMediaLocation(
                id: statement.int64(0), itemID: statement.int64(1), path: path, signature: statement.text(3) ?? "",
                scanVersion: statement.int(4)
            )
        }
        return result
    }

    /// Speichert einen gelesenen Fundort samt Titeln und ordnet ihn seinem Eintrag zu (neu oder vorhanden).
    /// - Returns: der Eintrag und – falls der Fundort vorher zu einem anderen gehörte – dieser.
    func saveMediaLocation(
        _ scan: MediaLocationScan, libraryID: Int64, scanVersion: Int = 1
    ) throws -> (itemID: Int64, previousItemID: Int64?) {
        try database.transaction {
            let now = Date().timeIntervalSince1970
            let name = scan.candidate.name
            let key = Self.itemKey(for: name, links: try filmLinkTargets())
            try database.prepare("""
                INSERT INTO media_items(kind, group_key, title, needs_profile, updated_at) VALUES (?, ?, ?, 1, ?)
                ON CONFLICT(group_key) DO UPDATE SET needs_profile = 1, updated_at = excluded.updated_at
                """).run([.text(name.itemKind.rawValue), .text(key), .text(scan.title), .double(now)])
            let itemID = try singleID("SELECT id FROM media_items WHERE group_key = ?", [.text(key)])
            let previous = try optionalID("SELECT item_id FROM media_locations WHERE path = ?", [.text(scan.candidate.path)])

            try database.prepare("""
                INSERT INTO media_locations(item_id, library_id, path, signature, mtime, size, title, artist, year, genre,
                                            format, lossless, duration, width, height, subtitles, scanned_at,
                                            scan_version, audio_languages, subtitle_languages, part)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(path) DO UPDATE SET
                    item_id = excluded.item_id, library_id = excluded.library_id, signature = excluded.signature,
                    mtime = excluded.mtime, size = excluded.size, title = excluded.title, artist = excluded.artist,
                    year = excluded.year, genre = excluded.genre, format = excluded.format, lossless = excluded.lossless,
                    duration = excluded.duration, width = excluded.width, height = excluded.height,
                    subtitles = excluded.subtitles, scanned_at = excluded.scanned_at, scan_version = excluded.scan_version,
                    audio_languages = excluded.audio_languages, subtitle_languages = excluded.subtitle_languages,
                    part = excluded.part
                """).run([
                    .int(itemID), .int(libraryID), .text(scan.candidate.path), .text(scan.candidate.signature),
                    .double(scan.candidate.mtime), .int(scan.size), .text(scan.title), .optionalText(scan.artist),
                    Self.optionalInt(scan.year), .optionalText(scan.genre), .optionalText(scan.format),
                    .int(scan.isLossless ? 1 : 0), scan.duration.map { .double($0) } ?? .null,
                    Self.optionalInt(scan.width), Self.optionalInt(scan.height),
                    .optionalText(Self.jsonList(scan.subtitles)), .double(now), .int(Int64(scanVersion)),
                    .optionalText(Self.jsonList(scan.audioLanguages)), .optionalText(Self.jsonList(scan.subtitleLanguages)),
                    Self.optionalInt(scan.candidate.part)
                ])
            let locationID = try singleID("SELECT id FROM media_locations WHERE path = ?", [.text(scan.candidate.path)])

            try database.prepare("DELETE FROM media_tracks WHERE location_id = ?").run([.int(locationID)])
            let insert = try database.prepare(
                "INSERT INTO media_tracks(location_id, ordinal, disc, number, title, file_name) VALUES (?, ?, ?, ?, ?, ?)"
            )
            for (ordinal, track) in scan.tracks.enumerated() {
                try insert.run([
                    .int(locationID), .int(Int64(ordinal)), Self.optionalInt(track.disc), Self.optionalInt(track.number),
                    .text(track.title), .text(track.fileName)
                ])
            }

            let moved = previous.flatMap { $0 == itemID ? nil : $0 }
            if let moved {
                try markNeedsProfile([moved])
                try deleteOrphanMediaItems()
            }
            return (itemID, moved)
        }
    }

    /// Entfernt verschwundene Fundorte. Einträge ohne Fundort verschwinden samt Steckbrief.
    /// - Returns: Einträge mit weiteren Fundorten, deren Steckbrief neu entstehen muss.
    @discardableResult
    func deleteMediaLocations(paths: [String]) throws -> [Int64] {
        guard !paths.isEmpty else { return [] }
        return try database.transaction {
            let json = Self.mediaJSON(paths)
            let affected = try itemIDs(
                sql: "SELECT DISTINCT item_id FROM media_locations WHERE path IN (SELECT value FROM json_each(?))",
                [.text(json)]
            )
            try database.prepare("DELETE FROM media_locations WHERE path IN (SELECT value FROM json_each(?))").run([.text(json)])
            try markNeedsProfile(affected)
            try deleteOrphanMediaItems()
            return try existingItems(affected)
        }
    }

    // MARK: Einträge

    /// Ein Eintrag mit allen Fundorten (samt Titeln), oder `nil`, wenn es ihn nicht mehr gibt.
    func mediaItemDetails(id: Int64) throws -> MediaItemDetails? {
        let item = try database.prepare("SELECT kind, group_key, artwork_file FROM media_items WHERE id = ?")
        try item.bind([.int(id)])
        guard try item.step(), let kind = MediaItemKind(rawValue: item.text(0) ?? "") else { return nil }
        var details = MediaItemDetails(id: id, kind: kind, groupKey: item.text(1) ?? "", artworkFile: item.text(2), locations: [])

        let locations = try database.prepare("""
            SELECT l.id, l.library_id, b.name, b.language, l.path, l.mtime, l.size, l.title, l.artist, l.year, l.genre,
                   l.format, l.lossless, l.duration, l.width, l.height, l.subtitles, l.audio_languages, l.subtitle_languages,
                   l.part
            FROM media_locations l JOIN media_libraries b ON b.id = l.library_id
            WHERE l.item_id = ? ORDER BY l.library_id, l.path
            """)
        try locations.bind([.int(id)])
        while try locations.step() {
            details.locations.append(MediaLocationRecord(
                id: locations.int64(0), libraryID: locations.int64(1), libraryName: locations.text(2) ?? "",
                language: locations.text(3), path: locations.text(4) ?? "", mtime: locations.double(5),
                size: locations.int64(6), title: locations.text(7) ?? "", artist: locations.text(8),
                year: locations.optionalInt(9), genre: locations.text(10), format: locations.text(11),
                isLossless: locations.int(12) != 0, duration: locations.optionalDouble(13),
                width: locations.optionalInt(14), height: locations.optionalInt(15),
                subtitles: Self.decodeList(locations.text(16)), audioLanguages: Self.decodeList(locations.text(17)),
                subtitleLanguages: Self.decodeList(locations.text(18)), tracks: [], part: locations.optionalInt(19)
            ))
        }

        // Filmangaben von TMDb – und die Originalsprache für jede Fassung.
        if let tmdbID = details.tmdbID, let film = try tmdbMovie(id: tmdbID) {
            details.film = film
            for index in details.locations.indices { details.locations[index].originalLanguage = film.originalLanguage }
        }

        let tracks = try database.prepare(
            "SELECT disc, number, title, file_name FROM media_tracks WHERE location_id = ? ORDER BY ordinal"
        )
        for index in details.locations.indices {
            try tracks.bind([.int(details.locations[index].id)])
            while try tracks.step() {
                details.locations[index].tracks.append(MediaTrack(
                    disc: tracks.optionalInt(0), number: tracks.optionalInt(1),
                    title: tracks.text(2) ?? "", fileName: tracks.text(3) ?? ""
                ))
            }
        }
        return details
    }

    /// Einträge, deren Steckbrief fehlt oder veraltet ist (z. B. nach Abbruch oder „Index neu aufbauen“).
    func mediaItemsNeedingProfile() throws -> [Int64] {
        try itemIDs(sql: """
            SELECT i.id FROM media_items i
            WHERE i.needs_profile = 1 OR NOT EXISTS (SELECT 1 FROM files f WHERE f.media_item_id = i.id)
            ORDER BY i.id
            """, [])
    }

    func mediaItemCount() throws -> Int {
        let statement = try database.prepare("SELECT COUNT(*) FROM media_items")
        try statement.bind([])
        return try statement.step() ? statement.int(0) : 0
    }

    func setMediaArtwork(itemID: Int64, file: String) throws {
        try database.prepare("UPDATE media_items SET artwork_file = ? WHERE id = ?").run([.text(file), .int(itemID)])
    }

    // MARK: Suche

    /// Eintrag je Steckbrief-Pfad – für Trefferzeile und Vorschau.
    func mediaItemIDs(paths: [String]) throws -> [String: Int64] {
        guard !paths.isEmpty else { return [:] }
        let statement = try database.prepare("""
            SELECT path, media_item_id FROM files
            WHERE media_item_id IS NOT NULL AND path IN (SELECT value FROM json_each(?))
            """)
        try statement.bind([.text(Self.mediaJSON(paths))])
        var result: [String: Int64] = [:]
        while try statement.step() {
            if let path = statement.text(0) { result[path] = statement.int64(1) }
        }
        return result
    }

    /// Art des Eintrags, wenn der Pfad ein Steckbrief ist; `nil` bei Dokumenten.
    func mediaKind(forPath path: String) throws -> MediaItemKind? {
        let statement = try database.prepare("SELECT media_kind FROM files WHERE path = ? AND media_kind IS NOT NULL")
        try statement.bind([.text(path)])
        return try statement.step() ? MediaItemKind(rawValue: statement.text(0) ?? "") : nil
    }

    /// Titel und Art des Eintrags zum Pfad eines Steckbriefs – für den Kopf der Vorschau.
    func mediaLabel(forPath path: String) throws -> (title: String, kind: MediaItemKind)? {
        let statement = try database.prepare("""
            SELECT i.title, i.kind FROM files f JOIN media_items i ON i.id = f.media_item_id WHERE f.path = ?
            """)
        try statement.bind([.text(path)])
        guard try statement.step(), let title = statement.text(0), let kind = MediaItemKind(rawValue: statement.text(1) ?? "")
        else { return nil }
        return (title, kind)
    }

    /// Einträge zu festen Kennungen (`album|künstler|titel`, `film|…`) – für Mediensammlungen.
    func mediaItemIDs(groupKeys: [String]) throws -> [String: Int64] {
        guard !groupKeys.isEmpty else { return [:] }
        let statement = try database.prepare("""
            SELECT group_key, id FROM media_items WHERE group_key IN (SELECT value FROM json_each(?))
            """)
        try statement.bind([.text(Self.mediaJSON(groupKeys))])
        var result: [String: Int64] = [:]
        while try statement.step() {
            if let key = statement.text(0) { result[key] = statement.int64(1) }
        }
        return result
    }

    /// Pfad des Steckbriefs je Eintrag.
    func mediaProfilePaths(itemIDs: [Int64]) throws -> [Int64: String] {
        guard !itemIDs.isEmpty else { return [:] }
        let statement = try database.prepare("""
            SELECT media_item_id, path FROM files WHERE media_item_id IN (SELECT value FROM json_each(?))
            """)
        try statement.bind([.text("[" + itemIDs.map(String.init).joined(separator: ",") + "]")])
        var result: [Int64: String] = [:]
        while try statement.step() {
            if let path = statement.text(1) { result[statement.int64(0)] = path }
        }
        return result
    }

    /// Vorauswahl für Titel-Treffer: Einträge, deren Titel oder Künstler `term` enthält (grob, ohne Akzente
    /// nur über `LIKE`), bzw. Titel der Titellisten. Die genaue Prüfung macht `MediaTitleMatch`.
    func mediaTitleCandidates(containing term: String, limit: Int = 500) throws -> [MediaTitleCandidate] {
        let pattern = "%" + term + "%"
        var result: [MediaTitleCandidate] = []
        let items = try database.prepare("""
            SELECT id, title, artist, year FROM media_items WHERE title LIKE ? OR artist LIKE ? LIMIT ?
            """)
        try items.bind([.text(pattern), .text(pattern), .int(Int64(limit))])
        while try items.step() {
            result.append(MediaTitleCandidate(
                itemID: items.int64(0), title: items.text(1) ?? "", artist: items.text(2),
                year: items.optionalInt(3), trackTitle: nil
            ))
        }
        let tracks = try database.prepare("""
            SELECT DISTINCT l.item_id, i.title, i.artist, i.year, t.title FROM media_tracks t
            JOIN media_locations l ON l.id = t.location_id JOIN media_items i ON i.id = l.item_id
            WHERE i.kind = 'album' AND t.title LIKE ? LIMIT ?
            """)
        try tracks.bind([.text(pattern), .int(Int64(limit))])
        while try tracks.step() {
            result.append(MediaTitleCandidate(
                itemID: tracks.int64(0), title: tracks.text(1) ?? "", artist: tracks.text(2),
                year: tracks.optionalInt(3), trackTitle: tracks.text(4)
            ))
        }
        return result
    }

    // MARK: Musik im Chat

    /// Alle Alben mit Steckbrief – für Musikfragen im Chat (Kandidaten nach Genre, Künstler, Jahr).
    func musicAlbums() throws -> [MusicAlbum] {
        let statement = try database.prepare("""
            SELECT i.id, i.title, i.artist, i.year, i.genre, f.path, i.artwork_file FROM media_items i
            JOIN files f ON f.media_item_id = i.id WHERE i.kind = 'album'
            """)
        try statement.bind([])
        var result: [MusicAlbum] = []
        while try statement.step() {
            guard let path = statement.text(5) else { continue }
            result.append(MusicAlbum(
                itemID: statement.int64(0), title: statement.text(1) ?? "", artist: statement.text(2),
                year: statement.optionalInt(3), genre: statement.text(4), path: path, artworkFile: statement.text(6)
            ))
        }
        return result
    }

    /// Cover-Dateien zu Steckbrief-Pfaden („“ = Eintrag ohne Cover) – für ältere Chats, die sie noch nicht kennen.
    func mediaArtworkFiles(paths: [String]) throws -> [String: String] {
        var result: [String: String] = [:]
        for start in stride(from: 0, to: paths.count, by: 400) {
            let batch = Array(paths[start..<min(start + 400, paths.count)])
            let statement = try database.prepare("""
                SELECT f.path, i.artwork_file FROM files f JOIN media_items i ON i.id = f.media_item_id
                WHERE f.path IN (\(Array(repeating: "?", count: batch.count).joined(separator: ",")))
                """)
            try statement.bind(batch.map { .text($0) })
            while try statement.step() {
                guard let path = statement.text(0) else { continue }
                result[path] = statement.text(1) ?? ""
            }
        }
        return result
    }

    /// Alle Filme mit Steckbrief samt TMDb-Angaben – für Filmfragen im Chat.
    func chatFilms() throws -> [ChatFilm] {
        let statement = try database.prepare("""
            SELECT i.id, i.title, i.year, f.path, i.artwork_file, m.data FROM media_items i
            JOIN files f ON f.media_item_id = i.id
            LEFT JOIN media_tmdb_movies m
                ON i.group_key LIKE 'film|tmdb:%' AND m.tmdb_id = CAST(substr(i.group_key, 11) AS INTEGER)
            WHERE i.kind = 'film'
            """)
        try statement.bind([])
        var result: [ChatFilm] = []
        let decoder = JSONDecoder()
        while try statement.step() {
            guard let path = statement.text(3) else { continue }
            result.append(ChatFilm(
                itemID: statement.int64(0), title: statement.text(1) ?? "", year: statement.optionalInt(2), path: path,
                artworkFile: statement.text(4),
                tmdb: statement.text(5).flatMap { try? decoder.decode(TMDbMovie.self, from: Data($0.utf8)) }
            ))
        }
        return result
    }

    /// Einträge für eine Mediensammlung zu Steckbrief-Pfaden – ohne die Dateien zu prüfen, also auch für viele
    /// Filme auf einmal schnell („Als Filmsammlung speichern“).
    func mediaCollectionCandidates(paths: [String]) throws -> [String: MediaCollectionCandidate] {
        var result: [String: MediaCollectionCandidate] = [:]
        for start in stride(from: 0, to: paths.count, by: 400) {
            let batch = Array(paths[start..<min(start + 400, paths.count)])
            let statement = try database.prepare("""
                SELECT f.path, i.group_key, i.kind, i.title, i.artist, i.year, i.artwork_file
                FROM files f JOIN media_items i ON i.id = f.media_item_id
                WHERE f.path IN (\(Array(repeating: "?", count: batch.count).joined(separator: ",")))
                """)
            try statement.bind(batch.map { .text($0) })
            while try statement.step() {
                guard let path = statement.text(0), let key = statement.text(1) else { continue }
                let isAlbum = statement.text(2) == MediaItemKind.album.rawValue
                result[path] = MediaCollectionCandidate(
                    itemKey: key, title: statement.text(3) ?? "", artist: isAlbum ? statement.text(4) : nil,
                    year: statement.optionalInt(5), artwork: statement.text(6)
                )
            }
        }
        return result
    }

    /// Alben und Filme unter den Pfaden (Dokumente fehlen im Ergebnis) – für den Chat-Export.
    func mediaSourceInfos(paths: [String]) throws -> [String: MediaSourceInfo] {
        var result: [String: MediaSourceInfo] = [:]
        for start in stride(from: 0, to: paths.count, by: 400) {
            let batch = Array(paths[start..<min(start + 400, paths.count)])
            let statement = try database.prepare("""
                SELECT f.path, i.kind, i.title, i.artist, i.year, i.artwork_file
                FROM files f JOIN media_items i ON i.id = f.media_item_id
                WHERE f.path IN (\(Array(repeating: "?", count: batch.count).joined(separator: ",")))
                """)
            try statement.bind(batch.map { .text($0) })
            while try statement.step() {
                guard let path = statement.text(0), let kind = MediaItemKind(rawValue: statement.text(1) ?? "") else { continue }
                result[path] = MediaSourceInfo(
                    kind: kind, title: statement.text(2) ?? "", artist: statement.text(3),
                    year: statement.optionalInt(4), artworkFile: statement.text(5)
                )
            }
        }
        return result
    }

    /// Titel der Alben für Songfragen: je Album die Fassung mit den meisten Titeln, in Albumreihenfolge, ohne Doppelte.
    func musicTracks(itemIDs: [Int64]) throws -> [Int64: [String]] {
        guard !itemIDs.isEmpty else { return [:] }
        let list = itemIDs.map(String.init).joined(separator: ",")
        let statement = try database.prepare("""
            SELECT l.item_id, l.id, t.title FROM media_tracks t JOIN media_locations l ON l.id = t.location_id
            WHERE l.item_id IN (\(list)) ORDER BY l.item_id, l.id, t.ordinal
            """)
        try statement.bind([])
        var byLocation: [Int64: (item: Int64, titles: [String])] = [:]
        while try statement.step() {
            guard let title = statement.text(2) else { continue }
            byLocation[statement.int64(1), default: (statement.int64(0), [])].titles.append(title)
        }
        var result: [Int64: [String]] = [:]
        for entry in byLocation.sorted(by: { $0.key < $1.key }).map(\.value) {
            var seen = Set<String>()
            let titles = entry.titles.filter { seen.insert($0).inserted }
            if titles.count > (result[entry.item]?.count ?? 0) { result[entry.item] = titles }
        }
        return result
    }

    func genreTermEmbeddings(model: String) throws -> [String: [Float]] {
        let statement = try database.prepare("SELECT term, embedding FROM media_genre_embeddings WHERE model = ?")
        try statement.bind([.text(model)])
        var result: [String: [Float]] = [:]
        while try statement.step() {
            guard let term = statement.text(0), let data = statement.blob(1) else { continue }
            result[term] = Self.decode(data)
        }
        return result
    }

    func saveGenreTermEmbeddings(_ embeddings: [String: [Float]], model: String) throws {
        try database.transaction {
            let statement = try database.prepare(
                "INSERT OR REPLACE INTO media_genre_embeddings(model, term, embedding) VALUES (?, ?, ?)"
            )
            for (term, vector) in embeddings {
                try statement.run([.text(model), .text(term), .blob(Self.encode(vector))])
            }
        }
    }

    // MARK: Steckbriefe

    /// Pfad und Inhalts-Prüfwert des gespeicherten Steckbriefs.
    func mediaProfileState(itemID: Int64) throws -> (path: String, contentHash: String?)? {
        let statement = try database.prepare("SELECT path, content_hash FROM files WHERE media_item_id = ? LIMIT 1")
        try statement.bind([.int(itemID)])
        guard try statement.step(), let path = statement.text(0) else { return nil }
        return (path, statement.text(1))
    }

    /// Speichert den Steckbrief (Zeile in `files` unter dem Pfad des bevorzugten Fundorts) samt Abschnitten
    /// und übernimmt die Angaben in den Eintrag.
    func saveMediaProfile(
        itemID: Int64, kind: MediaItemKind, path: String, size: Int64, mtime: Double,
        contentHash: String, chunks: [StoredChunk], summary: MediaProfile.Summary
    ) throws {
        try database.transaction {
            try database.prepare("DELETE FROM files WHERE media_item_id = ? AND path <> ?").run([.int(itemID), .text(path)])
            try database.prepare("""
                INSERT INTO files(path, size, mtime, hash, status, error, chunk_count, indexed_at, processing_version,
                                  content_hash, media_kind, media_item_id)
                VALUES (?, ?, ?, NULL, ?, NULL, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(path) DO UPDATE SET
                    size = excluded.size, mtime = excluded.mtime, hash = NULL, status = excluded.status, error = NULL,
                    chunk_count = excluded.chunk_count, indexed_at = excluded.indexed_at,
                    processing_version = excluded.processing_version, content_hash = excluded.content_hash,
                    media_kind = excluded.media_kind, media_item_id = excluded.media_item_id
                """).run([
                    .text(path), .int(size), .double(mtime), .text(FileStatus.indexed.rawValue),
                    .int(Int64(chunks.count)), .double(Date().timeIntervalSince1970), .int(Int64(MediaProfile.version)),
                    .text(contentHash), .text(kind.rawValue), .int(itemID)
                ])
            let fileID = try singleID("SELECT id FROM files WHERE path = ?", [.text(path)])
            try database.prepare("DELETE FROM chunks WHERE file_id = ?").run([.int(fileID)])
            let insert = try database.prepare(
                "INSERT INTO chunks(file_id, ordinal, location, text, embedding) VALUES (?, ?, ?, ?, ?)"
            )
            for chunk in chunks {
                try insert.run([
                    .int(fileID), .int(Int64(chunk.ordinal)), .optionalText(chunk.location),
                    .text(chunk.text), .blob(Self.encode(chunk.embedding))
                ])
            }
            try updateSummary(itemID: itemID, summary)
        }
    }

    /// Steckbrief unverändert, nur der bevorzugte Fundort (Pfad) ist ein anderer – ohne neue Embeddings.
    func moveMediaProfile(itemID: Int64, to path: String, size: Int64, mtime: Double, summary: MediaProfile.Summary) throws {
        try database.transaction {
            try database.prepare("UPDATE files SET path = ?, size = ?, mtime = ? WHERE media_item_id = ?")
                .run([.text(path), .int(size), .double(mtime), .int(itemID)])
            try database.prepare("""
                UPDATE chunks_fts SET title = ?
                WHERE rowid IN (SELECT c.id FROM chunks c JOIN files f ON f.id = c.file_id WHERE f.media_item_id = ?)
                """).run([.text((path as NSString).lastPathComponent), .int(itemID)])
            try updateSummary(itemID: itemID, summary)
        }
    }

    // MARK: Hilfsfunktionen

    private func updateSummary(itemID: Int64, _ summary: MediaProfile.Summary) throws {
        try database.prepare("""
            UPDATE media_items SET title = ?, artist = ?, year = ?, genre = ?, duration = ?, needs_profile = 0 WHERE id = ?
            """).run([
                .text(summary.title), .optionalText(summary.artist), Self.optionalInt(summary.year),
                .optionalText(summary.genre), summary.duration.map { .double($0) } ?? .null, .int(itemID)
            ])
    }

    private func markNeedsProfile(_ ids: [Int64]) throws {
        let update = try database.prepare("UPDATE media_items SET needs_profile = 1 WHERE id = ?")
        for id in ids { try update.run([.int(id)]) }
    }

    /// Löscht Einträge ohne Fundort – ihr Steckbrief in `files` fällt über den Fremdschlüssel mit weg.
    @discardableResult
    private func deleteOrphanMediaItems() throws -> Int {
        let orphans = try itemIDs(sql: """
            SELECT id FROM media_items i WHERE NOT EXISTS (SELECT 1 FROM media_locations l WHERE l.item_id = i.id)
            """, [])
        let delete = try database.prepare("DELETE FROM media_items WHERE id = ?")
        for id in orphans { try delete.run([.int(id)]) }
        return orphans.count
    }

    private func existingItems(_ ids: [Int64]) throws -> [Int64] {
        guard !ids.isEmpty else { return [] }
        return try itemIDs(
            sql: "SELECT id FROM media_items WHERE id IN (SELECT value FROM json_each(?)) ORDER BY id",
            [.text("[" + ids.map(String.init).joined(separator: ",") + "]")]
        )
    }

    private func itemIDs(sql: String, _ values: [SQLiteValue]) throws -> [Int64] {
        let statement = try database.prepare(sql)
        try statement.bind(values)
        var ids: [Int64] = []
        while try statement.step() { ids.append(statement.int64(0)) }
        return ids
    }

    private func singleID(_ sql: String, _ values: [SQLiteValue]) throws -> Int64 {
        guard let id = try optionalID(sql, values) else { throw SQLiteError.step("ID not found") }
        return id
    }

    private func optionalID(_ sql: String, _ values: [SQLiteValue]) throws -> Int64? {
        let statement = try database.prepare(sql)
        try statement.bind(values)
        return try statement.step() ? statement.int64(0) : nil
    }

    /// Pfad mit aufgelösten Links wie `realpath(3)` – anders als `resolvingSymlinksInPath`, das
    /// „/private“ wieder abschneidet. Gibt es den Ordner (noch) nicht, bleibt der Pfad, wie er ist.
    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Liste als JSON; leere Liste = NULL.
    static func jsonList(_ values: [String]) -> String? {
        guard !values.isEmpty, let data = try? JSONEncoder().encode(values) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func decodeList(_ text: String?) -> [String] {
        text.flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
    }

    private static func optionalInt(_ value: Int?) -> SQLiteValue {
        value.map { .int(Int64($0)) } ?? .null
    }

    private static func mediaJSON(_ strings: [String]) -> String {
        (try? JSONEncoder().encode(strings)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
}
