import Foundation

/// Ergebnis der Verarbeitung einer Datei.
enum FileStatus: String, Sendable, CaseIterable, Codable {
    case indexed
    case noText = "no_text"
    case failed
    case cloudOnly = "cloud_only"
    case tooLarge = "too_large"
    /// Kein unterstütztes Dokument (z. B. ein Bild): nur über den Dateinamen auffindbar, ohne Text und Embeddings.
    case nameOnly = "name_only"

    var title: String {
        switch self {
        case .indexed: String(localized: "Indexed")
        case .noText: String(localized: "No Text")
        case .failed: String(localized: "Errors")
        case .cloudOnly: String(localized: "Only in the Cloud")
        case .tooLarge: String(localized: "Too Large")
        case .nameOnly: String(localized: "Name Only")
        }
    }
}

/// Eine Zeile der Tabelle `files`.
struct FileRecord: Sendable, Equatable {
    var path: String
    var size: Int64
    var mtime: Double
    var hash: String?
    var status: FileStatus
    var error: String?
    var chunkCount: Int
    var indexedAt: Double
    /// Mit welcher `ProcessingVersion` die Datei verarbeitet wurde.
    var processingVersion: Int = ProcessingVersion.initial
    /// Prüfwert des extrahierten Inhalts – entscheidet nach einem Versionssprung, ob neu eingebettet wird.
    var contentHash: String? = nil
}

/// Ein Chunk, wie er gespeichert wird (Embedding als Float32).
struct StoredChunk: Sendable, Equatable {
    var ordinal: Int
    var location: String?
    var text: String
    var embedding: [Float]
}

/// Alle Embeddings zeilenweise hintereinander (`chunkIDs.count × dimensions`).
struct EmbeddingMatrix: Sendable {
    var chunkIDs: [Int64]
    var dimensions: Int
    var values: [Float]
}

struct ChunkDetail: Sendable, Equatable {
    var id: Int64
    var path: String
    var ordinal: Int
    var location: String?
    var text: String
}

struct IndexStats: Sendable, Equatable {
    /// Dokumente je Status – ohne die Dateien, die nur über ihren Namen auffindbar sind (`nameOnlyFiles`).
    var filesByStatus: [FileStatus: Int] = [:]
    /// Weitere Dateien in den Ordnern (z. B. Bilder), nur über den Dateinamen auffindbar.
    var nameOnlyFiles = 0
    /// Abschnitte der Dokumente (ohne Steckbriefe der Mediatheken).
    var chunkCount = 0
    /// Steckbriefe der Mediatheken (je Album bzw. Film einer) und ihre Abschnitte.
    var mediaProfileCount = 0
    var mediaChunkCount = 0
    var databaseBytes: Int64 = 0
    var lastSync: Date?

    var indexedFiles: Int { filesByStatus[.indexed] ?? 0 }
    var totalFiles: Int { filesByStatus.values.reduce(0, +) }
    /// Gibt es Embeddings (Dokumente oder Medien)? Dann ist das Embedding-Modell festgelegt.
    var hasEmbeddings: Bool { chunkCount + mediaChunkCount > 0 }
}

enum IndexMetaKey: String {
    case schemaVersion = "schema_version"
    case embeddingModel = "embedding_model"
    case embeddingDimensions = "embedding_dimensions"
    case lastSync = "last_sync"
    case keywordIndexReady = "keyword_index_ready"
    case contentHashesReady = "content_hashes_ready"
    /// Sprache, in der die Steckbriefe der Mediatheken geschrieben sind („de“, „en“).
    case mediaProfileLanguage = "media_profile_language"
    /// Stand der Zuordnung von Fundorten zu Einträgen (2: CDs bzw. Teile gehören zu einem Eintrag).
    case mediaGroupingVersion = "media_grouping_version"
    /// Stand der TMDb-Suche (2: Titel mit Umlauten werden in üblicher Form gesucht – „nicht gefunden“ einmal neu).
    case filmSearchVersion = "film_search_version"
    /// Stand der gespeicherten Filmangaben (2: mit englischer Handlung) – steigt er, werden alle einmal neu geladen.
    case filmDetailsVersion = "film_details_version"
}
