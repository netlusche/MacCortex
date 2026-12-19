import Foundation

/// Ein gespeicherter Chat in der Verlaufsliste (ohne Nachrichten).
struct ChatSummary: Identifiable, Equatable, Sendable {
    let id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    /// Angepinnt seit; `nil` = nicht angepinnt.
    var pinnedAt: Date? = nil
    /// Aktueller Bereich des Chats (gilt für die nächste Frage).
    var scope: ChatScope = .all

    var isPinned: Bool { pinnedAt != nil }

    /// Angepinnte zuerst (zuletzt angepinnt oben), dann nach letzter Benutzung.
    static func listOrder(_ lhs: ChatSummary, _ rhs: ChatSummary) -> Bool {
        switch (lhs.pinnedAt, rhs.pinnedAt) {
        case let (left?, right?): left > right
        case (.some, nil): true
        case (nil, .some): false
        case (nil, nil): lhs.updatedAt > rhs.updatedAt
        }
    }
}

/// Zeitabschnitte der Verlaufsliste (nur für nicht angepinnte Chats).
enum ChatDateGroup: Int, CaseIterable, Comparable, Sendable {
    case today, yesterday, lastWeek, older

    var title: String {
        switch self {
        case .today: String(localized: "Today")
        case .yesterday: String(localized: "Yesterday")
        case .lastWeek: String(localized: "Previous 7 Days")
        case .older: String(localized: "Older")
        }
    }

    static func of(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> ChatDateGroup {
        if calendar.isDate(date, inSameDayAs: now) { return .today }
        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
              let weekAgo = calendar.date(byAdding: .day, value: -7, to: today) else { return .older }
        if date >= yesterday { return .yesterday }
        return date >= weekAgo ? .lastWeek : .older
    }

    static func < (lhs: ChatDateGroup, rhs: ChatDateGroup) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Dauerhafter Chat-Verlauf (SQLite). Eigene Datei neben dem Index, damit „Index zurücksetzen“
/// keine Chats löscht. Quellen werden samt Passagentext gespeichert – alte Antworten bleiben
/// lesbar, auch wenn sich der Index ändert oder Dateien verschwinden.
actor ChatStore {
    /// 1 = Chats + Nachrichten (Quellen als JSON) · 2 = angepinnte Chats (`chats.pinned_at`)
    /// · 3 = Bereich je Chat und je Frage (`chats.scope`, `chat_turns.scope`, JSON; NULL = alle Dokumente)
    /// · 4 = Antwort mit Bezug auf die vorige Frage (`chat_turns.follow_up`)
    /// · 5 = Musik-Antworten (`chat_turns.music`, JSON: Wunsch und Zahl der passenden Alben)
    /// · 6 = Film-Antworten (`chat_turns.film`, JSON: Wunsch und Zahl der passenden Filme)
    static let schemaVersion = 6

    private let database: SQLiteDatabase
    let url: URL

    /// `~/Library/Application Support/MacCortex/chats.sqlite`
    static func defaultURL() throws -> URL {
        try IndexStore.defaultURL().deletingLastPathComponent().appending(path: "chats.sqlite")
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

            CREATE TABLE IF NOT EXISTS chats (
                id           TEXT PRIMARY KEY,
                title        TEXT    NOT NULL,
                title_edited INTEGER NOT NULL DEFAULT 0,
                created_at   REAL    NOT NULL,
                updated_at   REAL    NOT NULL
            );

            -- Die Nachrichten-ID steckt in den [n]-Verweisen (maccortex-source://n?turn=…) und bleibt daher fest.
            CREATE TABLE IF NOT EXISTS chat_turns (
                id         TEXT PRIMARY KEY,
                chat_id    TEXT    NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
                position   INTEGER NOT NULL,
                role       TEXT    NOT NULL,
                text       TEXT    NOT NULL,
                state      TEXT    NOT NULL,
                error      TEXT,
                sources    TEXT    NOT NULL DEFAULT '[]',
                model      TEXT,
                created_at REAL    NOT NULL
            );
            CREATE INDEX IF NOT EXISTS chat_turns_chat ON chat_turns(chat_id, position);
            """)
        // Schema 2: angepinnt seit (NULL = nicht angepinnt).
        let chatColumns = try Self.columnNames(of: "chats", in: database)
        if !chatColumns.contains("pinned_at") {
            try database.execute("ALTER TABLE chats ADD COLUMN pinned_at REAL")
        }
        // Schema 3: Bereich (Ordner oder Mappe) des Chats und je Frage.
        if !chatColumns.contains("scope") {
            try database.execute("ALTER TABLE chats ADD COLUMN scope TEXT")
        }
        let turnColumns = try Self.columnNames(of: "chat_turns", in: database)
        if !turnColumns.contains("scope") {
            try database.execute("ALTER TABLE chat_turns ADD COLUMN scope TEXT")
        }
        // Schema 4: Folgefrage.
        if !turnColumns.contains("follow_up") {
            try database.execute("ALTER TABLE chat_turns ADD COLUMN follow_up INTEGER NOT NULL DEFAULT 0")
        }
        // Schema 5: Musik-Antwort.
        if !turnColumns.contains("music") {
            try database.execute("ALTER TABLE chat_turns ADD COLUMN music TEXT")
        }
        // Schema 6: Film-Antwort.
        if !turnColumns.contains("film") {
            try database.execute("ALTER TABLE chat_turns ADD COLUMN film TEXT")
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

    // MARK: Chats

    /// Alle Chats: angepinnte zuerst (zuletzt angepinnt oben), dann zuletzt benutzte.
    func chats() throws -> [ChatSummary] {
        let statement = try database.prepare("""
            SELECT id, title, created_at, updated_at, pinned_at, scope FROM chats
            ORDER BY pinned_at IS NULL, pinned_at DESC, updated_at DESC
            """)
        try statement.bind([])
        var result: [ChatSummary] = []
        while try statement.step() {
            guard let id = statement.text(0).flatMap(UUID.init(uuidString:)) else { continue }
            result.append(ChatSummary(
                id: id,
                title: statement.text(1) ?? "",
                createdAt: Date(timeIntervalSinceReferenceDate: statement.double(2)),
                updatedAt: Date(timeIntervalSinceReferenceDate: statement.double(3)),
                pinnedAt: statement.text(4) == nil ? nil : Date(timeIntervalSinceReferenceDate: statement.double(4)),
                scope: ChatScope.decode(statement.text(5))
            ))
        }
        return result
    }

    func createChat(id: UUID, title: String, scope: ChatScope = .all, now: Date = .now) throws {
        try database.prepare("""
            INSERT INTO chats(id, title, created_at, updated_at, scope) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(id) DO NOTHING
            """)
            .run([
                .text(id.uuidString), .text(title), .double(now.timeIntervalSinceReferenceDate),
                .double(now.timeIntervalSinceReferenceDate), .optionalText(scope.json)
            ])
    }

    /// Bereich eines Chats ändern (ändert nicht die Reihenfolge der Liste).
    func setScope(_ scope: ChatScope, id: UUID) throws {
        try database.prepare("UPDATE chats SET scope = ? WHERE id = ?")
            .run([.optionalText(scope.json), .text(id.uuidString)])
    }

    /// Umbenennen ändert nicht die Reihenfolge der Liste.
    func rename(id: UUID, title: String) throws {
        try database.prepare("UPDATE chats SET title = ?, title_edited = 1 WHERE id = ?")
            .run([.text(title), .text(id.uuidString)])
    }

    /// Anpinnen behält den ursprünglichen Zeitpunkt, wenn ein Chat schon angepinnt ist.
    func setPinned(_ pinned: Bool, ids: some Collection<UUID>, now: Date = .now) throws {
        let statement = try database.prepare(pinned
            ? "UPDATE chats SET pinned_at = COALESCE(pinned_at, ?) WHERE id = ?"
            : "UPDATE chats SET pinned_at = NULL WHERE id = ?")
        try database.transaction {
            for id in ids {
                try statement.run(pinned ? [.double(now.timeIntervalSinceReferenceDate), .text(id.uuidString)] : [.text(id.uuidString)])
            }
        }
    }

    /// Löscht Chats samt Nachrichten.
    func delete(ids: some Collection<UUID>) throws {
        let statement = try database.prepare("DELETE FROM chats WHERE id = ?")
        try database.transaction {
            for id in ids { try statement.run([.text(id.uuidString)]) }
        }
    }

    /// Chats, in deren Titel oder Nachrichten alle Suchwörter vorkommen – ohne Rücksicht auf
    /// Groß-/Kleinschreibung und Akzente (in Swift, weil SQLite `LIKE` Umlaute nicht faltet).
    func chatIDs(matching query: String) throws -> Set<UUID> {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return [] }
        let statement = try database.prepare("""
            SELECT id, title FROM chats
            UNION ALL
            SELECT chat_id, text FROM chat_turns
            """)
        try statement.bind([])
        var texts: [UUID: [String]] = [:]
        while try statement.step() {
            guard let id = statement.text(0).flatMap(UUID.init(uuidString:)), let text = statement.text(1) else { continue }
            texts[id, default: []].append(text)
        }
        return Set(texts.compactMap { id, texts in
            terms.allSatisfy { term in
                texts.contains { $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            } ? id : nil
        })
    }

    // MARK: Nachrichten

    func turns(in chatID: UUID) throws -> [ChatTurn] {
        let statement = try database.prepare("""
            SELECT id, role, text, state, error, sources, scope, follow_up, music, film FROM chat_turns
            WHERE chat_id = ? ORDER BY position
            """)
        try statement.bind([.text(chatID.uuidString)])
        var result: [ChatTurn] = []
        while try statement.step() {
            guard let id = statement.text(0).flatMap(UUID.init(uuidString:)) else { continue }
            let role: ChatTurn.Role = statement.text(1) == "user" ? .user : .assistant
            let sources = statement.text(5)
                .flatMap { try? JSONDecoder().decode([ChatSource].self, from: Data($0.utf8)) } ?? []
            result.append(ChatTurn(
                id: id,
                role: role,
                text: statement.text(2) ?? "",
                sources: sources,
                state: Self.state(statement.text(3), error: statement.text(4)),
                // NULL = alle Dokumente; bleibt nil wie bei einer Frage, die ohne Bereich gestellt wurde.
                scope: statement.text(6).map { ChatScope.decode($0) },
                isFollowUp: statement.int(7) != 0,
                music: statement.text(8).flatMap { try? JSONDecoder().decode(MusicAnswerInfo.self, from: Data($0.utf8)) },
                film: statement.text(9).flatMap { try? JSONDecoder().decode(FilmAnswerInfo.self, from: Data($0.utf8)) }
            ))
        }
        return result
    }

    /// Zieht die Pfade gespeicherter Quellen nach, nachdem der Abgleich Dateien als verschoben erkannt hat.
    /// - Returns: Anzahl der geänderten Nachrichten.
    @discardableResult
    func applyMoves(_ remap: PathRemap) throws -> Int {
        guard !remap.isEmpty else { return 0 }
        var updates: [(id: String, sources: String)] = []
        let statement = try database.prepare("SELECT id, sources FROM chat_turns WHERE sources <> '[]'")
        try statement.bind([])
        while try statement.step() {
            guard let id = statement.text(0),
                  let sources = statement.text(1).flatMap({ try? JSONDecoder().decode([ChatSource].self, from: Data($0.utf8)) }),
                  let mapped = sources.remapped(remap),
                  let json = (try? JSONEncoder().encode(mapped)).flatMap({ String(data: $0, encoding: .utf8) })
            else { continue }
            updates.append((id, json))
        }
        try applyScopeMoves(remap)
        guard !updates.isEmpty else { return 0 }
        try database.transaction {
            let write = try database.prepare("UPDATE chat_turns SET sources = ? WHERE id = ?")
            for update in updates { try write.run([.text(update.sources), .text(update.id)]) }
        }
        return updates.count
    }

    /// Ordner-Bereiche von Chats und Fragen nach einem Umzug nachziehen.
    private func applyScopeMoves(_ remap: PathRemap) throws {
        for table in ["chats", "chat_turns"] {
            var updates: [(id: String, scope: String?)] = []
            let statement = try database.prepare("SELECT id, scope FROM \(table) WHERE scope IS NOT NULL")
            try statement.bind([])
            while try statement.step() {
                guard let id = statement.text(0),
                      let mapped = ChatScope.decode(statement.text(1)).remapped(remap) else { continue }
                updates.append((id, mapped.json))
            }
            guard !updates.isEmpty else { continue }
            try database.transaction {
                let write = try database.prepare("UPDATE \(table) SET scope = ? WHERE id = ?")
                for update in updates { try write.run([.optionalText(update.scope), .text(update.id)]) }
            }
        }
    }

    /// Legt eine Nachricht an oder aktualisiert sie. Eine Antwort, die noch läuft, wird als
    /// „abgebrochen“ gespeichert – so steht sie richtig da, falls die App vorher beendet wird.
    func saveTurn(_ turn: ChatTurn, in chatID: UUID, position: Int, model: String? = nil, now: Date = .now) throws {
        let sources = (try? JSONEncoder().encode(turn.sources)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let music = turn.music.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        let film = turn.film.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        let (state, error) = Self.persisted(turn.state)
        try database.transaction {
            try database.prepare("""
                INSERT INTO chat_turns(id, chat_id, position, role, text, state, error, sources, model, created_at, scope,
                                       follow_up, music, film)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    text = excluded.text, state = excluded.state, error = excluded.error,
                    sources = excluded.sources, model = COALESCE(excluded.model, chat_turns.model),
                    follow_up = excluded.follow_up, music = excluded.music, film = excluded.film
                """)
                .run([
                    .text(turn.id.uuidString), .text(chatID.uuidString), .int(Int64(position)),
                    .text(turn.role == .user ? "user" : "assistant"), .text(turn.text),
                    .text(state), .optionalText(error), .text(sources), .optionalText(model),
                    .double(now.timeIntervalSinceReferenceDate), .optionalText(turn.scope?.json),
                    .int(turn.isFollowUp ? 1 : 0), .optionalText(music), .optionalText(film)
                ])
            try database.prepare("UPDATE chats SET updated_at = ? WHERE id = ?")
                .run([.double(now.timeIntervalSinceReferenceDate), .text(chatID.uuidString)])
        }
    }

    // MARK: Status

    static func persisted(_ state: ChatTurn.State) -> (String, String?) {
        switch state {
        case .done: ("done", nil)
        case .noSources: ("no_sources", nil)
        case .failed(let message): ("failed", message)
        case .retrieving, .generating, .stopped: ("stopped", nil)
        }
    }

    static func state(_ text: String?, error: String?) -> ChatTurn.State {
        switch text {
        case "done": .done
        case "no_sources": .noSources
        case "failed": .failed(error ?? String(localized: "Unknown error"))
        default: .stopped
        }
    }

    /// Titel aus der ersten Frage: eine Zeile, höchstens etwa 60 Zeichen, an einer Wortgrenze gekürzt.
    static func title(from question: String, limit: Int = 60) -> String {
        let line = question.split(whereSeparator: \.isNewline).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard line.count > limit else { return line }
        let cut = line.prefix(limit)
        let trimmed = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return trimmed.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + " …"
    }
}
