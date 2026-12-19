import Foundation

/// Art einer Mediathek – wird beim Hinzufügen gewählt.
enum MediaLibraryKind: String, Sendable, CaseIterable {
    case music
    case films
}

/// Art eines Eintrags: ein Album (Musik) oder ein Film.
enum MediaItemKind: String, Sendable {
    case album
    case film
}

/// Welche Filmfassung zuerst steht und abgespielt wird (Einstellung). Versteckt wird nie eine.
enum FilmVersionPreference: String, Sendable, CaseIterable {
    /// Bis TMDb die Originalsprache kennt (Phase 2): Reihenfolge der Mediatheken.
    case original
    case german = "de"
    case english = "en"

    /// Sprachcode der bevorzugten Tonspur; `nil` = Originalfassung.
    var languageCode: String? {
        switch self {
        case .original: nil
        case .german: "de"
        case .english: "en"
        }
    }
}

/// Ein Ordner mit Musik oder Filmen, lokal oder auf einem Netzlaufwerk.
struct MediaLibrary: Identifiable, Sendable, Equatable {
    var id: Int64
    var name: String
    var kind: MediaLibraryKind
    var rootPath: String
    /// Adresse zum Wiedereinbinden eines Netzlaufwerks, z. B. `smb://pi@raspi/datenbackup`.
    var remountURL: String?
    /// Sprache der Filme, falls der Ordner einheitlich ist („de“, „en“) – Ersatz für Dateien,
    /// die ihre Tonspuren nicht verraten (avi, mkv).
    var language: String?
    var lastSync: Date?

    var rootURL: URL { URL(fileURLWithPath: rootPath, isDirectory: true) }

    /// Wert für `language`: Die Filme liegen in ihrer Originalfassung vor – welche Sprache das ist,
    /// weiß MacCortex erst mit TMDb (Phase 2).
    static let originalVersion = "original"
}

/// Wie ein Eintrag benannt ist – aus Ordner- bzw. Dateinamen, ohne eine Datei zu lesen.
enum MediaName: Sendable, Equatable {
    case album(artist: String, album: String)
    case film(title: String, year: Int?)

    var itemKind: MediaItemKind {
        switch self {
        case .album: .album
        case .film: .film
        }
    }

    /// Schlüssel, unter dem Fundorte zu einem Eintrag zusammengefasst werden
    /// (Musik nach Künstler + Album, Filme nach Titel + Jahr – normalisiert).
    var groupKey: String {
        switch self {
        case .album(let artist, let album):
            "album|\(MediaNaming.normalized(artist))|\(MediaNaming.normalized(album))"
        case .film(let title, let year):
            "film|\(MediaNaming.normalized(title))|\(year.map(String.init) ?? "")"
        }
    }
}

/// Ein Album- oder Filmordner bzw. eine Filmdatei aus der Ordnerliste – noch ohne gelesenen Inhalt.
struct MediaCandidate: Sendable, Equatable {
    var path: String
    var isDirectory: Bool
    var name: MediaName
    var mtime: Double
    /// Dateigröße (Filmdatei); bei Ordnern 0.
    var size: Int64
    /// Untertitel neben einer Filmdatei (Dateinamen).
    var subtitles: [String] = []
    /// CD bzw. Teil, wenn ein Album oder Film auf mehrere Ordner/Dateien verteilt ist („CD2“, „part 2“).
    var part: Int? = nil

    var url: URL { URL(fileURLWithPath: path, isDirectory: isDirectory) }

    /// Änderungsstand ohne Dateizugriff: ändert er sich, wird der Fundort neu gelesen.
    var signature: String {
        var value = String(format: "%.3f|%lld", mtime, size)
        if !subtitles.isEmpty { value += "|" + subtitles.joined(separator: "/") }
        return value
    }
}

/// Ergebnis der Ordnerliste einer Mediathek.
struct MediaListing: Sendable {
    var candidates: [MediaCandidate] = []
    /// Unterordner, die nicht gelesen werden konnten – ihre bekannten Fundorte bleiben erhalten.
    var unreadableFolders: [String] = []
}

/// Ein Titel eines Albums oder ein Teil eines mehrteiligen Films.
struct MediaTrack: Sendable, Equatable {
    var disc: Int?
    var number: Int?
    var title: String
    /// Pfad relativ zum Album- bzw. Filmordner (z. B. „CD1/1-01 Titel.m4a“).
    var fileName: String
}

/// Ein gelesener Fundort: Angaben aus Tags bzw. Dateinamen.
struct MediaLocationScan: Sendable {
    var candidate: MediaCandidate
    var title: String
    var artist: String?
    var year: Int?
    var genre: String?
    /// z. B. „ALAC“, „AAC“, „MP3“, „MP4“.
    var format: String?
    var isLossless = false
    /// Summe der Dateigrößen.
    var size: Int64 = 0
    var duration: Double?
    var width: Int?
    var height: Int?
    var subtitles: [String] = []
    /// Sprachen der Tonspuren bzw. Untertitel aus der Datei („de“, „en“) – leer, wenn sie nichts verrät.
    var audioLanguages: [String] = []
    var subtitleLanguages: [String] = []
    var tracks: [MediaTrack] = []
    var artwork: Data?
}

/// Gespeicherter Stand eines Fundorts – für den Abgleich.
struct StoredMediaLocation: Sendable, Equatable {
    var id: Int64
    var itemID: Int64
    var path: String
    var signature: String
    /// Mit welchem Stand des Scanners gelesen – ältere werden neu gelesen.
    var scanVersion: Int = 1
}

/// Ein Fundort samt Mediathek, wie ihn Steckbrief und Vorschau brauchen.
struct MediaLocationRecord: Sendable, Equatable {
    var id: Int64
    var libraryID: Int64
    var libraryName: String
    var language: String?
    var path: String
    var mtime: Double
    var size: Int64
    var title: String
    var artist: String?
    var year: Int?
    var genre: String?
    var format: String?
    var isLossless: Bool
    var duration: Double?
    var width: Int?
    var height: Int?
    var subtitles: [String]
    var audioLanguages: [String] = []
    var subtitleLanguages: [String] = []
    var tracks: [MediaTrack]
    /// CD bzw. Teil (siehe `MediaCandidate.part`).
    var part: Int? = nil
    /// Originalsprache des Films (von TMDb), falls bekannt.
    var originalLanguage: String? = nil

    /// Tonspuren: aus der Datei, sonst die Sprache der Mediathek (falls einheitlich) – bei einer Mediathek mit
    /// Originalfassungen die Originalsprache von TMDb –, sonst unbekannt.
    var effectiveAudioLanguages: [String] {
        guard audioLanguages.isEmpty else { return audioLanguages }
        guard let language else { return [] }
        if language == MediaLibrary.originalVersion { return originalLanguage.map { [$0] } ?? [] }
        return [language]
    }

    /// Originalfassung: aus einer Mediathek mit Originalfassungen oder mit Tonspur in der Originalsprache.
    var isOriginalVersion: Bool {
        if language == MediaLibrary.originalVersion { return true }
        guard let originalLanguage else { return false }
        return effectiveAudioLanguages.contains(originalLanguage)
    }

    /// Ein Film-Fundort ist eine Datei; Alben und mehrteilige Filme sind Ordner.
    var isFile: Bool { MediaNaming.isVideo(URL(fileURLWithPath: path)) }

    /// Die Dateien zum Abspielen, in Reihenfolge.
    var playableURLs: [URL] {
        if isFile { return [URL(fileURLWithPath: path)] }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        return tracks.map { folder.appending(path: $0.fileName) }
    }

    func url(of track: MediaTrack) -> URL {
        isFile ? URL(fileURLWithPath: path) : URL(fileURLWithPath: path, isDirectory: true).appending(path: track.fileName)
    }
}

/// Eine Fassung eines Eintrags: ein Fundort – oder mehrere, wenn das Album auf CDs bzw. der Film auf Teile
/// in eigenen Ordnern/Dateien derselben Mediathek verteilt ist (dann gehören sie zusammen).
struct MediaVersion: Sendable, Equatable, Identifiable {
    /// Die Teile, nach CD bzw. Teil sortiert; mindestens einer.
    var parts: [MediaLocationRecord]
    /// Unterscheidet mehrere Fassungen in derselben Mediathek („Extended“, „Kinofassung“, „AVI“).
    var edition: String?

    var id: Int64 { primary.id }
    var primary: MediaLocationRecord { parts[0] }
    var libraryID: Int64 { primary.libraryID }
    var libraryName: String { primary.libraryName }
    var isLossless: Bool { primary.isLossless }
    var isOriginalVersion: Bool { primary.isOriginalVersion }
    var format: String? { primary.format }
    var effectiveAudioLanguages: [String] { primary.effectiveAudioLanguages }
    var subtitleLanguages: [String] { MediaNaming.uniqueLanguages(parts.flatMap(\.subtitleLanguages)) }
    var hasSubtitles: Bool { parts.contains { !$0.subtitles.isEmpty } }
    var size: Int64 { parts.reduce(0) { $0 + $1.size } }
    var isMultiPart: Bool { parts.count > 1 }

    /// Gesamtdauer – nur, wenn sie für alle Teile bekannt ist.
    var duration: Double? {
        let known = parts.compactMap(\.duration)
        return known.count == parts.count ? known.reduce(0, +) : nil
    }

    /// „Music (AAC)“ bzw. „movies_german · Extended“.
    var label: String { edition.map { "\(libraryName) · \($0)" } ?? libraryName }

    /// Titel aller Teile in Reihenfolge; bei mehreren Teilen mit CD-Nummer.
    var tracks: [MediaTrack] { entries.map(\.track) }

    /// Die Dateien zum Abspielen, in Reihenfolge.
    var playableURLs: [URL] { entries.map(\.url) }

    func url(of track: MediaTrack) -> URL? {
        entries.first { $0.track == track }?.url
    }

    private var entries: [(track: MediaTrack, url: URL)] {
        parts.enumerated().flatMap { index, location -> [(track: MediaTrack, url: URL)] in
            if location.isFile {
                // Filmdatei: ein Teil = ein Eintrag.
                let title = (location.path as NSString).lastPathComponent
                let track = location.tracks.first ?? MediaTrack(disc: nil, number: nil, title: title, fileName: title)
                var numbered = track
                if isMultiPart { numbered.number = location.part ?? index + 1 }
                return [(numbered, URL(fileURLWithPath: location.path))]
            }
            let folder = URL(fileURLWithPath: location.path, isDirectory: true)
            return location.tracks.map { track in
                var numbered = track
                if isMultiPart { numbered.disc = location.part ?? index + 1 }
                return (numbered, folder.appending(path: track.fileName))
            }
        }
    }
}

/// Ein Eintrag (Album oder Film) mit allen Fundorten.
struct MediaItemDetails: Sendable, Equatable {
    var id: Int64
    var kind: MediaItemKind
    var groupKey: String
    var artworkFile: String?
    var locations: [MediaLocationRecord]
    /// Filmangaben von TMDb, falls zugeordnet.
    var film: TMDbMovie? = nil

    /// TMDb-Nummer, wenn der Eintrag über TMDb gruppiert ist.
    var tmdbID: Int? { groupKey.hasPrefix("film|tmdb:") ? Int(groupKey.dropFirst("film|tmdb:".count)) : nil }
}

/// Dateinamen und Endungen.
enum MediaNaming {
    static let audioExtensions: Set<String> = ["m4a", "mp3", "flac", "aac", "wav", "aif", "aiff", "ogg", "opus", "wma"]
    static let videoExtensions: Set<String> = ["mp4", "m4v", "mkv", "avi", "mov", "mpg", "mpeg", "wmv", "ts", "m2ts", "webm"]
    static let subtitleExtensions: Set<String> = ["srt", "sub", "idx", "ass", "ssa", "vtt"]
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png"]
    /// Bekannte Namen für Cover-Bilder im Albumordner.
    static let coverNames: Set<String> = ["cover", "folder", "front", "albumart", "albumartsmall"]

    static func isAudio(_ url: URL) -> Bool { audioExtensions.contains(url.pathExtension.lowercased()) }
    static func isVideo(_ url: URL) -> Bool { videoExtensions.contains(url.pathExtension.lowercased()) }
    static func isSubtitle(_ url: URL) -> Bool { subtitleExtensions.contains(url.pathExtension.lowercased()) }

    /// Für Vergleiche: klein, ohne Akzente, nur Buchstaben und Ziffern, Leerraum vereinheitlicht.
    /// „AC/DC“ und der Ordnername „AC_DC“ ergeben dasselbe.
    static func normalized(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let mapped = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(mapped).split(separator: " ").joined(separator: " ")
    }

    /// CD-Nummer aus einem Albumordner: „X (CD1)“, „X CD 2“, „X [Disc 1]“, „X - Disc2“, „X Disk 1“, „X (2)“.
    /// - Returns: der Name ohne CD-Angabe und die Nummer; ohne Angabe der Name unverändert.
    static func albumPart(_ name: String) -> (base: String, part: Int?) {
        if let match = name.firstMatch(of: /(?i)[\s_\-–]*[\(\[]?\s*\b(?:cd|disc|disk)\s*[-_ ]?\s*(\d{1,2})(?:\s*of\s*\d{1,2})?\s*[\)\]]?/),
           let part = Int(match.output.1) {
            return (clean(name.replacingCharacters(in: match.range, with: " ")), part)
        }
        if let match = name.firstMatch(of: /\s*\((\d{1,2})\)\s*$/), let part = Int(match.output.1) {
            return (clean(name.replacingCharacters(in: match.range, with: "")), part)
        }
        return (name, nil)
    }

    /// Teil eines Films aus dem Namen (ohne Endung): „X (2008) part 1“, „X (1979) CD2“, „X - pt2“, „X [Disc 1]“.
    /// Steht ein Jahr im Namen, zählt nur, was danach kommt („Harry Potter … Part 2 (2011)“ ist kein Teil 2).
    static func filmPart(_ name: String) -> Int? {
        let tail = name.firstMatch(of: /\(\d{4}\)/).map { String(name[$0.range.upperBound...]) } ?? name
        guard let match = tail.firstMatch(of: /(?i)(?:^|[\s_\-–\(\[\.])(?:cd|disc|disk|part|pt\.?|teil)\s*[-_ ]?\s*(\d{1,2})(?:$|[\s_\-\)\]\.])/)
        else { return nil }
        return Int(match.output.1)
    }

    /// Zusatz einer Filmfassung nach „(Jahr)“, ohne Teil-Angabe: „Alien (1979) Extended“ → „Extended“.
    static func filmEdition(_ name: String) -> String? {
        guard let match = name.firstMatch(of: /\(\d{4}\)(.*)$/) else { return nil }
        var rest = String(match.output.1)
        if let part = rest.firstMatch(of: /(?i)[\s_\-–\(\[]*(?:cd|disc|disk|part|pt\.?|teil)\s*[-_ ]?\s*\d{1,2}[\)\]]?/) {
            rest.removeSubrange(part.range)
        }
        let edition = clean(rest)
        return edition.isEmpty ? nil : edition
    }

    private static func clean(_ text: String) -> String {
        // Klammern der CD-Angabe hat der Ausdruck schon mitgenommen – übrige gehören zum Titel.
        text.split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -_–,"))
    }

    /// Name und CD/Teil eines Fundorts allein aus dem Pfad – für Ordnerliste und Neuzuordnung.
    static func name(forPath path: String, kind: MediaLibraryKind) -> (name: MediaName, part: Int?) {
        let url = URL(fileURLWithPath: path)
        switch kind {
        case .music:
            let album = albumPart(url.lastPathComponent)
            return (.album(artist: url.deletingLastPathComponent().lastPathComponent, album: album.base), album.part)
        case .films:
            let base = isVideo(url) ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
            return (film(fromName: base), filmPart(base))
        }
    }

    /// Titel und Jahr aus „Titel (Jahr)“ – Zusätze danach (z. B. „ - CD1“) fallen weg.
    static func film(fromName name: String) -> MediaName {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let match = trimmed.firstMatch(of: /^(.+?)\s*\((\d{4})\)/),
           let year = Int(match.output.2) {
            return .film(title: String(match.output.1).trimmingCharacters(in: .whitespaces), year: year)
        }
        return .film(title: trimmed, year: nil)
    }

    /// Titel aus einem Dateinamen wie „01 Messages.m4a“, „1-03 Title.m4a“ oder „02 - Title.mp3“.
    static func track(fromFileName fileName: String) -> MediaTrack {
        let base = (fileName as NSString).deletingPathExtension
        if let match = base.firstMatch(of: /^(?:(\d{1,2})-)?(\d{1,3})(?:\s*[-.]\s*|\s+)(.+)$/) {
            return MediaTrack(
                disc: match.output.1.flatMap { Int($0) },
                number: Int(match.output.2),
                title: String(match.output.3).trimmingCharacters(in: .whitespaces),
                fileName: fileName
            )
        }
        return MediaTrack(disc: nil, number: nil, title: base, fileName: fileName)
    }

    /// Reihenfolge eines Albums: CD, Nummer, Dateiname.
    static func sortedTracks(_ tracks: [MediaTrack]) -> [MediaTrack] {
        tracks.sorted { lhs, rhs in
            let left = (lhs.disc ?? 0, lhs.number ?? Int.max)
            let right = (rhs.disc ?? 0, rhs.number ?? Int.max)
            if left != right { return left < right }
            return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
        }
    }

    /// Sprachcode (ISO 639-1, z. B. „de“) aus „de“, „deu“, „ger“, „German“, „Deutsch“, „en-US“ … – sonst `nil`.
    static func languageCode(_ text: String) -> String? {
        let lower = text.lowercased().trimmingCharacters(in: .whitespaces)
        switch lower {
        case "german", "deutsch", "ger", "deu": return "de"
        case "english", "englisch", "eng": return "en"
        case "", "und", "unknown", "mis", "mul", "zxx": return nil
        default: break
        }
        guard lower.count <= 8, let code = Locale(identifier: lower).language.languageCode else { return nil }
        let short = code.identifier(.alpha2) ?? code.identifier
        return short.count == 2 ? short : nil
    }

    /// Sprache eines Untertitels aus dem Dateinamen: „Film (2000).de.srt“, „Film.german.srt“ → „de“.
    static func subtitleLanguage(fileName: String) -> String? {
        let stem = (fileName as NSString).deletingPathExtension
        let suffix = (stem as NSString).pathExtension
        return suffix.isEmpty ? nil : languageCode(suffix)
    }

    /// Eindeutige Sprachcodes in Reihenfolge.
    static func uniqueLanguages(_ codes: [String]) -> [String] {
        var seen = Set<String>()
        return codes.filter { seen.insert($0).inserted }
    }

    /// Jahr aus „1983“, „1983-05-01T07:00:00Z“ o. Ä.
    static func year(from text: String?) -> Int? {
        guard let text, let match = text.firstMatch(of: /(\d{4})/) else { return nil }
        return Int(match.output.1)
    }
}
