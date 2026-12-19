import Foundation

/// Persistente Mappen (SQLite). Eigene Datei neben dem Index, damit „Index zurücksetzen“ keine Mappen löscht.
actor CollectionStore {
    /// 1 = Mappen + Dokumente · 2 = identische Kopien je Dokument (`copies`)
    /// · 3 = ausgeschlossene Ordner je Mappe (`collection_excluded_folders`)
    /// · 4 = Kurzbeschreibungen je Dokument und Themen-Zusammenfassung je Mappe
    /// · 5 = Notfallmappe: Kategorien je Mappe (`collection_categories`), Kategorie und Namens-Treffer je Dokument
    /// · 6 = Notfallmappe: Einträge (`emergency_entries`), „Wichtige Hinweise“, „schon ausgelesen“ je Dokument
    /// · 7 = Notfallmappe: Unterkategorien (`collection_categories.parent_key`)
    /// · 8 = Suchbereich je Mappe (`collection_search_folders`)
    /// · 9 = Notfallmappe: eigener Suchbereich je Kategorie (`collection_categories.search_folders`)
    /// · 10 = Mediensammlungen: Musik-Playlists und Filmsammlungen (`media_collections`, `media_collection_entries`)
    static let schemaVersion = 10

    /// Auch für die Mediensammlungen (CollectionStore+MediaCollections.swift).
    let database: SQLiteDatabase
    let url: URL

    /// `~/Library/Application Support/MacCortex/collections.sqlite`
    static func defaultURL() throws -> URL {
        try IndexStore.defaultURL().deletingLastPathComponent().appending(path: "collections.sqlite")
    }

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        self.url = url
        database = try SQLiteDatabase(path: url.path)
        try database.execute("""
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA foreign_keys = ON;

            CREATE TABLE IF NOT EXISTS meta (
                key   TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS collections (
                id           INTEGER PRIMARY KEY,
                name         TEXT NOT NULL,
                kind         TEXT NOT NULL,
                topic        TEXT NOT NULL,
                created_at   REAL NOT NULL,
                updated_at   REAL NOT NULL,
                last_refresh REAL
            );

            CREATE TABLE IF NOT EXISTS collection_items (
                collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                path          TEXT    NOT NULL,
                status        TEXT    NOT NULL,
                score         REAL    NOT NULL,
                location      TEXT,
                passage       TEXT    NOT NULL,
                keyword_match INTEGER NOT NULL DEFAULT 0,
                is_new        INTEGER NOT NULL DEFAULT 0,
                added_at      REAL    NOT NULL,
                PRIMARY KEY (collection_id, path)
            );

            -- Schema 3: Ordner, deren Vorschläge in dieser Mappe ausgeblendet werden (inkl. Unterordner).
            CREATE TABLE IF NOT EXISTS collection_excluded_folders (
                collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                folder        TEXT    NOT NULL,
                created_at    REAL    NOT NULL,
                PRIMARY KEY (collection_id, folder)
            );

            -- Schema 8: Suchbereich – nur diese Ordner (samt Unterordnern) werden durchsucht; keine Zeile = ganzer Index.
            CREATE TABLE IF NOT EXISTS collection_search_folders (
                collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                folder        TEXT    NOT NULL,
                position      INTEGER NOT NULL,
                PRIMARY KEY (collection_id, folder)
            );

            -- Schema 5: Kategorien einer Notfallmappe.
            CREATE TABLE IF NOT EXISTS collection_categories (
                collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                key           TEXT    NOT NULL,
                title         TEXT    NOT NULL,
                symbol        TEXT    NOT NULL,
                terms         TEXT    NOT NULL,
                position      INTEGER NOT NULL,
                applicable    INTEGER NOT NULL DEFAULT 1,
                PRIMARY KEY (collection_id, key)
            );

            -- Schema 6: Einträge der Notfall-Übersicht. Felder und Dokumente als JSON.
            CREATE TABLE IF NOT EXISTS emergency_entries (
                id            INTEGER PRIMARY KEY,
                collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                category      TEXT,
                fields        TEXT    NOT NULL DEFAULT '{}',
                documents     TEXT    NOT NULL DEFAULT '[]',
                origin        TEXT    NOT NULL,
                edited        INTEGER NOT NULL DEFAULT 0,
                checked       INTEGER NOT NULL DEFAULT 0,
                created_at    REAL    NOT NULL,
                updated_at    REAL    NOT NULL
            );
            CREATE INDEX IF NOT EXISTS emergency_entries_collection ON emergency_entries(collection_id);
            """)
        // Schema 2: identische Kopien (JSON-Liste von Pfaden).
        let columns = try Self.columnNames(of: "collection_items", in: database)
        if !columns.contains("copies") {
            try database.execute("ALTER TABLE collection_items ADD COLUMN copies TEXT NOT NULL DEFAULT '[]'")
        }
        // Schema 4: Texte für die Übersicht.
        if !columns.contains("description") {
            try database.execute("""
                ALTER TABLE collection_items ADD COLUMN description TEXT;
                ALTER TABLE collection_items ADD COLUMN description_edited INTEGER NOT NULL DEFAULT 0;
                """)
        }
        // Schema 5: Kategorie (Notfallmappe) und Treffer über Ordner- oder Dateinamen.
        if !columns.contains("category") {
            try database.execute("""
                ALTER TABLE collection_items ADD COLUMN category TEXT;
                ALTER TABLE collection_items ADD COLUMN category_edited INTEGER NOT NULL DEFAULT 0;
                ALTER TABLE collection_items ADD COLUMN folder_match TEXT;
                """)
        }
        // Schema 6: Angaben schon ausgelesen (Notfallmappe).
        if !columns.contains("entries_extracted") {
            try database.execute("ALTER TABLE collection_items ADD COLUMN entries_extracted INTEGER NOT NULL DEFAULT 0")
        }
        // Schema 7: Unterkategorien.
        let categoryColumns = try Self.columnNames(of: "collection_categories", in: database)
        if !categoryColumns.contains("parent_key") {
            try database.execute("ALTER TABLE collection_categories ADD COLUMN parent_key TEXT")
        }
        // Schema 9: eigener Suchbereich je Kategorie (JSON-Liste von Ordnern; leer = wie übergeordnet).
        if !categoryColumns.contains("search_folders") {
            try database.execute("ALTER TABLE collection_categories ADD COLUMN search_folders TEXT NOT NULL DEFAULT '[]'")
        }
        let collectionColumns = try Self.columnNames(of: "collections", in: database)
        if !collectionColumns.contains("summary") {
            try database.execute("""
                ALTER TABLE collections ADD COLUMN summary TEXT;
                ALTER TABLE collections ADD COLUMN summary_sources TEXT NOT NULL DEFAULT '[]';
                ALTER TABLE collections ADD COLUMN summary_edited INTEGER NOT NULL DEFAULT 0;
                ALTER TABLE collections ADD COLUMN summary_created_at REAL;
                ALTER TABLE collections ADD COLUMN include_summary INTEGER NOT NULL DEFAULT 1;
                """)
        }
        if !collectionColumns.contains("notes") {
            try database.execute("ALTER TABLE collections ADD COLUMN notes TEXT NOT NULL DEFAULT ''")
        }
        try Self.createMediaCollectionTables(in: database)
        try database.prepare("""
            INSERT INTO meta(key, value) VALUES ('schema_version', ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value
            """)
            .run([.text(String(Self.schemaVersion))])
    }

    private static func columnNames(of table: String, in database: SQLiteDatabase) throws -> Set<String> {
        let statement = try database.prepare("PRAGMA table_info(\(table))")
        try statement.bind([])
        var names = Set<String>()
        while try statement.step() {
            if let name = statement.text(1) { names.insert(name) }
        }
        return names
    }

    // MARK: Mappen

    func collections() throws -> [CollectionSummary] {
        let statement = try database.prepare("""
            SELECT \(Self.collectionColumns("c.")),
                   COALESCE(SUM(i.status = 'accepted'), 0),
                   COALESCE(SUM(i.status = 'suggested' AND NOT \(Self.hiddenCondition)), 0),
                   COALESCE(SUM(i.status = 'suggested' AND i.is_new = 1 AND NOT \(Self.hiddenCondition)), 0)
            FROM collections c LEFT JOIN collection_items i ON i.collection_id = c.id
            GROUP BY c.id
            ORDER BY c.updated_at DESC
            """)
        try statement.bind([])
        var result: [CollectionSummary] = []
        while try statement.step() {
            result.append(CollectionSummary(
                collection: Self.collection(from: statement),
                acceptedCount: statement.int(13),
                suggestedCount: statement.int(14),
                newCount: statement.int(15)
            ))
        }
        return result
    }

    func collection(id: Int64) throws -> DocumentCollection? {
        let statement = try database.prepare("""
            SELECT \(Self.collectionColumns()) FROM collections WHERE id = ?
            """)
        try statement.bind([.int(id)])
        return try statement.step() ? Self.collection(from: statement) : nil
    }

    func create(name: String, kind: CollectionKind, topic: String, now: Date = .now) throws -> DocumentCollection {
        try database.prepare("""
            INSERT INTO collections(name, kind, topic, created_at, updated_at) VALUES (?, ?, ?, ?, ?)
            """)
            .run([.text(name), .text(kind.rawValue), .text(topic), .double(now.timeIntervalSince1970), .double(now.timeIntervalSince1970)])
        return DocumentCollection(
            id: database.lastInsertRowID, name: name, kind: kind, topic: topic,
            createdAt: now, updatedAt: now, lastRefresh: nil
        )
    }

    func update(id: Int64, name: String, topic: String, now: Date = .now) throws {
        try database.prepare("UPDATE collections SET name = ?, topic = ?, updated_at = ? WHERE id = ?")
            .run([.text(name), .text(topic), .double(now.timeIntervalSince1970), .int(id)])
    }

    func delete(id: Int64) throws {
        try database.prepare("DELETE FROM collections WHERE id = ?").run([.int(id)])
    }

    /// SQL: Das Dokument `i` liegt in einem ausgeschlossenen Ordner seiner Mappe (ohne LIKE – Ordnernamen enthalten oft „_“)
    /// oder gehört zu einer Kategorie, die „nicht zutrifft“ (auch über ihre Hauptkategorie). Solche Vorschläge werden nicht gezählt.
    private static let hiddenCondition = """
        (EXISTS (SELECT 1 FROM collection_excluded_folders x
                 WHERE x.collection_id = i.collection_id
                   AND substr(i.path, 1, length(x.folder) + 1) = x.folder || '/')
         OR EXISTS (SELECT 1 FROM collection_categories k
                    WHERE k.collection_id = i.collection_id AND k.key = i.category
                      AND (k.applicable = 0
                           OR EXISTS (SELECT 1 FROM collection_categories p
                                      WHERE p.collection_id = k.collection_id AND p.key = k.parent_key
                                        AND p.applicable = 0))))
        """

    // MARK: Kategorien (Notfallmappe)

    func categories(in collectionID: Int64) throws -> [EmergencyCategory] {
        let statement = try database.prepare("""
            SELECT key, title, symbol, terms, applicable, parent_key, search_folders FROM collection_categories
            WHERE collection_id = ? ORDER BY position, key
            """)
        try statement.bind([.int(collectionID)])
        var result: [EmergencyCategory] = []
        while try statement.step() {
            result.append(EmergencyCategory(
                key: statement.text(0) ?? "",
                title: statement.text(1) ?? "",
                symbol: statement.text(2) ?? EmergencyCategories.customSymbol,
                terms: statement.text(3) ?? "",
                isApplicable: statement.int(4) != 0,
                parentKey: statement.text(5),
                searchFolders: Self.decodePaths(statement.text(6))
            ))
        }
        return EmergencyCategories.ordered(result)
    }

    /// Ersetzt die Kategorien (Reihenfolge = Position). Dokumente und Einträge einer entfernten Unterkategorie
    /// wandern in ihre Hauptkategorie; die einer entfernten Hauptkategorie sind danach ohne Kategorie.
    func setCategories(_ categories: [EmergencyCategory], in collectionID: Int64, now: Date = .now) throws {
        let ordered = EmergencyCategories.ordered(categories)
        try database.transaction {
            let previous = try self.categories(in: collectionID)
            try database.prepare("DELETE FROM collection_categories WHERE collection_id = ?").run([.int(collectionID)])
            let insert = try database.prepare("""
                INSERT INTO collection_categories(
                    collection_id, key, title, symbol, terms, position, applicable, parent_key, search_folders
                )
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """)
            for (position, category) in ordered.enumerated() {
                try insert.run([
                    .int(collectionID), .text(category.key), .text(category.title), .text(category.symbol),
                    .text(category.terms), .int(Int64(position)), .int(category.isApplicable ? 1 : 0),
                    .optionalText(category.parentKey),
                    .text(Self.encodePaths(CollectionFolders.withoutNested(category.searchFolders)))
                ])
            }
            // Entfernte Unterkategorie, deren Hauptkategorie bleibt: Inhalt wandert nach oben.
            let keys = Set(ordered.map(\.key))
            for removed in previous where !keys.contains(removed.key) {
                guard let parent = removed.parentKey, keys.contains(parent) else { continue }
                try database.prepare("UPDATE collection_items SET category = ? WHERE collection_id = ? AND category = ?")
                    .run([.text(parent), .int(collectionID), .text(removed.key)])
                try database.prepare("UPDATE emergency_entries SET category = ? WHERE collection_id = ? AND category = ?")
                    .run([.text(parent), .int(collectionID), .text(removed.key)])
            }
            try database.prepare("""
                UPDATE collection_items SET category = NULL, category_edited = 0
                WHERE collection_id = ? AND category IS NOT NULL
                  AND category NOT IN (SELECT key FROM collection_categories WHERE collection_id = ?)
                """)
                .run([.int(collectionID), .int(collectionID)])
            try database.prepare("""
                UPDATE emergency_entries SET category = NULL
                WHERE collection_id = ? AND category IS NOT NULL
                  AND category NOT IN (SELECT key FROM collection_categories WHERE collection_id = ?)
                """)
                .run([.int(collectionID), .int(collectionID)])
            try touch(collectionID, now: now)
        }
    }

    /// Ordnet Dokumente einer Kategorie zu (nil = ohne Kategorie). Eine Aktualisierung ändert das nicht mehr.
    func setCategory(_ key: String?, paths: [String], in collectionID: Int64, now: Date = .now) throws {
        guard !paths.isEmpty else { return }
        try database.transaction {
            try assignCategory(key, paths: paths, in: collectionID)
            try touch(collectionID, now: now)
        }
    }

    /// Ohne eigene Transaktion: Kategorie setzen (vom Nutzer gewählt); unberührte automatische Einträge,
    /// die nur aus diesen Dokumenten stammen, wandern mit.
    private func assignCategory(_ key: String?, paths: [String], in collectionID: Int64) throws {
        let statement = try database.prepare("""
            UPDATE collection_items SET category = ?, category_edited = 1 WHERE collection_id = ? AND path = ?
            """)
        for path in paths {
            try statement.run([.optionalText(key), .int(collectionID), .text(path)])
        }
        let moved = Set(paths)
        for entry in try entries(in: collectionID)
        where entry.isUntouched && !entry.documents.isEmpty && entry.documents.allSatisfy(moved.contains) {
            try database.prepare("UPDATE emergency_entries SET category = ? WHERE id = ?")
                .run([.optionalText(key), .int(entry.id)])
        }
    }

    // MARK: Texte für die Übersicht

    /// `nil` löscht die Beschreibung. `edited` = vom Nutzer geschrieben (wird nie automatisch überschrieben).
    func setDescription(_ text: String?, edited: Bool, path: String, in collectionID: Int64) throws {
        try database.prepare("""
            UPDATE collection_items SET description = ?, description_edited = ? WHERE collection_id = ? AND path = ?
            """)
            .run([.optionalText(text), .int(edited ? 1 : 0), .int(collectionID), .text(path)])
    }

    func setSummary(_ summary: TopicSummary?, in collectionID: Int64) throws {
        try database.prepare("""
            UPDATE collections SET summary = ?, summary_sources = ?, summary_edited = ?, summary_created_at = ?
            WHERE id = ?
            """)
            .run([
                .optionalText(summary?.text), .text(Self.encodePaths(summary?.sources ?? [])),
                .int(summary?.isEdited == true ? 1 : 0),
                summary.map { .double($0.createdAt.timeIntervalSince1970) } ?? .null,
                .int(collectionID)
            ])
    }

    func setIncludeSummary(_ include: Bool, in collectionID: Int64) throws {
        try database.prepare("UPDATE collections SET include_summary = ? WHERE id = ?")
            .run([.int(include ? 1 : 0), .int(collectionID)])
    }

    // MARK: Suchbereich

    /// Ordner, auf die sich die Suche der Mappe beschränkt – leer = ganzer Index.
    func searchFolders(in collectionID: Int64) throws -> [String] {
        let statement = try database.prepare("""
            SELECT folder FROM collection_search_folders WHERE collection_id = ? ORDER BY position, folder
            """)
        try statement.bind([.int(collectionID)])
        var folders: [String] = []
        while try statement.step() {
            if let folder = statement.text(0) { folders.append(folder) }
        }
        return folders
    }

    /// Ersetzt den Suchbereich (doppelte und verschachtelte Ordner werden zusammengefasst).
    func setSearchFolders(_ folders: [String], in collectionID: Int64) throws {
        try database.transaction {
            try database.prepare("DELETE FROM collection_search_folders WHERE collection_id = ?").run([.int(collectionID)])
            let insert = try database.prepare("""
                INSERT INTO collection_search_folders(collection_id, folder, position) VALUES (?, ?, ?)
                """)
            for (position, folder) in CollectionFolders.withoutNested(folders).enumerated() {
                try insert.run([.int(collectionID), .text(folder), .int(Int64(position))])
            }
        }
    }

    // MARK: Ausgeschlossene Ordner

    func excludedFolders(in collectionID: Int64) throws -> [String] {
        let statement = try database.prepare("""
            SELECT folder FROM collection_excluded_folders WHERE collection_id = ? ORDER BY created_at, folder
            """)
        try statement.bind([.int(collectionID)])
        var folders: [String] = []
        while try statement.step() {
            if let folder = statement.text(0) { folders.append(folder) }
        }
        return folders
    }

    func excludeFolder(_ folder: String, in collectionID: Int64, now: Date = .now) throws {
        try database.prepare("""
            INSERT OR IGNORE INTO collection_excluded_folders(collection_id, folder, created_at) VALUES (?, ?, ?)
            """)
            .run([.int(collectionID), .text(CollectionFolders.normalized(folder)), .double(now.timeIntervalSince1970)])
        try touch(collectionID, now: now)
    }

    func includeFolder(_ folder: String, in collectionID: Int64, now: Date = .now) throws {
        try database.prepare("DELETE FROM collection_excluded_folders WHERE collection_id = ? AND folder = ?")
            .run([.int(collectionID), .text(CollectionFolders.normalized(folder))])
        try touch(collectionID, now: now)
    }

    // MARK: Dokumente

    func items(in collectionID: Int64) throws -> [CollectionItem] {
        let statement = try database.prepare("""
            SELECT path, status, score, location, passage, keyword_match, is_new, added_at, copies,
                   description, description_edited, category, category_edited, folder_match, entries_extracted
            FROM collection_items WHERE collection_id = ?
            ORDER BY score DESC, path
            """)
        try statement.bind([.int(collectionID)])
        var result: [CollectionItem] = []
        while try statement.step() {
            result.append(CollectionItem(
                path: statement.text(0) ?? "",
                status: CollectionItemStatus(rawValue: statement.text(1) ?? "") ?? .suggested,
                score: Float(statement.double(2)),
                location: statement.text(3),
                passage: statement.text(4) ?? "",
                isKeywordMatch: statement.int(5) != 0,
                isNew: statement.int(6) != 0,
                addedAt: Date(timeIntervalSince1970: statement.double(7)),
                copies: Self.decodePaths(statement.text(8)),
                description: statement.text(9),
                descriptionEdited: statement.int(10) != 0,
                category: statement.text(11),
                categoryEdited: statement.int(12) != 0,
                folderMatch: statement.text(13),
                entriesExtracted: statement.int(14) != 0
            ))
        }
        return result
    }

    /// Setzt die Entscheidung für mehrere Dokumente; „neu“ entfällt damit.
    func setStatus(_ status: CollectionItemStatus, paths: [String], in collectionID: Int64, now: Date = .now) throws {
        guard !paths.isEmpty else { return }
        try database.transaction {
            let statement = try database.prepare("""
                UPDATE collection_items SET status = ?, is_new = 0 WHERE collection_id = ? AND path = ?
                """)
            for path in paths {
                try statement.run([.text(status.rawValue), .int(collectionID), .text(path)])
            }
            try pruneEntries(in: collectionID, now: now)
            try touch(collectionID, now: now)
        }
    }

    /// „Zu einer Mappe hinzufügen“ aus Suche oder Chat: nimmt das Dokument auf – auch wenn es Vorschlag war
    /// oder ausgeschlossen (bewusste Handlung). Gehört eine identische Kopie schon zur Mappe, wird deren Eintrag
    /// genommen und der Pfad als Kopie ergänzt. `category` (Notfallmappe) gilt als vom Nutzer gewählt.
    /// Ein neuer Eintrag hat keinen Ähnlichkeitswert (0) – bis eine Aktualisierung ihn selbst findet.
    func addDocument(
        _ document: CollectionDocument, category: String?, to collectionID: Int64, now: Date = .now
    ) throws -> CollectionAddition {
        try database.transaction {
            let paths = document.allPaths
            let wanted = Set(paths)
            let matches = try items(in: collectionID).filter { item in
                wanted.contains(item.path) || item.copies.contains(where: wanted.contains)
            }
            guard let item = Self.strongestDecision(matches) else {
                try database.prepare("""
                    INSERT INTO collection_items(collection_id, path, status, score, location, passage, keyword_match,
                                                 is_new, added_at, copies, category, category_edited)
                    VALUES (?, ?, 'accepted', 0, ?, ?, 0, 0, ?, ?, ?, ?)
                    """)
                    .run([
                        .int(collectionID), .text(document.path), .optionalText(document.location), .text(document.passage),
                        .double(now.timeIntervalSince1970), .text(Self.encodePaths(Array(paths.dropFirst()))),
                        .optionalText(category), .int(category == nil ? 0 : 1)
                    ])
                try touch(collectionID, now: now)
                return CollectionAddition(collectionID: collectionID, itemPath: document.path, outcome: .added, previous: nil)
            }

            var copies = item.copies
            for path in paths where path != item.path && !copies.contains(path) { copies.append(path) }
            let changesCategory = category != nil && category != item.category
            let outcome: CollectionAddition.Outcome = switch item.status {
            case .suggested: .accepted
            case .rejected: .wasRejected
            case .accepted: changesCategory ? .recategorized : .alreadyIn
            }
            try database.prepare("""
                UPDATE collection_items SET status = 'accepted', is_new = 0, copies = ? WHERE collection_id = ? AND path = ?
                """)
                .run([.text(Self.encodePaths(copies)), .int(collectionID), .text(item.path)])
            if let category, changesCategory || !item.categoryEdited {
                try assignCategory(category, paths: [item.path], in: collectionID)
            }
            if outcome != .alreadyIn { try touch(collectionID, now: now) }
            return CollectionAddition(collectionID: collectionID, itemPath: item.path, outcome: outcome, previous: item)
        }
    }

    /// „Rückgängig“ für `addDocument`: entfernt einen neuen Eintrag bzw. stellt Status, Kopien und Kategorie wieder her.
    func undo(_ addition: CollectionAddition, now: Date = .now) throws {
        let id = addition.collectionID
        try database.transaction {
            if let previous = addition.previous {
                try database.prepare("""
                    UPDATE collection_items SET status = ?, is_new = ?, copies = ? WHERE collection_id = ? AND path = ?
                    """)
                    .run([
                        .text(previous.status.rawValue), .int(previous.isNew ? 1 : 0),
                        .text(Self.encodePaths(previous.copies)), .int(id), .text(previous.path)
                    ])
                try assignCategory(previous.category, paths: [previous.path], in: id)
                try database.prepare("UPDATE collection_items SET category_edited = ? WHERE collection_id = ? AND path = ?")
                    .run([.int(previous.categoryEdited ? 1 : 0), .int(id), .text(previous.path)])
            } else {
                try database.prepare("DELETE FROM collection_items WHERE collection_id = ? AND path = ?")
                    .run([.int(id), .text(addition.itemPath)])
            }
            try pruneEntries(in: id, now: now)
            try touch(id, now: now)
        }
    }

    /// Alle aufgenommenen Dokumente samt Kopien: Pfad → Mappen (mit Kategorie), in denen es liegt.
    func memberships() throws -> [String: [CollectionMembership]] {
        let statement = try database.prepare("""
            SELECT collection_id, path, copies, category FROM collection_items WHERE status = 'accepted'
            """)
        try statement.bind([])
        var result: [String: [CollectionMembership]] = [:]
        while try statement.step() {
            let membership = CollectionMembership(collectionID: statement.int64(0), category: statement.text(3))
            for path in [statement.text(1) ?? ""] + Self.decodePaths(statement.text(2)) {
                result[path, default: []].append(membership)
            }
        }
        return result
    }

    /// Übernimmt ein Suchergebnis:
    /// - aufgenommene und ausgeschlossene Dokumente behalten ihre Entscheidung (Fundstelle wird aufgefrischt),
    /// - offene Vorschläge, die nicht mehr gefunden werden, entfallen,
    /// - neue Dokumente kommen als Vorschlag hinzu – bei einer Aktualisierung als „neu“ markiert,
    /// - identische Kopien werden zu einem Eintrag zusammengeführt. Gab es schon Einträge für mehrere Kopien,
    ///   bleibt der mit der stärksten Entscheidung (aufgenommen vor ausgeschlossen vor Vorschlag),
    /// - die Kategorie (Notfallmappe) folgt dem Suchergebnis, außer der Nutzer hat sie selbst gewählt.
    @discardableResult
    func applyCandidates(
        _ candidates: [CollectionCandidate], to collectionID: Int64, markNew: Bool, now: Date = .now
    ) throws -> CollectionRefreshResult {
        try database.transaction {
            let existing = try items(in: collectionID)
            let hiddenFolders = try excludedFolders(in: collectionID)
            let byPath = Dictionary(existing.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })

            try database.prepare("UPDATE collection_items SET is_new = 0 WHERE collection_id = ?").run([.int(collectionID)])

            let remove = try database.prepare("DELETE FROM collection_items WHERE collection_id = ? AND path = ?")
            let refresh = try database.prepare("""
                UPDATE collection_items SET score = ?, location = ?, passage = ?, keyword_match = ?, copies = ?,
                       folder_match = ?, category = CASE WHEN category_edited = 1 THEN category ELSE ? END
                WHERE collection_id = ? AND path = ?
                """)
            let insert = try database.prepare("""
                INSERT INTO collection_items(collection_id, path, status, score, location, passage, keyword_match, is_new, added_at, copies,
                                             category, folder_match)
                VALUES (?, ?, 'suggested', ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """)

            var kept = Set<String>()
            var merged = Set<String>()
            var added = 0
            for candidate in candidates {
                let paths = candidate.allPaths
                let matches = paths.compactMap { byPath[$0] }
                if let keep = Self.strongestDecision(matches) {
                    for other in matches where other.path != keep.path {
                        try remove.run([.int(collectionID), .text(other.path)])
                        merged.insert(other.path)
                    }
                    try refresh.run([
                        .double(Double(candidate.score)), .optionalText(candidate.location), .text(candidate.passage),
                        .int(candidate.isKeywordMatch ? 1 : 0), .text(Self.encodePaths(paths.filter { $0 != keep.path })),
                        .optionalText(candidate.folderMatch), .optionalText(candidate.category),
                        .int(collectionID), .text(keep.path)
                    ])
                    kept.insert(keep.path)
                } else {
                    try insert.run([
                        .int(collectionID), .text(candidate.path), .double(Double(candidate.score)),
                        .optionalText(candidate.location), .text(candidate.passage),
                        .int(candidate.isKeywordMatch ? 1 : 0),
                        .int(markNew && !CollectionFolders.isHidden(candidate.path, by: hiddenFolders) ? 1 : 0),
                        .double(now.timeIntervalSince1970),
                        .text(Self.encodePaths(candidate.copies)),
                        .optionalText(candidate.category), .optionalText(candidate.folderMatch)
                    ])
                    kept.insert(candidate.path)
                    // Neue Funde in ausgeschlossenen Ordnern werden gespeichert, aber nicht als „neu“ gemeldet.
                    if !CollectionFolders.isHidden(candidate.path, by: hiddenFolders) { added += 1 }
                }
            }

            let stale = existing.filter {
                $0.status == .suggested && !kept.contains($0.path) && !merged.contains($0.path)
            }.map(\.path)
            for path in stale {
                try remove.run([.int(collectionID), .text(path)])
            }
            try pruneEntries(in: collectionID, now: now)

            try database.prepare("UPDATE collections SET last_refresh = ?, updated_at = ? WHERE id = ?")
                .run([.double(now.timeIntervalSince1970), .double(now.timeIntervalSince1970), .int(collectionID)])
            return CollectionRefreshResult(added: added, removedSuggestions: stale.count)
        }
    }

    /// Aufgenommen vor ausgeschlossen vor Vorschlag; bei Gleichstand der zuerst genannte Pfad.
    static func strongestDecision(_ items: [CollectionItem]) -> CollectionItem? {
        func rank(_ status: CollectionItemStatus) -> Int {
            switch status {
            case .accepted: 2
            case .rejected: 1
            case .suggested: 0
            }
        }
        return items.enumerated().max { lhs, rhs in
            let left = rank(lhs.element.status), right = rank(rhs.element.status)
            return left != right ? left < right : lhs.offset > rhs.offset
        }?.element
    }

    // MARK: Einträge (Notfallmappe)

    func entries(in collectionID: Int64) throws -> [EmergencyEntry] {
        let statement = try database.prepare("""
            SELECT id, category, fields, documents, origin, edited, checked, created_at, updated_at
            FROM emergency_entries WHERE collection_id = ? ORDER BY created_at, id
            """)
        try statement.bind([.int(collectionID)])
        var result: [EmergencyEntry] = []
        while try statement.step() {
            let fields = statement.text(2).flatMap { $0.data(using: .utf8) }
                .flatMap { try? JSONDecoder().decode(EmergencyEntry.Fields.self, from: $0) } ?? .init()
            result.append(EmergencyEntry(
                id: statement.int64(0),
                category: statement.text(1),
                fields: fields,
                documents: Self.decodePaths(statement.text(3)),
                origin: EmergencyEntry.Origin(rawValue: statement.text(4) ?? "") ?? .manual,
                isEdited: statement.int(5) != 0,
                isChecked: statement.int(6) != 0,
                createdAt: Date(timeIntervalSince1970: statement.double(7)),
                updatedAt: Date(timeIntervalSince1970: statement.double(8))
            ))
        }
        return result
    }

    /// Legt den Eintrag an (`id == 0`) oder ersetzt ihn. - Returns: der gespeicherte Eintrag.
    @discardableResult
    func saveEntry(_ entry: EmergencyEntry, in collectionID: Int64, now: Date = .now) throws -> EmergencyEntry {
        var entry = entry
        entry.updatedAt = now
        let fields = (try? String(decoding: JSONEncoder().encode(entry.fields), as: UTF8.self)) ?? "{}"
        if entry.id == 0 {
            entry.createdAt = now
            try database.prepare("""
                INSERT INTO emergency_entries(collection_id, category, fields, documents, origin, edited, checked, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """)
                .run([
                    .int(collectionID), .optionalText(entry.category), .text(fields), .text(Self.encodePaths(entry.documents)),
                    .text(entry.origin.rawValue), .int(entry.isEdited ? 1 : 0), .int(entry.isChecked ? 1 : 0),
                    .double(now.timeIntervalSince1970), .double(now.timeIntervalSince1970)
                ])
            entry.id = database.lastInsertRowID
        } else {
            try database.prepare("""
                UPDATE emergency_entries SET category = ?, fields = ?, documents = ?, origin = ?, edited = ?, checked = ?, updated_at = ?
                WHERE id = ? AND collection_id = ?
                """)
                .run([
                    .optionalText(entry.category), .text(fields), .text(Self.encodePaths(entry.documents)),
                    .text(entry.origin.rawValue), .int(entry.isEdited ? 1 : 0), .int(entry.isChecked ? 1 : 0),
                    .double(now.timeIntervalSince1970), .int(entry.id), .int(collectionID)
                ])
        }
        return entry
    }

    func deleteEntry(id: Int64, in collectionID: Int64) throws {
        try database.prepare("DELETE FROM emergency_entries WHERE id = ? AND collection_id = ?")
            .run([.int(id), .int(collectionID)])
    }

    func setEntryChecked(_ checked: Bool, id: Int64, in collectionID: Int64, now: Date = .now) throws {
        try database.prepare("UPDATE emergency_entries SET checked = ?, updated_at = ? WHERE id = ? AND collection_id = ?")
            .run([.int(checked ? 1 : 0), .double(now.timeIntervalSince1970), .int(id), .int(collectionID)])
    }

    func setNotes(_ notes: String, in collectionID: Int64, now: Date = .now) throws {
        try database.prepare("UPDATE collections SET notes = ? WHERE id = ?").run([.text(notes), .int(collectionID)])
        try touch(collectionID, now: now)
    }

    /// Übernimmt die aus einem Dokument ausgelesenen Angaben (`nil` = nichts Brauchbares) und merkt sich,
    /// dass das Dokument ausgelesen ist. Gehört die Angabe zu einem vorhandenen Eintrag, wird dieser ergänzt.
    func applyExtraction(
        _ fields: EmergencyEntry.Fields?, path: String, category: String?, in collectionID: Int64, now: Date = .now
    ) throws {
        try database.transaction {
            if let fields, EmergencyEntries.isUseful(fields) {
                let existing = try entries(in: collectionID)
                switch EmergencyEntries.placement(of: fields, category: category, in: existing) {
                case .existing(let index):
                    let merged = EmergencyEntries.merged(existing[index], with: fields, document: path)
                    if merged != existing[index] { try saveEntry(merged, in: collectionID, now: now) }
                case .new:
                    try saveEntry(
                        EmergencyEntry(category: category, fields: fields, documents: [path], origin: .automatic),
                        in: collectionID, now: now
                    )
                }
            }
            try database.prepare("UPDATE collection_items SET entries_extracted = 1 WHERE collection_id = ? AND path = ?")
                .run([.int(collectionID), .text(path)])
        }
    }

    /// „Neu auslesen“: Entfernt unberührte automatische Einträge und markiert alle Dokumente als nicht ausgelesen.
    /// Bearbeitete, geprüfte und eigene Einträge bleiben.
    func resetExtraction(in collectionID: Int64) throws {
        try database.transaction {
            try database.prepare("""
                DELETE FROM emergency_entries WHERE collection_id = ? AND origin = 'automatic' AND edited = 0 AND checked = 0
                """)
                .run([.int(collectionID)])
            try database.prepare("UPDATE collection_items SET entries_extracted = 0 WHERE collection_id = ?")
                .run([.int(collectionID)])
        }
    }

    /// Hält die Einträge passend zu den aufgenommenen Dokumenten: Verknüpfungen zu Dokumenten, die nicht mehr in der
    /// Mappe sind, entfallen; unberührte automatische Einträge ohne Dokument verschwinden. Solche Dokumente gelten
    /// wieder als nicht ausgelesen (falls sie später erneut aufgenommen werden). Läuft innerhalb einer Transaktion.
    private func pruneEntries(in collectionID: Int64, now: Date) throws {
        let accepted = Set(try items(in: collectionID).filter { $0.status == .accepted }.map(\.path))
        for entry in try entries(in: collectionID) {
            let kept = entry.documents.filter(accepted.contains)
            guard kept.count != entry.documents.count else { continue }
            if kept.isEmpty, entry.isUntouched {
                try deleteEntry(id: entry.id, in: collectionID)
            } else {
                var updated = entry
                updated.documents = kept
                try saveEntry(updated, in: collectionID, now: now)
            }
        }
        try database.prepare("""
            UPDATE collection_items SET entries_extracted = 0
            WHERE collection_id = ? AND status != 'accepted' AND entries_extracted = 1
            """)
            .run([.int(collectionID)])
    }

    // MARK: Hilfsfunktionen

    private func touch(_ collectionID: Int64, now: Date) throws {
        try database.prepare("UPDATE collections SET updated_at = ? WHERE id = ?")
            .run([.double(now.timeIntervalSince1970), .int(collectionID)])
    }

    // MARK: Verschobene Dateien

    /// Zieht gespeicherte Pfade nach, nachdem der Abgleich Dateien oder Ordner als verschoben erkannt hat:
    /// Einträge samt Kopien, Quellen der Zusammenfassung, Dokumente der Notfall-Einträge,
    /// ausgeschlossene Ordner und Suchbereiche. Status, Beschreibungen und Kategorien bleiben erhalten.
    /// - Returns: `true`, wenn sich etwas geändert hat.
    @discardableResult
    func applyMoves(_ remap: PathRemap) throws -> Bool {
        guard !remap.isEmpty else { return false }
        var changed = false
        func mapList(_ paths: [String]) -> [String]? {
            let mapped = paths.map { remap.mapped($0) ?? $0 }
            return mapped == paths ? nil : mapped
        }
        func rank(_ status: String) -> Int {
            switch CollectionItemStatus(rawValue: status) {
            case .accepted: 2
            case .rejected: 1
            default: 0
            }
        }

        try database.transaction {
            // Einträge (Schlüssel: Mappe + Pfad). Gibt es den neuen Pfad schon, gewinnt der wichtigere Status.
            var rows: [(collection: Int64, path: String, status: String, copies: [String])] = []
            let select = try database.prepare("SELECT collection_id, path, status, copies FROM collection_items")
            try select.bind([])
            while try select.step() {
                rows.append((select.int64(0), select.text(1) ?? "", select.text(2) ?? "", Self.decodePaths(select.text(3))))
            }
            var statusByKey: [String: String] = [:]
            func key(_ collection: Int64, _ path: String) -> String { "\(collection)\u{0}\(path)" }
            for row in rows { statusByKey[key(row.collection, row.path)] = row.status }

            let remove = try database.prepare("DELETE FROM collection_items WHERE collection_id = ? AND path = ?")
            let update = try database.prepare(
                "UPDATE collection_items SET path = ?, copies = ? WHERE collection_id = ? AND path = ?"
            )
            for row in rows {
                guard statusByKey[key(row.collection, row.path)] != nil else { continue } // schon entfernt
                let newPath = remap.mapped(row.path) ?? row.path
                let newCopies = (mapList(row.copies) ?? row.copies).filter { $0 != newPath }
                guard newPath != row.path || newCopies != row.copies else { continue }
                if newPath != row.path, let other = statusByKey[key(row.collection, newPath)] {
                    if rank(other) >= rank(row.status) {
                        try remove.run([.int(row.collection), .text(row.path)])
                        statusByKey[key(row.collection, row.path)] = nil
                        changed = true
                        continue
                    }
                    try remove.run([.int(row.collection), .text(newPath)])
                }
                try update.run([.text(newPath), .text(Self.encodePaths(newCopies)), .int(row.collection), .text(row.path)])
                statusByKey[key(row.collection, row.path)] = nil
                statusByKey[key(row.collection, newPath)] = row.status
                changed = true
            }

            // JSON-Listen von Pfaden: Quellen der Zusammenfassung, Dokumente der Notfall-Einträge.
            for (table, column, idColumn) in [("collections", "summary_sources", "id"), ("emergency_entries", "documents", "id")] {
                var updates: [(id: Int64, paths: [String])] = []
                let statement = try database.prepare("SELECT \(idColumn), \(column) FROM \(table) WHERE \(column) <> '[]'")
                try statement.bind([])
                while try statement.step() {
                    if let mapped = mapList(Self.decodePaths(statement.text(1))) { updates.append((statement.int64(0), mapped)) }
                }
                let write = try database.prepare("UPDATE \(table) SET \(column) = ? WHERE \(idColumn) = ?")
                for item in updates { try write.run([.text(Self.encodePaths(item.paths)), .int(item.id)]) }
                changed = changed || !updates.isEmpty
            }

            // Ordner-Regeln: ausgeschlossene Ordner und Suchbereiche der Mappe.
            for table in ["collection_excluded_folders", "collection_search_folders"] {
                var folders: [(collection: Int64, folder: String)] = []
                let statement = try database.prepare("SELECT collection_id, folder FROM \(table)")
                try statement.bind([])
                while try statement.step() { folders.append((statement.int64(0), statement.text(1) ?? "")) }
                let known = Set(folders.map { key($0.collection, $0.folder) })
                let write = try database.prepare("UPDATE \(table) SET folder = ? WHERE collection_id = ? AND folder = ?")
                let drop = try database.prepare("DELETE FROM \(table) WHERE collection_id = ? AND folder = ?")
                for row in folders {
                    guard let mapped = remap.mappedFolder(row.folder), mapped != row.folder else { continue }
                    if known.contains(key(row.collection, mapped)) {
                        try drop.run([.int(row.collection), .text(row.folder)])
                    } else {
                        try write.run([.text(mapped), .int(row.collection), .text(row.folder)])
                    }
                    changed = true
                }
            }

            // Suchbereiche einzelner Kategorien (JSON-Liste von Ordnern).
            var categoryUpdates: [(collection: Int64, key: String, folders: [String])] = []
            let categories = try database.prepare(
                "SELECT collection_id, key, search_folders FROM collection_categories WHERE search_folders <> '[]'"
            )
            try categories.bind([])
            while try categories.step() {
                let folders = Self.decodePaths(categories.text(2))
                let mapped = folders.map { remap.mappedFolder($0) ?? $0 }
                if mapped != folders { categoryUpdates.append((categories.int64(0), categories.text(1) ?? "", mapped)) }
            }
            let writeCategory = try database.prepare(
                "UPDATE collection_categories SET search_folders = ? WHERE collection_id = ? AND key = ?"
            )
            for item in categoryUpdates {
                try writeCategory.run([.text(Self.encodePaths(item.folders)), .int(item.collection), .text(item.key)])
            }
            changed = changed || !categoryUpdates.isEmpty
        }
        return changed
    }

    static func encodePaths(_ paths: [String]) -> String {
        (try? String(decoding: JSONEncoder().encode(paths), as: UTF8.self)) ?? "[]"
    }

    static func decodePaths(_ text: String?) -> [String] {
        guard let data = text?.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    /// Spalten einer Mappe in der Reihenfolge, die `collection(from:)` erwartet (0–12).
    private static func collectionColumns(_ prefix: String = "") -> String {
        ["id", "name", "kind", "topic", "created_at", "updated_at", "last_refresh",
         "summary", "summary_sources", "summary_edited", "summary_created_at", "include_summary", "notes"]
            .map { prefix + $0 }
            .joined(separator: ", ")
    }

    private static func collection(from statement: SQLiteStatement) -> DocumentCollection {
        let lastRefresh = statement.double(6)
        let summary = statement.text(7).map { text in
            TopicSummary(
                text: text,
                sources: decodePaths(statement.text(8)),
                isEdited: statement.int(9) != 0,
                createdAt: Date(timeIntervalSince1970: statement.double(10))
            )
        }
        return DocumentCollection(
            id: statement.int64(0),
            name: statement.text(1) ?? "",
            kind: CollectionKind(rawValue: statement.text(2) ?? "") ?? .topic,
            topic: statement.text(3) ?? "",
            createdAt: Date(timeIntervalSince1970: statement.double(4)),
            updatedAt: Date(timeIntervalSince1970: statement.double(5)),
            lastRefresh: lastRefresh > 0 ? Date(timeIntervalSince1970: lastRefresh) : nil,
            summary: summary,
            includeSummary: statement.int(11) != 0,
            notes: statement.text(12) ?? ""
        )
    }
}
