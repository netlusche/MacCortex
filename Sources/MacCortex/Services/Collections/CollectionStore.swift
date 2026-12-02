import Foundation

/// Persistente Mappen (SQLite). Eigene Datei neben dem Index, damit „Index zurücksetzen“ keine Mappen löscht.
actor CollectionStore {
    /// 1 = Mappen + Dokumente · 2 = identische Kopien je Dokument (`copies`)
    /// · 3 = ausgeschlossene Ordner je Mappe (`collection_excluded_folders`)
    /// · 4 = Kurzbeschreibungen je Dokument und Themen-Zusammenfassung je Mappe
    /// · 5 = Notfallmappe: Kategorien je Mappe (`collection_categories`), Kategorie und Namens-Treffer je Dokument
    static let schemaVersion = 5

    private let database: SQLiteDatabase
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
                acceptedCount: statement.int(12),
                suggestedCount: statement.int(13),
                newCount: statement.int(14)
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
    /// oder gehört zu einer Kategorie, die „nicht zutrifft“. Solche Vorschläge werden nicht gezählt.
    private static let hiddenCondition = """
        (EXISTS (SELECT 1 FROM collection_excluded_folders x
                 WHERE x.collection_id = i.collection_id
                   AND substr(i.path, 1, length(x.folder) + 1) = x.folder || '/')
         OR EXISTS (SELECT 1 FROM collection_categories k
                    WHERE k.collection_id = i.collection_id AND k.key = i.category AND k.applicable = 0))
        """

    // MARK: Kategorien (Notfallmappe)

    func categories(in collectionID: Int64) throws -> [EmergencyCategory] {
        let statement = try database.prepare("""
            SELECT key, title, symbol, terms, applicable FROM collection_categories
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
                isApplicable: statement.int(4) != 0
            ))
        }
        return result
    }

    /// Ersetzt die Kategorien (Reihenfolge = Position). Dokumente einer entfernten Kategorie sind danach ohne Kategorie.
    func setCategories(_ categories: [EmergencyCategory], in collectionID: Int64, now: Date = .now) throws {
        try database.transaction {
            try database.prepare("DELETE FROM collection_categories WHERE collection_id = ?").run([.int(collectionID)])
            let insert = try database.prepare("""
                INSERT INTO collection_categories(collection_id, key, title, symbol, terms, position, applicable)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """)
            for (position, category) in categories.enumerated() {
                try insert.run([
                    .int(collectionID), .text(category.key), .text(category.title), .text(category.symbol),
                    .text(category.terms), .int(Int64(position)), .int(category.isApplicable ? 1 : 0)
                ])
            }
            try database.prepare("""
                UPDATE collection_items SET category = NULL, category_edited = 0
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
            let statement = try database.prepare("""
                UPDATE collection_items SET category = ?, category_edited = 1 WHERE collection_id = ? AND path = ?
                """)
            for path in paths {
                try statement.run([.optionalText(key), .int(collectionID), .text(path)])
            }
            try touch(collectionID, now: now)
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
                   description, description_edited, category, category_edited, folder_match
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
                folderMatch: statement.text(13)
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
            try touch(collectionID, now: now)
        }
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

    // MARK: Hilfsfunktionen

    private func touch(_ collectionID: Int64, now: Date) throws {
        try database.prepare("UPDATE collections SET updated_at = ? WHERE id = ?")
            .run([.double(now.timeIntervalSince1970), .int(collectionID)])
    }

    static func encodePaths(_ paths: [String]) -> String {
        (try? String(decoding: JSONEncoder().encode(paths), as: UTF8.self)) ?? "[]"
    }

    static func decodePaths(_ text: String?) -> [String] {
        guard let data = text?.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    /// Spalten einer Mappe in der Reihenfolge, die `collection(from:)` erwartet (0–11).
    private static func collectionColumns(_ prefix: String = "") -> String {
        ["id", "name", "kind", "topic", "created_at", "updated_at", "last_refresh",
         "summary", "summary_sources", "summary_edited", "summary_created_at", "include_summary"]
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
            includeSummary: statement.int(11) != 0
        )
    }
}
