import Foundation

/// Persistenter Wissensindex (SQLite). Alle Zugriffe laufen über diesen Actor.
actor IndexStore {
    /// 1 = Dateien/Chunks/Embeddings · 2 = zusätzlich Volltextindex `chunks_fts` (FTS5)
    /// · 3 = Versionsstand der Verarbeitung + Inhalts-Prüfwert je Datei
    /// · 4 = Mediatheken (Medientabellen, Steckbriefe in `files` mit `media_kind`)
    static let schemaVersion = 4

    /// Nur für die Erweiterungen des Stores (z. B. `IndexStore+Media`) – sonst nicht direkt verwenden.
    let database: SQLiteDatabase
    let url: URL

    /// `~/Library/Application Support/MacCortex/index.sqlite`
    static func defaultURL() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return support.appending(path: "MacCortex", directoryHint: .isDirectory).appending(path: "index.sqlite")
    }

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        self.url = url
        database = try SQLiteDatabase(path: url.path)
        try Self.migrate(database)
    }

    private static func migrate(_ database: SQLiteDatabase) throws {
        try database.execute("""
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA foreign_keys = ON;

            CREATE TABLE IF NOT EXISTS meta (
                key   TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS files (
                id          INTEGER PRIMARY KEY,
                path        TEXT    NOT NULL UNIQUE,
                size        INTEGER NOT NULL,
                mtime       REAL    NOT NULL,
                hash        TEXT,
                status      TEXT    NOT NULL,
                error       TEXT,
                chunk_count INTEGER NOT NULL DEFAULT 0,
                indexed_at  REAL    NOT NULL
            );

            CREATE TABLE IF NOT EXISTS chunks (
                id        INTEGER PRIMARY KEY,
                file_id   INTEGER NOT NULL REFERENCES files(id) ON DELETE CASCADE,
                ordinal   INTEGER NOT NULL,
                location  TEXT,
                text      TEXT    NOT NULL,
                embedding BLOB    NOT NULL
            );

            CREATE INDEX IF NOT EXISTS idx_chunks_file ON chunks(file_id);

            -- Volltextindex für die Stichwortsuche (Umlaute/Akzente werden ignoriert).
            -- `title` = Dateiname; wird bei der Bewertung stärker gewichtet.
            CREATE VIRTUAL TABLE IF NOT EXISTS chunks_fts USING fts5(
                text, title, tokenize = 'unicode61 remove_diacritics 2'
            );

            -- Hält den Volltextindex automatisch synchron (auch bei kaskadierendem Löschen).
            CREATE TRIGGER IF NOT EXISTS chunks_fts_insert AFTER INSERT ON chunks BEGIN
                INSERT INTO chunks_fts(rowid, text, title)
                VALUES (new.id, new.text,
                        (SELECT replace(path, rtrim(path, replace(path, '/', '')), '') FROM files WHERE id = new.file_id));
            END;

            CREATE TRIGGER IF NOT EXISTS chunks_fts_delete AFTER DELETE ON chunks BEGIN
                DELETE FROM chunks_fts WHERE rowid = old.id;
            END;

            -- Embeddings von Ordnernamen für Ordnerfragen im Chat (Cache, je Modell).
            CREATE TABLE IF NOT EXISTS folder_name_embeddings (
                model     TEXT NOT NULL,
                name      TEXT NOT NULL,
                embedding BLOB NOT NULL,
                PRIMARY KEY (model, name)
            );
            """)
        // Schema 3: Versionsstand der Verarbeitung und Prüfwert des extrahierten Inhalts je Datei.
        let columns = try columnNames(of: "files", in: database)
        if !columns.contains("processing_version") {
            try database.execute(
                "ALTER TABLE files ADD COLUMN processing_version INTEGER NOT NULL DEFAULT \(ProcessingVersion.initial)"
            )
        }
        if !columns.contains("content_hash") {
            try database.execute("ALTER TABLE files ADD COLUMN content_hash TEXT")
        }
        // Schema 4: Mediatheken.
        try migrateMedia(database, fileColumns: columns)

        try database.prepare("INSERT OR IGNORE INTO meta(key, value) VALUES (?, ?)")
            .run([.text(IndexMetaKey.schemaVersion.rawValue), .text(String(schemaVersion))])
    }

    static func columnNames(of table: String, in database: SQLiteDatabase) throws -> Set<String> {
        let statement = try database.prepare("PRAGMA table_info(\(table))")
        try statement.bind([])
        var names = Set<String>()
        while try statement.step() {
            if let name = statement.text(1) { names.insert(name) }
        }
        return names
    }

    /// Schema-Version erst hochsetzen, wenn alle einmaligen Upgrade-Schritte erledigt sind.
    private func finalizeSchemaVersionIfReady() throws {
        guard try meta(.keywordIndexReady) != nil, try meta(.contentHashesReady) != nil else { return }
        try setMeta(.schemaVersion, String(Self.schemaVersion))
    }

    /// Berechnet einmalig den Inhalts-Prüfwert bestehender Dateien aus ihren gespeicherten Chunks
    /// (Upgrade auf Schema 3) – ohne neue Extraktion oder Embeddings.
    /// - Returns: Anzahl der Dateien, deren Prüfwert berechnet wurde.
    @discardableResult
    func prepareContentHashes() throws -> Int {
        guard try meta(.contentHashesReady) == nil else { return 0 }

        let statement = try database.prepare("""
            SELECT c.file_id, c.location, c.text FROM chunks c
            JOIN files f ON f.id = c.file_id
            WHERE f.content_hash IS NULL
            ORDER BY c.file_id, c.ordinal
            """)
        try statement.bind([])
        var hashes: [Int64: String] = [:]
        var currentFile: Int64?
        var currentChunks: [(location: String?, text: String)] = []

        func flush() {
            if let currentFile { hashes[currentFile] = ProcessingVersion.contentHash(of: currentChunks) }
            currentChunks.removeAll(keepingCapacity: true)
        }
        while try statement.step() {
            let fileID = statement.int64(0)
            if fileID != currentFile {
                flush()
                currentFile = fileID
            }
            currentChunks.append((location: statement.text(1), text: statement.text(2) ?? ""))
        }
        flush()

        try database.transaction {
            let update = try database.prepare("UPDATE files SET content_hash = ? WHERE id = ?")
            for (fileID, hash) in hashes {
                try update.run([.text(hash), .int(fileID)])
            }
            // Dateien ohne Chunks (kein Text, Fehler …) haben den Prüfwert eines leeren Inhalts.
            try database.prepare("UPDATE files SET content_hash = ? WHERE content_hash IS NULL AND chunk_count = 0")
                .run([.text(ProcessingVersion.contentHash(of: [TextChunk]()))])
            try setMeta(.contentHashesReady, "1")
            try finalizeSchemaVersionIfReady()
        }
        return hashes.count
    }

    /// Füllt den Volltextindex einmalig aus den vorhandenen Chunks (Upgrade von Schema 1) – ohne neue Embeddings.
    /// Läuft im Hintergrund; bis dahin liefert die Stichwortsuche ggf. unvollständige Treffer.
    /// - Returns: `true`, wenn der Index (neu) aufgebaut wurde.
    @discardableResult
    func prepareKeywordIndex() throws -> Bool {
        guard try meta(.keywordIndexReady) == nil else { return false }
        try database.transaction {
            try database.execute("""
                DELETE FROM chunks_fts;
                INSERT INTO chunks_fts(rowid, text, title)
                SELECT c.id, c.text, replace(f.path, rtrim(f.path, replace(f.path, '/', '')), '')
                FROM chunks c JOIN files f ON f.id = c.file_id;
                """)
            try setMeta(.keywordIndexReady, "1")
            try finalizeSchemaVersionIfReady()
        }
        return true
    }

    /// Chunk-IDs zur Volltextanfrage, beste zuerst (BM25; Treffer im Dateinamen zählen doppelt).
    /// Mit `folders` nur aus Dateien in diesen Ordnern (samt Unterordnern).
    /// Eine ungültige Anfrage ergibt keine Treffer statt eines Fehlers.
    /// Mit `files` nur aus diesen Dateien (z. B. die Dokumente einer Mappe).
    /// `filter` (Suchfilter: Ordner, Dateityp, Zeitraum) gilt zusätzlich – das Limit greift erst danach.
    func keywordSearch(
        _ matchExpression: String, limit: Int, folders: [String] = [], files: [String] = [],
        filter: ResolvedSearchFilter = .none
    ) throws -> [Int64] {
        let prefixes = folders.map { CollectionFolders.normalized($0) + "/" }
        var scopeConditions = prefixes.map { _ in "substr(f.path, 1, length(?)) = ?" }
        var filterValues = prefixes.flatMap { [SQLiteValue.text($0), .text($0)] }
        if !files.isEmpty {
            // Alle Pfade als ein JSON-Parameter – keine Grenze für die Anzahl der Parameter.
            scopeConditions.append("f.path IN (SELECT value FROM json_each(?))")
            filterValues.append(.text(Self.jsonArray(files)))
        }
        // Bereich (Ordner ODER Dateien) UND Suchfilter.
        var conditions = scopeConditions.isEmpty ? [] : ["(" + scopeConditions.joined(separator: " OR ") + ")"]
        let clause = Self.filterClause(filter)
        conditions += clause.conditions
        filterValues += clause.values
        // Mit Ordnern: erst die Volltextsuche einmal ausführen (MATERIALIZED), dann deren Treffer auf die Ordner
        // filtern. Hängt der Filter direkt an der Volltextsuche, führt SQLite sie je Abschnitt im Ordner erneut aus –
        // bei großen Ordnern Sekunden statt Millisekunden pro Anfrage.
        let statement = try database.prepare(conditions.isEmpty ? """
            SELECT rowid FROM chunks_fts WHERE chunks_fts MATCH ?
            ORDER BY bm25(chunks_fts, 1.0, 2.0) LIMIT ?
            """ : """
            WITH matches AS MATERIALIZED (
                SELECT rowid AS id, bm25(chunks_fts, 1.0, 2.0) AS rank FROM chunks_fts WHERE chunks_fts MATCH ?
            )
            SELECT m.id FROM matches m
            JOIN chunks c ON c.id = m.id JOIN files f ON f.id = c.file_id
            WHERE \(conditions.joined(separator: " AND "))
            ORDER BY m.rank LIMIT ?
            """)
        try statement.bind([.text(matchExpression)] + filterValues + [.int(Int64(limit))])
        var ids: [Int64] = []
        do {
            while try statement.step() { ids.append(statement.int64(0)) }
        } catch {
            return ids
        }
        return ids
    }

    /// IDs aller Abschnitte aus Dateien in diesen Ordnern (samt Unterordnern) – für den Suchbereich einer Mappe.
    func chunkIDs(inFolders folders: [String]) throws -> Set<Int64> {
        let prefixes = folders.map { CollectionFolders.normalized($0) + "/" }
        guard !prefixes.isEmpty else { return [] }
        let statement = try database.prepare("""
            SELECT c.id FROM chunks c JOIN files f ON f.id = c.file_id
            WHERE \(prefixes.map { _ in "substr(f.path, 1, length(?)) = ?" }.joined(separator: " OR "))
            """)
        try statement.bind(prefixes.flatMap { [SQLiteValue.text($0), .text($0)] })
        var ids = Set<Int64>()
        while try statement.step() { ids.insert(statement.int64(0)) }
        return ids
    }

    /// IDs aller Abschnitte dieser Dateien – für den Chat, wenn er auf eine Mappe beschränkt ist.
    func chunkIDs(forFiles paths: [String]) throws -> Set<Int64> {
        guard !paths.isEmpty else { return [] }
        let statement = try database.prepare("""
            SELECT c.id FROM chunks c JOIN files f ON f.id = c.file_id
            WHERE f.path IN (SELECT value FROM json_each(?))
            """)
        try statement.bind([.text(Self.jsonArray(paths))])
        var ids = Set<Int64>()
        while try statement.step() { ids.insert(statement.int64(0)) }
        return ids
    }

    /// IDs aller Abschnitte aus Dateien, die zum Suchfilter passen. Leerer Filter = leere Menge (nicht „alle“).
    func chunkIDs(matching filter: ResolvedSearchFilter) throws -> Set<Int64> {
        let clause = Self.filterClause(filter)
        guard !clause.conditions.isEmpty else { return [] }
        let statement = try database.prepare("""
            SELECT c.id FROM files f JOIN chunks c ON c.file_id = f.id
            WHERE \(clause.conditions.joined(separator: " AND "))
            """)
        try statement.bind(clause.values)
        var ids = Set<Int64>()
        while try statement.step() { ids.insert(statement.int64(0)) }
        return ids
    }

    /// Alle Dateien (ohne Steckbriefe der Mediatheken), deren Name die Anfrage trifft – für die Rangliste nach
    /// Dateinamen. Berücksichtigt Ordner, Dateityp und Zeitraum des Suchfilters; ein Filter auf Medien schließt alle aus.
    func fileNameHits(
        query words: [String], filter: ResolvedSearchFilter, requiringHalf: Bool = true
    ) throws -> [FileNameMatch.Hit] {
        guard !words.isEmpty else { return [] }
        let clause = Self.filterClause(filter)
        let conditions = ["f.media_kind IS NULL"] + clause.conditions
        let statement = try database.prepare("""
            SELECT f.path, f.size, f.mtime, f.status, f.chunk_count FROM files f
            WHERE \(conditions.joined(separator: " AND "))
            """)
        try statement.bind(clause.values)
        var rows: [(path: String, size: Int64, mtime: Double, status: FileStatus, hasChunks: Bool, words: [String])] = []
        var vocabulary = Set<String>()
        while try statement.step() {
            guard let path = statement.text(0) else { continue }
            let nameWords = FileNameMatch.nameWords((path as NSString).lastPathComponent)
            rows.append((
                path, statement.int64(1), statement.double(2),
                FileStatus(rawValue: statement.text(3) ?? "") ?? .failed, statement.int(4) > 0, nameWords
            ))
            vocabulary.formUnion(nameWords)
        }
        // Tippfehler nur bei Suchwörtern, die in keinem Dateinamen des Suchbereichs vorkommen.
        let tolerant = FileNameMatch.unknownWords(words, vocabulary: vocabulary)
        return rows.compactMap { row in
            FileNameMatch.score(query: words, nameWords: row.words, tolerant: tolerant, requiringHalf: requiringHalf)
                .map { FileNameMatch.Hit(
                    path: row.path, size: row.size, mtime: row.mtime, status: row.status, hasChunks: row.hasChunks, score: $0
                ) }
        }
    }

    /// SQL-Bedingungen (je eine geklammert, mit UND zu verknüpfen) für Ordner, Endungen und Zeitraum über `files f`.
    private static func filterClause(_ filter: ResolvedSearchFilter) -> (conditions: [String], values: [SQLiteValue]) {
        var conditions: [String] = []
        var values: [SQLiteValue] = []
        let folders = filter.folders.map { CollectionFolders.normalized($0) }
        if !folders.isEmpty {
            // Dokumente über den Pfad; Medien, wenn irgendeine ihrer Fassungen im Ordner liegt (oder er selbst ist).
            let document = folders.map { _ in "substr(f.path, 1, length(?)) = ?" }.joined(separator: " OR ")
            let media = folders.map { _ in "substr(l.path, 1, length(?)) = ? OR l.path = ?" }.joined(separator: " OR ")
            conditions.append("""
                ((f.media_item_id IS NULL AND (\(document))) OR (f.media_item_id IS NOT NULL AND EXISTS (
                    SELECT 1 FROM media_locations l WHERE l.item_id = f.media_item_id AND (\(media)))))
                """)
            values += folders.flatMap { [SQLiteValue.text($0 + "/"), .text($0 + "/")] }
            values += folders.flatMap { [SQLiteValue.text($0 + "/"), .text($0 + "/"), .text($0)] }
        }
        if !filter.mediaKinds.isEmpty {
            conditions.append("(f.media_kind IN (" + filter.mediaKinds.map { _ in "?" }.joined(separator: ",") + "))")
            values += filter.mediaKinds.map { .text($0) }
        }
        if !filter.extensions.isEmpty {
            // LIKE ist in SQLite für ASCII ohnehin unabhängig von Groß-/Kleinschreibung („.PDF“).
            conditions.append("(" + filter.extensions.map { _ in "f.path LIKE ?" }.joined(separator: " OR ") + ")")
            values += filter.extensions.map { .text("%." + $0) }
        }
        if let from = filter.from {
            conditions.append("(f.mtime >= ?)")
            values.append(.double(from))
        }
        if let to = filter.to {
            conditions.append("(f.mtime < ?)")
            values.append(.double(to))
        }
        return (conditions, values)
    }

    /// Anzahl eingelesener Dateien bzw. Medien je Typgruppe – das Typ-Menü zeigt nur vorhandene Gruppen.
    func fileCountsByKindGroup() throws -> [SearchKindGroup: Int] {
        // Auch Bilder ohne erkannten Text zählen – sie sind über ihren Namen auffindbar.
        let statement = try database.prepare("SELECT path FROM files WHERE status IN (?, ?) AND media_kind IS NULL")
        try statement.bind([.text(FileStatus.indexed.rawValue), .text(FileStatus.nameOnly.rawValue)])
        var counts: [SearchKindGroup: Int] = [:]
        while try statement.step() {
            if let path = statement.text(0), let group = SearchKindGroup(path: path) { counts[group, default: 0] += 1 }
        }
        let media = try database.prepare("SELECT media_kind, COUNT(*) FROM files WHERE media_kind IS NOT NULL GROUP BY media_kind")
        try media.bind([])
        while try media.step() {
            let kind = MediaItemKind(rawValue: media.text(0) ?? "")
            if let group = SearchKindGroup.allCases.first(where: { $0.mediaKind == kind && kind != nil }) {
                counts[group] = media.int(1)
            }
        }
        return counts
    }

    /// Datei je Abschnitt – schlank, ohne Text (für „Ähnliche Dokumente“).
    func chunkPaths(ids: [Int64]) throws -> [Int64: String] {
        guard !ids.isEmpty else { return [:] }
        let statement = try database.prepare("""
            SELECT c.id, f.path FROM chunks c JOIN files f ON f.id = c.file_id
            WHERE c.id IN (SELECT value FROM json_each(?))
            """)
        try statement.bind([.text("[" + ids.map(String.init).joined(separator: ",") + "]")])
        var result: [Int64: String] = [:]
        while try statement.step() {
            if let path = statement.text(1) { result[statement.int64(0)] = path }
        }
        return result
    }

    /// Prüfwert des Inhalts je Pfad – gleiche Werte = identische Kopien.
    func contentHashes(paths: [String]) throws -> [String: String] {
        guard !paths.isEmpty else { return [:] }
        let statement = try database.prepare(
            "SELECT path, content_hash FROM files WHERE path IN (SELECT value FROM json_each(?)) AND content_hash IS NOT NULL"
        )
        try statement.bind([.text(Self.jsonArray(paths))])
        var result: [String: String] = [:]
        while try statement.step() {
            if let path = statement.text(0), let hash = statement.text(1) { result[path] = hash }
        }
        return result
    }

    /// Änderungsdatum (`mtime`) je Pfad – für die Datumsangabe in der Trefferliste.
    func modificationDates(paths: [String]) throws -> [String: Double] {
        guard !paths.isEmpty else { return [:] }
        let statement = try database.prepare("SELECT path, mtime FROM files WHERE path IN (SELECT value FROM json_each(?))")
        try statement.bind([.text(Self.jsonArray(paths))])
        var result: [String: Double] = [:]
        while try statement.step() {
            if let path = statement.text(0) { result[path] = statement.double(1) }
        }
        return result
    }

    private static func jsonArray(_ strings: [String]) -> String {
        (try? JSONEncoder().encode(strings)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    // MARK: Meta

    func meta(_ key: IndexMetaKey) throws -> String? {
        let statement = try database.prepare("SELECT value FROM meta WHERE key = ?")
        try statement.bind([.text(key.rawValue)])
        return try statement.step() ? statement.text(0) : nil
    }

    func setMeta(_ key: IndexMetaKey, _ value: String?) throws {
        if let value {
            try database.prepare("INSERT INTO meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value")
                .run([.text(key.rawValue), .text(value)])
        } else {
            try database.prepare("DELETE FROM meta WHERE key = ?").run([.text(key.rawValue)])
        }
    }

    // MARK: Dateien

    /// Alle bekannten Dateien, nach Pfad – **ohne** Steckbriefe von Mediatheken: Der Dokument-Abgleich
    /// löscht alles, was er hier findet und beim Scan nicht sieht; Medien gleicht `MediaIndexer` ab.
    func allFiles() throws -> [String: FileRecord] {
        let statement = try database.prepare(
            "SELECT path, size, mtime, hash, status, error, chunk_count, indexed_at, processing_version, content_hash FROM files WHERE media_kind IS NULL"
        )
        try statement.bind([])
        var result: [String: FileRecord] = [:]
        while try statement.step() {
            guard let path = statement.text(0) else { continue }
            result[path] = FileRecord(
                path: path,
                size: statement.int64(1),
                mtime: statement.double(2),
                hash: statement.text(3),
                status: FileStatus(rawValue: statement.text(4) ?? "") ?? .failed,
                error: statement.text(5),
                chunkCount: statement.int(6),
                indexedAt: statement.double(7),
                processingVersion: statement.int(8),
                contentHash: statement.text(9)
            )
        }
        return result
    }

    /// Andere Dateien im Index mit demselben Inhalt (gleicher Datei-Hash) wie `path`, sortiert.
    func identicalCopies(of path: String) throws -> [String] {
        let statement = try database.prepare("""
            SELECT path FROM files
            WHERE hash = (SELECT hash FROM files WHERE path = ? AND hash IS NOT NULL) AND path <> ?
            ORDER BY path
            """)
        try statement.bind([.text(path), .text(path)])
        var result: [String] = []
        while try statement.step() {
            if let copy = statement.text(0) { result.append(copy) }
        }
        return result
    }

    /// Alle Dateien je Prüfwert (ohne Steckbriefe der Mediatheken) – die identischen Kopien zu Treffern.
    func paths(withHashes hashes: [String]) throws -> [String: [String]] {
        guard !hashes.isEmpty else { return [:] }
        let statement = try database.prepare("""
            SELECT hash, path FROM files
            WHERE hash IN (SELECT value FROM json_each(?)) AND media_kind IS NULL ORDER BY path
            """)
        try statement.bind([.text(Self.jsonArray(Array(Set(hashes))))])
        var result: [String: [String]] = [:]
        while try statement.step() {
            if let hash = statement.text(0), let path = statement.text(1) { result[hash, default: []].append(path) }
        }
        return result
    }

    /// Prüfwerte zu Pfaden und alle Kopien dazu – für `CopyPreference.collapse`.
    func copies(of paths: [String]) throws -> (hashes: [String: String], copies: [String: [String]]) {
        let hashes = try fileHashes(paths: paths)
        return (hashes, try self.paths(withHashes: Array(hashes.values)))
    }

    /// SHA-256 der Datei je Pfad – erkennt identische Kopien an verschiedenen Orten.
    func fileHashes(paths: [String]) throws -> [String: String] {
        guard !paths.isEmpty else { return [:] }
        var result: [String: String] = [:]
        for start in stride(from: 0, to: paths.count, by: 500) {
            let block = Array(paths[start..<min(start + 500, paths.count)])
            let placeholders = Array(repeating: "?", count: block.count).joined(separator: ",")
            let statement = try database.prepare("SELECT path, hash FROM files WHERE path IN (\(placeholders))")
            try statement.bind(block.map { .text($0) })
            while try statement.step() {
                if let path = statement.text(0), let hash = statement.text(1) { result[path] = hash }
            }
        }
        return result
    }

    /// Dateien, die nur über ihren Namen auffindbar sind, aufnehmen oder Größe und Datum aktualisieren.
    /// Ein Dokument unter demselben Pfad bleibt unberührt.
    func saveNameOnly(_ files: [NamedFile], indexedAt: Double) throws {
        guard !files.isEmpty else { return }
        try database.transaction {
            let upsert = try database.prepare("""
                INSERT INTO files(path, size, mtime, status, chunk_count, indexed_at) VALUES (?, ?, ?, ?, 0, ?)
                ON CONFLICT(path) DO UPDATE SET size = excluded.size, mtime = excluded.mtime, indexed_at = excluded.indexed_at
                WHERE files.status = excluded.status
                """)
            for file in files {
                try upsert.run([
                    .text(file.path), .int(file.size), .double(file.mtime),
                    .text(FileStatus.nameOnly.rawValue), .double(indexedAt)
                ])
            }
        }
    }

    /// Entfernt Dateien, die nur über ihren Namen auffindbar waren – nie ein Dokument unter demselben Pfad.
    func deleteNameOnly(paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try database.transaction {
            let statement = try database.prepare("DELETE FROM files WHERE path = ? AND status = ?")
            for path in paths {
                try statement.run([.text(path), .text(FileStatus.nameOnly.rawValue)])
            }
        }
    }

    func files(withStatus status: FileStatus) throws -> [FileRecord] {
        try allFiles().values.filter { $0.status == status }.sorted { $0.path < $1.path }
    }

    /// Schreibt eine Datei samt Chunks atomar: alte Chunks werden ersetzt.
    func save(_ record: FileRecord, chunks: [StoredChunk]) throws {
        try database.transaction {
            let upsert = try database.prepare("""
                INSERT INTO files(path, size, mtime, hash, status, error, chunk_count, indexed_at, processing_version, content_hash)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(path) DO UPDATE SET
                    size = excluded.size, mtime = excluded.mtime, hash = excluded.hash,
                    status = excluded.status, error = excluded.error,
                    chunk_count = excluded.chunk_count, indexed_at = excluded.indexed_at,
                    processing_version = excluded.processing_version, content_hash = excluded.content_hash
                """)
            try upsert.run([
                .text(record.path), .int(record.size), .double(record.mtime), .optionalText(record.hash),
                .text(record.status.rawValue), .optionalText(record.error),
                .int(Int64(chunks.count)), .double(record.indexedAt),
                .int(Int64(record.processingVersion)), .optionalText(record.contentHash)
            ])

            let fileID = try self.fileID(for: record.path)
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
        }
    }

    /// Nur Größe/Änderungsdatum aktualisieren (Inhalt unverändert, Hash gleich).
    func touch(path: String, size: Int64, mtime: Double) throws {
        try database.prepare("UPDATE files SET size = ?, mtime = ? WHERE path = ?")
            .run([.int(size), .double(mtime), .text(path)])
    }

    /// Nach einem Versionssprung mit unverändertem Inhalt: nur Versionsstand (und Datei-Metadaten) aktualisieren.
    func markProcessed(path: String, version: Int, size: Int64, mtime: Double) throws {
        try database.prepare("UPDATE files SET processing_version = ?, size = ?, mtime = ? WHERE path = ?")
            .run([.int(Int64(version)), .int(size), .double(mtime), .text(path)])
    }

    // MARK: Verschieben und Kopieren

    /// Die gespeicherten Chunks einer Datei samt Embeddings – zum Übernehmen für eine Kopie
    /// oder zum Neu-Einbetten unter neuem Namen, ohne die Datei erneut zu lesen.
    func storedChunks(path: String) throws -> [StoredChunk] {
        let statement = try database.prepare("""
            SELECT c.ordinal, c.location, c.text, c.embedding FROM chunks c JOIN files f ON f.id = c.file_id
            WHERE f.path = ? ORDER BY c.ordinal
            """)
        try statement.bind([.text(path)])
        var result: [StoredChunk] = []
        while try statement.step() {
            result.append(StoredChunk(
                ordinal: statement.int(0),
                location: statement.text(1),
                text: statement.text(2) ?? "",
                embedding: statement.blob(3).map(Self.decode) ?? []
            ))
        }
        return result
    }

    /// Eine verschobene Datei übernehmen: nur Pfad und Metadaten ändern – Chunks und Embeddings
    /// bleiben samt IDs erhalten. Ändert sich der Dateiname, folgt der Titel der Stichwortsuche.
    func move(from oldPath: String, to newPath: String, size: Int64, mtime: Double, indexedAt: Double) throws {
        try database.transaction {
            try database.prepare("UPDATE files SET path = ?, size = ?, mtime = ?, indexed_at = ? WHERE path = ?")
                .run([.text(newPath), .int(size), .double(mtime), .double(indexedAt), .text(oldPath)])
            let newName = (newPath as NSString).lastPathComponent
            guard (oldPath as NSString).lastPathComponent != newName else { return }
            try database.prepare("""
                UPDATE chunks_fts SET title = ?
                WHERE rowid IN (SELECT c.id FROM chunks c JOIN files f ON f.id = c.file_id WHERE f.path = ?)
                """).run([.text(newName), .text(newPath)])
        }
    }

    func delete(paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try database.transaction {
            let statement = try database.prepare("DELETE FROM files WHERE path = ?")
            for path in paths {
                try statement.run([.text(path)])
            }
        }
    }

    /// Der Anfang eines Dokuments aus dem Index (ohne Embeddings) – z. B. für eine Kurzbeschreibung.
    func leadingText(path: String, maxCharacters: Int) throws -> String {
        let statement = try database.prepare("""
            SELECT c.text FROM chunks c JOIN files f ON f.id = c.file_id
            WHERE f.path = ? ORDER BY c.ordinal
            """)
        try statement.bind([.text(path)])
        var text = ""
        while text.count < maxCharacters, try statement.step() {
            let chunk = statement.text(0) ?? ""
            text += (text.isEmpty ? "" : "\n\n") + chunk
        }
        return String(text.prefix(maxCharacters))
    }

    func chunks(forPath path: String) throws -> [StoredChunk] {
        let statement = try database.prepare("""
            SELECT c.ordinal, c.location, c.text, c.embedding
            FROM chunks c JOIN files f ON f.id = c.file_id
            WHERE f.path = ? ORDER BY c.ordinal
            """)
        try statement.bind([.text(path)])
        var result: [StoredChunk] = []
        while try statement.step() {
            result.append(StoredChunk(
                ordinal: statement.int(0),
                location: statement.text(1),
                text: statement.text(2) ?? "",
                embedding: Self.decode(statement.blob(3) ?? Data())
            ))
        }
        return result
    }

    // MARK: Suche

    /// Alle Embeddings als zusammenhängende Matrix (Zeile = Chunk), für den Vektorindex.
    func loadEmbeddings() throws -> EmbeddingMatrix {
        let statement = try database.prepare("SELECT id, embedding FROM chunks ORDER BY id")
        try statement.bind([])
        var ids: [Int64] = []
        var values: [Float] = []
        var dimensions = 0
        while try statement.step() {
            guard let blob = statement.blob(1) else { continue }
            let vector = Self.decode(blob)
            if dimensions == 0 {
                dimensions = vector.count
            }
            guard vector.count == dimensions, dimensions > 0 else { continue }
            ids.append(statement.int64(0))
            values.append(contentsOf: vector)
        }
        return EmbeddingMatrix(chunkIDs: ids, dimensions: dimensions, values: values)
    }

    /// Text, Fundstelle und Datei zu den angegebenen Chunks.
    func chunkDetails(ids: [Int64]) throws -> [Int64: ChunkDetail] {
        guard !ids.isEmpty else { return [:] }
        var result: [Int64: ChunkDetail] = [:]
        // SQLite begrenzt die Anzahl der Parameter – in Blöcken abfragen.
        for start in stride(from: 0, to: ids.count, by: 500) {
            let block = Array(ids[start..<min(start + 500, ids.count)])
            let placeholders = Array(repeating: "?", count: block.count).joined(separator: ",")
            let statement = try database.prepare("""
                SELECT c.id, f.path, c.ordinal, c.location, c.text
                FROM chunks c JOIN files f ON f.id = c.file_id
                WHERE c.id IN (\(placeholders))
                """)
            try statement.bind(block.map { .int($0) })
            while try statement.step() {
                let id = statement.int64(0)
                result[id] = ChunkDetail(
                    id: id,
                    path: statement.text(1) ?? "",
                    ordinal: statement.int(2),
                    location: statement.text(3),
                    text: statement.text(4) ?? ""
                )
            }
        }
        return result
    }

    // MARK: Ordnernamen

    /// Gespeicherte Embeddings von Ordnernamen für dieses Modell.
    func folderNameEmbeddings(model: String) throws -> [String: [Float]] {
        let statement = try database.prepare("SELECT name, embedding FROM folder_name_embeddings WHERE model = ?")
        try statement.bind([.text(model)])
        var result: [String: [Float]] = [:]
        while try statement.step() {
            guard let name = statement.text(0), let data = statement.blob(1) else { continue }
            result[name] = Self.decode(data)
        }
        return result
    }

    func saveFolderNameEmbeddings(_ embeddings: [String: [Float]], model: String) throws {
        try database.transaction {
            let statement = try database.prepare(
                "INSERT OR REPLACE INTO folder_name_embeddings(model, name, embedding) VALUES (?, ?, ?)"
            )
            for (name, vector) in embeddings {
                try statement.run([.text(model), .text(name), .blob(Self.encode(vector))])
            }
        }
    }

    // MARK: Statistik & Reset

    func stats() throws -> IndexStats {
        var stats = IndexStats()
        // Dokumente und Medien getrennt zählen.
        let byStatus = try database.prepare("SELECT status, COUNT(*) FROM files WHERE media_kind IS NULL GROUP BY status")
        try byStatus.bind([])
        while try byStatus.step() {
            guard let status = FileStatus(rawValue: byStatus.text(0) ?? "") else { continue }
            if status == .nameOnly {
                stats.nameOnlyFiles = byStatus.int(1)
            } else {
                stats.filesByStatus[status] = byStatus.int(1)
            }
        }
        let media = try database.prepare("SELECT COUNT(*), COALESCE(SUM(chunk_count), 0) FROM files WHERE media_kind IS NOT NULL")
        try media.bind([])
        if try media.step() {
            stats.mediaProfileCount = media.int(0)
            stats.mediaChunkCount = media.int(1)
        }
        let chunks = try database.prepare("SELECT COUNT(*) FROM chunks")
        try chunks.bind([])
        if try chunks.step() { stats.chunkCount = chunks.int(0) - stats.mediaChunkCount }

        stats.databaseBytes = ["", "-wal", "-shm"].reduce(into: Int64(0)) { total, suffix in
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path + suffix)
            total += (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }
        if let value = try meta(.lastSync), let seconds = Double(value) {
            stats.lastSync = Date(timeIntervalSince1970: seconds)
        }
        return stats
    }

    /// Löscht alle Dateien, Chunks und Modell-Informationen – auch die Steckbriefe der Mediatheken.
    /// Die Medientabellen bleiben; `MediaIndexer.rebuildProfiles` stellt die Steckbriefe ohne
    /// erneutes Lesen der Laufwerke wieder her.
    func reset() throws {
        try database.transaction {
            try database.execute("DELETE FROM chunks; DELETE FROM files; DELETE FROM chunks_fts; DELETE FROM folder_name_embeddings;")
            try database.prepare("DELETE FROM meta WHERE key NOT IN (?, ?, ?)").run([
                .text(IndexMetaKey.schemaVersion.rawValue),
                .text(IndexMetaKey.keywordIndexReady.rawValue),
                .text(IndexMetaKey.contentHashesReady.rawValue)
            ])
        }
        try database.execute("VACUUM")
    }

    // MARK: Hilfsfunktionen

    private func fileID(for path: String) throws -> Int64 {
        let statement = try database.prepare("SELECT id FROM files WHERE path = ?")
        try statement.bind([.text(path)])
        guard try statement.step() else { throw SQLiteError.step(String(localized: "File ID not found")) }
        return statement.int64(0)
    }

    static func encode(_ vector: [Float]) -> Data {
        vector.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    static func decode(_ data: Data) -> [Float] {
        let count = data.count / MemoryLayout<Float>.stride
        return [Float](unsafeUninitializedCapacity: count) { buffer, initialized in
            _ = data.copyBytes(to: buffer)
            initialized = count
        }
    }
}
