import Foundation
import Testing
@testable import MacCortex

@Suite("Mediensammlungen")
struct MediaCollectionTests {
    private func makeStore() throws -> (CollectionStore, TemporaryDirectory) {
        let dir = try TemporaryDirectory()
        return (try CollectionStore(url: dir.url.appending(path: "collections.sqlite")), dir)
    }

    private static let song = MediaCollectionCandidate(
        itemKey: "album|the smiths|meat is murder", trackTitle: "How Soon Is Now?", trackDisc: nil, title: "How Soon Is Now?",
        artist: "The Smiths", album: "Meat Is Murder", year: 1985, artwork: "smiths.jpg"
    )
    private static let album = MediaCollectionCandidate(
        itemKey: "album|black sabbath|paranoid", title: "Paranoid", artist: "Black Sabbath", year: 1970, artwork: "sabbath.jpg"
    )
    private static let film = MediaCollectionCandidate(
        itemKey: "film|die fabelhafte welt der amelie|2001", title: "Die fabelhafte Welt der Amélie", year: 2001, artwork: "amelie.jpg"
    )

    @Test func kindsFollowTheItem() {
        #expect(Self.song.kind == .music && Self.song.isSong)
        #expect(Self.album.kind == .music && !Self.album.isSong)
        #expect(Self.film.kind == .films)
        #expect(Self.song.membershipKey != Self.album.membershipKey)
        #expect(MediaCollectionKind(itemKind: .film) == .films && MediaCollectionKind.music.itemKind == .album)
    }

    @Test func createsAddsAndListsCollections() async throws {
        let (store, _dir) = try makeStore()
        _ = _dir
        let playlist = try await store.createMediaCollection(kind: .music, name: "Autofahren", now: Date(timeIntervalSince1970: 100))
        let films = try await store.createMediaCollection(kind: .films, name: "Noch anschauen", now: Date(timeIntervalSince1970: 50))

        #expect(try await store.addMediaCollectionEntry(Self.song, to: playlist.id, now: Date(timeIntervalSince1970: 200)))
        #expect(try await store.addMediaCollectionEntry(Self.album, to: playlist.id, now: Date(timeIntervalSince1970: 201)))
        // Doppelt: nicht noch einmal.
        #expect(try await !store.addMediaCollectionEntry(Self.song, to: playlist.id))
        try await store.addMediaCollectionEntry(Self.film, to: films.id, now: Date(timeIntervalSince1970: 60))

        let summaries = try await store.mediaCollections()
        #expect(summaries.map(\.collection.name) == ["Autofahren", "Noch anschauen"])
        #expect(summaries[0].entryCount == 2 && summaries[0].songCount == 1)
        #expect(summaries[0].artworks == ["smiths.jpg", "sabbath.jpg"])

        let entries = try await store.mediaCollectionEntries(collectionID: playlist.id)
        #expect(entries.map(\.candidate) == [Self.song, Self.album])

        let memberships = try await store.mediaCollectionMemberships()
        #expect(memberships[Self.song.membershipKey] == [playlist.id])
        #expect(memberships[Self.film.membershipKey] == [films.id])
    }

    @Test func reordersRemovesRenamesAndDeletes() async throws {
        let (store, _dir) = try makeStore()
        _ = _dir
        let playlist = try await store.createMediaCollection(kind: .music, name: "Mix")
        try await store.addMediaCollectionEntry(Self.song, to: playlist.id)
        try await store.addMediaCollectionEntry(Self.album, to: playlist.id)
        var entries = try await store.mediaCollectionEntries(collectionID: playlist.id)

        try await store.reorderMediaCollection(playlist.id, entryIDs: entries.map(\.id).reversed())
        entries = try await store.mediaCollectionEntries(collectionID: playlist.id)
        #expect(entries.map(\.candidate.title) == ["Paranoid", "How Soon Is Now?"])

        // Häkchen im Menü: derselbe Eintrag nimmt ihn wieder heraus.
        try await store.removeMediaCollectionEntries([Self.song], from: playlist.id)
        #expect(try await store.mediaCollectionEntries(collectionID: playlist.id).map(\.candidate) == [Self.album])

        try await store.removeMediaCollectionEntries(ids: entries.map(\.id), from: playlist.id)
        #expect(try await store.mediaCollectionEntries(collectionID: playlist.id).isEmpty)

        try await store.renameMediaCollection(id: playlist.id, to: "Neuer Name")
        #expect(try await store.mediaCollection(id: playlist.id)?.name == "Neuer Name")
        try await store.deleteMediaCollection(id: playlist.id)
        #expect(try await store.mediaCollections().isEmpty)
    }

    private static func song(_ title: String, album: String = "Radio Ethiopia") -> MediaCollectionCandidate {
        MediaCollectionCandidate(
            itemKey: "album|patti smith|\(album.lowercased())", trackTitle: title, title: title,
            artist: "Patti Smith", album: album, year: 1976
        )
    }

    @Test func albumSongsAreAddedInOrderWithoutDuplicates() async throws {
        let (store, _dir) = try makeStore()
        _ = _dir
        let playlist = try await store.createMediaCollection(kind: .music, name: "Mix")
        try await store.addMediaCollectionEntry(Self.song("Pumping (My Heart)"), to: playlist.id)
        let album = ["Ask the Angels", "Ain't It Strange", "Pumping (My Heart)", "Poppies"].map { Self.song($0) }
        // Ein Song ist schon drin – die übrigen drei kommen in Album-Reihenfolge dazu.
        #expect(try await store.addMediaCollectionEntries(album, to: playlist.id) == 3)
        let titles = try await store.mediaCollectionEntries(collectionID: playlist.id).map(\.candidate.title)
        #expect(titles == ["Pumping (My Heart)", "Ask the Angels", "Ain't It Strange", "Poppies"])
        // Alle Songs des Albums wieder heraus (Häkchen-Klick).
        try await store.removeMediaCollectionEntries(album, from: playlist.id)
        #expect(try await store.mediaCollectionEntries(collectionID: playlist.id).isEmpty)
    }

    @Test func olderAlbumEntriesAreExpandedInPlace() async throws {
        let (store, _dir) = try makeStore()
        _ = _dir
        let playlist = try await store.createMediaCollection(kind: .music, name: "Alt")
        try await store.addMediaCollectionEntry(Self.song, to: playlist.id)
        try await store.addMediaCollectionEntry(Self.album, to: playlist.id)
        try await store.addMediaCollectionEntry(Self.song("Poppies"), to: playlist.id)
        let albumEntry = try #require(try await store.mediaCollectionEntries(collectionID: playlist.id).first { !$0.isSong })

        let songs = ["Paranoid", "Iron Man"].map {
            MediaCollectionCandidate(itemKey: Self.album.itemKey, trackTitle: $0, title: $0, artist: "Black Sabbath", album: "Paranoid")
        }
        try await store.expandMediaCollectionEntry(albumEntry.id, into: songs, collectionID: playlist.id)
        let titles = try await store.mediaCollectionEntries(collectionID: playlist.id).map(\.candidate.title)
        #expect(titles == ["How Soon Is Now?", "Paranoid", "Iron Man", "Poppies"])
    }

    @Test func snapshotsCanBeRefreshed() async throws {
        let (store, _dir) = try makeStore()
        _ = _dir
        let playlist = try await store.createMediaCollection(kind: .music, name: "Mix")
        try await store.addMediaCollectionEntry(Self.album, to: playlist.id)
        var entry = try #require(try await store.mediaCollectionEntries(collectionID: playlist.id).first)
        entry.candidate.artwork = "new.jpg"
        try await store.updateMediaCollectionSnapshots([entry])
        #expect(try await store.mediaCollectionEntries(collectionID: playlist.id).first?.candidate.artwork == "new.jpg")
    }

    @Test func schemaVersionIsStored() async throws {
        let (store, _dir) = try makeStore()
        _ = _dir
        #expect(CollectionStore.schemaVersion == 10)
        // Ein zweites Öffnen (wie nach einem Update) legt nichts doppelt an.
        _ = store
        _ = try CollectionStore(url: _dir.url.appending(path: "collections.sqlite"))
    }

    @Test func findsTheSongInTheAlbum() {
        let tracks = [
            MediaTrack(disc: 1, number: 1, title: "Intro", fileName: "1-01.m4a"),
            MediaTrack(disc: 2, number: 1, title: "Intro", fileName: "2-01.m4a"),
            MediaTrack(disc: 1, number: 2, title: "Song", fileName: "1-02.m4a")
        ]
        #expect(MediaCollectionPlayback.track(titled: "Intro", disc: 2, in: tracks)?.fileName == "2-01.m4a")
        #expect(MediaCollectionPlayback.track(titled: "Song", disc: 3, in: tracks)?.fileName == "1-02.m4a")
        #expect(MediaCollectionPlayback.track(titled: "Fehlt", disc: nil, in: tracks) == nil)
    }

    @Test func playbackSkipsEntriesNotInTheLibrary() {
        let entries = [
            MediaCollectionEntry(id: 1, position: 0, candidate: Self.song, addedAt: .now),
            MediaCollectionEntry(id: 2, position: 1, candidate: Self.album, addedAt: .now)
        ]
        let result = MediaCollectionPlayback.urls(for: entries, hits: [:])
        #expect(result.urls.isEmpty && result.skipped == 2)
    }
}

/// „Als Playlist speichern“ unter Musik-Antworten.
@Suite("Mediensammlungen – Playlist aus dem Chat")
struct MusicPlaylistBuilderTests {
    private static func hit(_ key: String, album: String, tracks: [String]) -> MediaHit {
        let location = MediaLocationRecord(
            id: 1, libraryID: 1, libraryName: "Music", language: nil, path: "/m/\(album)", mtime: 0, size: 0,
            title: album, artist: "Patti Smith", year: 1976, genre: nil, format: "ALAC", isLossless: true,
            duration: nil, width: nil, height: nil, subtitles: [],
            // Viele Alben tragen „CD 1“, auch mit nur einer CD.
            tracks: tracks.enumerated().map { MediaTrack(disc: 1, number: $0 + 1, title: $1, fileName: "\($0).m4a") }
        )
        return MediaHit(
            details: MediaItemDetails(id: 1, kind: .album, groupKey: key, artworkFile: "a.jpg", locations: [location]),
            versions: [MediaVersion(parts: [location])],
            summary: MediaProfile.Summary(title: album, artist: "Patti Smith", year: 1976, genre: nil, duration: nil)
        )
    }

    private static let hits = [
        1: hit("album|patti smith|horses", album: "Horses", tracks: ["Gloria", "Redondo Beach", "Birdland"]),
        2: hit("album|patti smith|radio ethiopia", album: "Radio Ethiopia", tracks: ["Ask the Angels", "Poppies"])
    ]

    @Test func songAnswerKeepsOrderAndDiscOfTheAlbum() {
        let songs: [MusicSongMatcher.Song] = [
            .init(number: 2, title: "Poppies"), .init(number: 1, title: "Birdland"),
            .init(number: 2, title: "Poppies"), .init(number: 3, title: "Fehlt")
        ]
        let candidates = MusicPlaylistBuilder.candidates(songs: songs, hits: Self.hits)
        #expect(candidates.map(\.title) == ["Poppies", "Birdland"])
        // Gleicher Schlüssel wie beim Hinzufügen aus Suche oder Vorschau – sonst kämen Songs doppelt.
        #expect(candidates.map(\.trackDisc) == [1, 1])
        #expect(candidates.first?.membershipKey == MediaCollectionCandidate.song(Self.hits[2]!.tracks[1], of: Self.hits[2]!).membershipKey)
    }

    @Test func albumAnswerAddsAllSongsAlbumByAlbum() {
        let candidates = MusicPlaylistBuilder.candidates(albums: [2, 1, 2], hits: Self.hits)
        #expect(candidates.map(\.title) == ["Ask the Angels", "Poppies", "Gloria", "Redondo Beach", "Birdland"])
        let many = Array(repeating: 1, count: 30) + [2]
        #expect(MusicPlaylistBuilder.candidates(albums: many, hits: Self.hits).count == 3)
    }

    @Test func suggestsTheQuestionAsName() {
        #expect(MusicPlaylistBuilder.playlistName(for: "  Welche Songs von The Smiths empfiehlst du mir?  ")
            == "Welche Songs von The Smiths empfiehlst du mir")
        let long = MusicPlaylistBuilder.playlistName(for: "Can you recommend me some of the most underrated Depeche Mode songs from the nineties?")
        #expect(long == "Can you recommend me some of the most underrated Depeche …")
        #expect(long.count <= 62)
    }
}

/// Export als M3U8, CSV und HTML (Vorlage für das PDF).
@Suite("Mediensammlungen – Export")
struct MediaCollectionExportTests {
    private static func albumHit(_ key: String, album: String, tracks: [String]) -> MediaHit {
        let location = MediaLocationRecord(
            id: 1, libraryID: 1, libraryName: "Music", language: nil, path: "/Volumes/nas/Music/Patti Smith/\(album)", mtime: 0,
            size: 0, title: album, artist: "Patti Smith", year: 1976, genre: nil, format: "ALAC", isLossless: true,
            duration: nil, width: nil, height: nil, subtitles: [],
            tracks: tracks.enumerated().map { MediaTrack(disc: 1, number: $0 + 1, title: $1, fileName: "0\($0 + 1) \($1).m4a") }
        )
        return MediaHit(
            details: MediaItemDetails(id: 1, kind: .album, groupKey: key, artworkFile: nil, locations: [location]),
            versions: [MediaVersion(parts: [location])],
            summary: MediaProfile.Summary(title: album, artist: "Patti Smith", year: 1976, genre: nil, duration: nil)
        )
    }

    private static let horses = albumHit("album|patti smith|horses", album: "Horses", tracks: ["Gloria", "Birdland"])

    private static var items: [MediaCollectionExportItem] {
        let gloria = MediaCollectionCandidate.song(horses.tracks[0], of: horses)
        let gone = MediaCollectionCandidate(
            itemKey: "album|x|y", trackTitle: "Weg; \"ganz\" weg", title: "Weg; \"ganz\" weg", artist: "Niemand", album: "Y", year: 1999
        )
        return [MediaCollectionExportItem(candidate: gloria, hit: horses), MediaCollectionExportItem(candidate: gone, hit: nil)]
    }

    @Test func m3uListsFilesAndSkipsMissing() {
        let (text, skipped) = MediaCollectionExport.m3u(name: "Mix", items: Self.items)
        #expect(skipped == 1)
        #expect(text == """
            #EXTM3U
            #PLAYLIST:Mix
            #EXTINF:-1,Patti Smith - Gloria
            /Volumes/nas/Music/Patti Smith/Horses/01 Gloria.m4a

            """)
    }

    @Test func csvQuotesFieldsAndStartsWithBOM() {
        let text = MediaCollectionExport.csv(kind: .music, items: Self.items, separator: ";")
        #expect(text.hasPrefix("\u{FEFF}"))
        let lines = text.dropFirst().components(separatedBy: "\r\n")
        #expect(lines.count == 4 && lines[3].isEmpty)
        #expect(lines[1] == "1;Gloria;Patti Smith;Horses;1976;/Volumes/nas/Music/Patti Smith/Horses/01 Gloria.m4a")
        // Trennzeichen und Anführungszeichen im Feld: eingefasst, Anführungszeichen verdoppelt; ohne Datei.
        #expect(lines[2] == "2;\"Weg; \"\"ganz\"\" weg\";Niemand;Y;1999;")
        #expect(MediaCollectionExport.csvField("a,b", separator: ";") == "a,b")
        #expect(MediaCollectionExport.csvField("a,b", separator: ",") == "\"a,b\"")
    }

    @Test func htmlEscapesTextAndShowsNoPaths() {
        let html = MediaCollectionExport.html(name: "Rock & Roll <3", kind: .music, items: Self.items)
        #expect(html.contains("<h1>Rock &amp; Roll &lt;3</h1>"))
        #expect(html.contains("Gloria"))
        #expect(html.contains("Weg; &quot;ganz&quot; weg") || html.contains("Weg; \"ganz\" weg"))
        #expect(!html.contains("/Volumes/"))
    }
}
