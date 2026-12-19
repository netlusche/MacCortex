import Foundation

/// Art einer Mediensammlung – Musik und Filme werden nie gemischt.
enum MediaCollectionKind: String, Codable, Sendable, CaseIterable {
    /// Musik-Playlist: Songs und ganze Alben.
    case music
    /// Filmsammlung.
    case films

    /// Welche Einträge des Index hineinpassen.
    var itemKind: MediaItemKind { self == .music ? .album : .film }

    init(itemKind: MediaItemKind) {
        self = itemKind == .film ? .films : .music
    }
}

/// Eine Musik-Playlist oder Filmsammlung.
struct MediaCollection: Identifiable, Equatable, Sendable {
    var id: Int64
    var kind: MediaCollectionKind
    var name: String
    var createdAt: Date
    var updatedAt: Date
}

/// Eine Sammlung in der Liste: mit Anzahl und bis zu vier Covern bzw. Postern.
struct MediaCollectionSummary: Identifiable, Equatable, Sendable {
    var collection: MediaCollection
    var entryCount: Int
    /// Songs (nur Playlists); der Rest sind ganze Alben bzw. Filme.
    var songCount: Int
    var artworks: [String]

    var id: Int64 { collection.id }
}

/// Was in eine Sammlung kommt: ein Song, ein ganzes Album oder ein Film. Neben der festen Kennung des Eintrags
/// (`album|künstler|titel`, `film|…`) eine Momentaufnahme für die Anzeige – so erscheint die Liste sofort, und ein
/// Eintrag, den es in der Mediathek nicht mehr gibt, behält seinen Namen.
struct MediaCollectionCandidate: Equatable, Sendable {
    var itemKey: String
    /// Song: Titel und CD; nil = ganzes Album bzw. Film.
    var trackTitle: String?
    var trackDisc: Int?
    var title: String
    var artist: String?
    /// Song: Titel des Albums.
    var album: String?
    var year: Int?
    var artwork: String?

    var kind: MediaCollectionKind { itemKey.hasPrefix("film|") ? .films : .music }
    var isSong: Bool { trackTitle != nil }

    /// Schlüssel für „liegt schon in dieser Sammlung“ (Häkchen im Menü).
    var membershipKey: String { MediaCollectionEntry.membershipKey(itemKey: itemKey, trackTitle: trackTitle, trackDisc: trackDisc) }

    /// Was ein Eintrag des Index in einer Sammlung wird: ein Film – oder bei einem Album alle seine Songs
    /// (Playlists enthalten nur Songs, damit sich jeder einzeln verschieben lässt).
    static func entries(for hit: MediaHit) -> [MediaCollectionCandidate] {
        hit.kind == .film ? [item(hit)] : songs(of: hit)
    }

    /// Alle Songs eines Albums in Album-Reihenfolge (bevorzugte Fassung).
    static func songs(of hit: MediaHit) -> [MediaCollectionCandidate] {
        hit.tracks.map { song($0, of: hit) }
    }

    /// Ganzer Eintrag – bei Filmen. (Ältere Playlists können noch ganze Alben enthalten; sie werden beim Öffnen
    /// in Songs aufgeteilt.)
    static func item(_ hit: MediaHit) -> MediaCollectionCandidate {
        MediaCollectionCandidate(
            itemKey: hit.details.groupKey, title: hit.summary.title, artist: hit.kind == .album ? hit.summary.artist : nil,
            year: hit.summary.year, artwork: hit.details.artworkFile
        )
    }

    /// Ein Song eines Albums.
    static func song(_ track: MediaTrack, of hit: MediaHit) -> MediaCollectionCandidate {
        MediaCollectionCandidate(
            itemKey: hit.details.groupKey, trackTitle: track.title, trackDisc: track.disc, title: track.title,
            artist: hit.summary.artist, album: hit.summary.title, year: hit.summary.year, artwork: hit.details.artworkFile
        )
    }
}

/// Ein Eintrag einer Sammlung.
struct MediaCollectionEntry: Identifiable, Equatable, Sendable {
    var id: Int64
    var position: Int
    var candidate: MediaCollectionCandidate
    var addedAt: Date

    var itemKey: String { candidate.itemKey }
    var isSong: Bool { candidate.isSong }

    static func membershipKey(itemKey: String, trackTitle: String?, trackDisc: Int?) -> String {
        [itemKey, trackTitle ?? "", trackDisc.map(String.init) ?? ""].joined(separator: "\u{1F}")
    }
}

/// Abspielen einer Sammlung – reine Logik, gut testbar.
enum MediaCollectionPlayback {
    /// Der Song im Album: gleicher Titel und gleiche CD, sonst gleicher Titel.
    static func track(titled title: String, disc: Int?, in tracks: [MediaTrack]) -> MediaTrack? {
        tracks.first { $0.title == title && $0.disc == disc } ?? tracks.first { $0.title == title }
    }

    /// Dateien zum Abspielen in der Reihenfolge der Sammlung; Alben mit allen Titeln.
    /// - Parameter hits: Einträge des Index je Kennung (fehlt einer, wird er übersprungen).
    /// - Returns: Dateien und wie viele Einträge übersprungen wurden (nicht mehr da oder nicht erreichbar).
    static func urls(for entries: [MediaCollectionEntry], hits: [String: MediaHit]) -> (urls: [URL], skipped: Int) {
        var urls: [URL] = []
        var skipped = 0
        for entry in entries {
            guard let hit = hits[entry.itemKey], let version = hit.playableVersion else { skipped += 1; continue }
            if let title = entry.candidate.trackTitle {
                guard let track = track(titled: title, disc: entry.candidate.trackDisc, in: version.tracks),
                      let url = version.url(of: track) else { skipped += 1; continue }
                urls.append(url)
            } else {
                urls += version.playableURLs
            }
        }
        return (urls, skipped)
    }
}
