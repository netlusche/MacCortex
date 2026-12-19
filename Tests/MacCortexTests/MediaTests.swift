import AVFoundation
import Foundation
import Testing
@testable import MacCortex

/// Deterministischer Embedder ohne Ollama; zählt die eingebetteten Texte.
private actor MediaEmbedder: TextEmbedder {
    nonisolated let modelName = "fake-embed"
    private(set) var embeddedTexts: [String] = []

    func embed(_ texts: [String]) async throws -> [[Float]] {
        embeddedTexts += texts
        return texts.map { text in (0..<4).map { Float(text.count + $0) } }
    }
}

/// Tags aus einer Tabelle (Albumordner → Angaben) statt aus echten Dateien; zählt die Zugriffe.
private actor FakeTagReader: MediaTagReading {
    private(set) var audioReads = 0
    private(set) var videoReads = 0

    func audioTags(of url: URL) async -> AudioTags {
        audioReads += 1
        let folder = url.deletingLastPathComponent().lastPathComponent
        let lossless = url.path.contains("Lossless")
        return AudioTags(
            artist: "Artist of \(folder)", album: folder, year: 1983, genre: "Synthpop/New Wave",
            format: lossless ? "ALAC" : "AAC", isLossless: lossless
        )
    }

    func videoInfo(of url: URL) async -> VideoInfo {
        videoReads += 1
        // „Multi“ im Namen: Datei mit deutscher und englischer Tonspur; „.avi“ verrät nichts.
        let audio = url.lastPathComponent.contains("Multi") ? ["de", "en"] : (url.pathExtension == "mp4" ? ["en"] : [])
        return VideoInfo(duration: 3_600, width: 1920, height: 1080, audioLanguages: audio)
    }
}

@Suite("Mediatheken")
struct MediaTests {
    private struct Fixture {
        let dir: TemporaryDirectory
        let store: IndexStore
        let reader = FakeTagReader()
        let embedder = MediaEmbedder()
        var preference = FilmVersionPreference.original

        init() throws {
            dir = try TemporaryDirectory()
            store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        }

        var indexer: MediaIndexer {
            var indexer = MediaIndexer(store: store, gate: PauseGate())
            indexer.scanner = MediaScanner(tagReader: reader)
            indexer.preference = preference
            return indexer
        }

        /// Legt `root/Künstler/Album/Datei` an (Inhalt egal – die Tags kommen vom Fake).
        @discardableResult
        func touch(_ path: String) throws -> URL {
            try dir.write("x", to: path)
        }

        func library(_ name: String, kind: MediaLibraryKind, language: String? = nil) async throws -> MediaLibrary {
            let root = dir.url.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            return try await store.addMediaLibrary(name: name, kind: kind, rootPath: root.path, language: language)
        }

        @discardableResult
        func sync(_ library: MediaLibrary) async throws -> MediaSyncSummary {
            try await indexer.sync(library, embedder: embedder) { _ in }
        }

        func profileText(itemPath: String) async throws -> String {
            try await store.chunks(forPath: itemPath).map(\.text).joined(separator: "\n")
        }
    }

    // MARK: Namen

    @Test func parsesFilmNames() {
        #expect(MediaNaming.film(fromName: "Blade Runner (1982)") == .film(title: "Blade Runner", year: 1982))
        #expect(MediaNaming.film(fromName: "Alien (1979) - CD1") == .film(title: "Alien", year: 1979))
        #expect(MediaNaming.film(fromName: "Ohne Jahr") == .film(title: "Ohne Jahr", year: nil))
    }

    @Test func parsesTrackFileNames() {
        #expect(MediaNaming.track(fromFileName: "01 Messages.m4a") == MediaTrack(disc: nil, number: 1, title: "Messages", fileName: "01 Messages.m4a"))
        #expect(MediaNaming.track(fromFileName: "2-03 Space Age Love Song.m4a").disc == 2)
        #expect(MediaNaming.track(fromFileName: "2-03 Space Age Love Song.m4a").number == 3)
        #expect(MediaNaming.track(fromFileName: "04 - Wishing.mp3").title == "Wishing")
        #expect(MediaNaming.track(fromFileName: "Intro.mp3").number == nil)
    }

    @Test func groupKeysIgnoreSpellingDifferences() {
        #expect(MediaName.album(artist: "AC/DC", album: "Back in Black").groupKey
            == MediaName.album(artist: "AC_DC", album: "Back In Black").groupKey)
        #expect(MediaName.album(artist: "Motörhead", album: "Ace of Spades").groupKey
            == MediaName.album(artist: "Motorhead", album: "Ace of Spades").groupKey)
        #expect(MediaName.film(title: "Alien", year: 1979).groupKey != MediaName.film(title: "Alien", year: 1986).groupKey)
    }

    // MARK: Scanner

    @Test func listsAlbumsAndReadsOneTrackPerAlbum() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let library = try await fixture.library("Music", kind: .music)
        try fixture.touch("Music/A Flock of Seagulls/Listen/01 Messages.m4a")
        try fixture.touch("Music/A Flock of Seagulls/Listen/02 Wishing.m4a")
        try fixture.touch("Music/A Flock of Seagulls/Listen/._01 Messages.m4a")
        try fixture.touch("Music/Box/Set/CD2/2-01 Later.m4a")
        try fixture.touch("Music/Box/Set/CD1/1-01 Early.m4a")
        try fixture.touch("Music/Empty/Album/notes.txt")

        let scanner = MediaScanner(tagReader: fixture.reader)
        let listing = try scanner.list(library)
        #expect(listing.candidates.count == 3)

        let listen = try #require(listing.candidates.first { $0.path.hasSuffix("Listen") })
        let scan = try #require(try await scanner.read(listen))
        #expect(scan.tracks.map(\.title) == ["Messages", "Wishing"])
        #expect(scan.title == "Listen")
        #expect(scan.genre == "Synthpop/New Wave")
        #expect(await fixture.reader.audioReads == 1)

        let box = try #require(listing.candidates.first { $0.path.hasSuffix("Set") })
        let boxScan = try #require(try await scanner.read(box))
        #expect(boxScan.tracks.map(\.title) == ["Early", "Later"])
        #expect(boxScan.tracks.map(\.fileName) == ["CD1/1-01 Early.m4a", "CD2/2-01 Later.m4a"])

        let empty = try #require(listing.candidates.first { $0.path.hasSuffix("Album") })
        #expect(try await scanner.read(empty) == nil)
    }

    @Test func listsFilmsWithSubtitlesAndParts() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let library = try await fixture.library("movies", kind: .films)
        try fixture.touch("movies/Blade Runner (1982).mp4")
        try fixture.touch("movies/Blade Runner (1982).de.srt")
        try fixture.touch("movies/Blade Runner 2049 (2017).mkv")
        try fixture.touch("movies/Das Boot (1981)/Das Boot (1981) - CD2.avi")
        try fixture.touch("movies/Das Boot (1981)/Das Boot (1981) - CD1.avi")
        try fixture.touch("movies/readme.txt")

        let scanner = MediaScanner(tagReader: fixture.reader)
        let listing = try scanner.list(library)
        #expect(listing.candidates.count == 3)

        let blade = try #require(listing.candidates.first { $0.name == .film(title: "Blade Runner", year: 1982) })
        #expect(blade.subtitles == ["Blade Runner (1982).de.srt"])

        let boot = try #require(listing.candidates.first { $0.isDirectory })
        let scan = try #require(try await scanner.read(boot))
        #expect(scan.tracks.map(\.fileName) == ["Das Boot (1981) - CD1.avi", "Das Boot (1981) - CD2.avi"])
        #expect(scan.duration == 7_200)
        #expect(scan.format == "AVI")
    }

    @Test func unmountedVolumePathIsUnavailable() {
        #expect(!MediaScanner.isAvailable(URL(fileURLWithPath: "/Volumes/MacCortex-gibt-es-nicht-\(UUID().uuidString)")))
        #expect(MediaScanner.isAvailable(FileManager.default.temporaryDirectory))
    }

    // MARK: Abgleich

    @Test func syncCreatesSearchableProfilesCountedSeparately() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let library = try await fixture.library("Music", kind: .music)
        try fixture.touch("Music/A Flock of Seagulls/Listen/01 Messages.m4a")
        try fixture.touch("Music/A Flock of Seagulls/Listen/02 Wishing.m4a")
        try fixture.touch("Music/Joy Division/Closer/01 Atrocity Exhibition.m4a")

        let summary = try await fixture.sync(library)
        #expect(summary.added == 2)
        #expect(summary.embedded == 2)

        let path = library.rootPath + "/A Flock of Seagulls/Listen"
        let text = try await fixture.profileText(itemPath: path)
        #expect(text.contains("Listen"))
        #expect(text.contains("Synthpop/New Wave"))
        #expect(text.contains("1983"))
        #expect(text.contains("Messages") && text.contains("Wishing"))

        let stats = try await fixture.store.stats()
        #expect(stats.totalFiles == 0)
        #expect(stats.chunkCount == 0)
        #expect(stats.mediaProfileCount == 2)
        #expect(stats.hasEmbeddings)
        #expect(try await fixture.store.allFiles().isEmpty)
        #expect(try await fixture.store.meta(.embeddingModel) == "fake-embed")
    }

    /// Die wichtigste Abgrenzung: Der Dokument-Abgleich darf Steckbriefe nie löschen – auch nicht,
    /// wenn ein Dokumentordner die Mediathek enthält.
    @Test func documentSyncNeverDeletesMediaProfiles() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let library = try await fixture.library("Music", kind: .music)
        try fixture.touch("Music/Joy Division/Closer/01 Atrocity Exhibition.m4a")
        try fixture.touch("Dokumente/Notiz.txt")
        try await fixture.sync(library)

        let pipeline = IndexingPipeline(store: fixture.store, gate: PauseGate())
        for root in [fixture.dir.url.appending(path: "Dokumente"), fixture.dir.url] {
            let configuration = ScanConfiguration(roots: [root], excludedFolderNames: [], maxFileSize: 1_000_000)
            let result = try await pipeline.run(configuration: configuration, embedder: fixture.embedder) { _ in }
            #expect(result.deleted == 0)
        }
        // Und ohne jeden Dokumentordner (alle entfernt).
        let empty = ScanConfiguration(roots: [], excludedFolderNames: [], maxFileSize: 1_000_000)
        _ = try await pipeline.run(configuration: empty, embedder: fixture.embedder) { _ in }

        let stats = try await fixture.store.stats()
        #expect(stats.mediaProfileCount == 1)
        #expect(try await fixture.store.mediaItemCount() == 1)
        #expect(!(try await fixture.profileText(itemPath: library.rootPath + "/Joy Division/Closer")).isEmpty)
    }

    @Test func unchangedAlbumsAreNotReadAgain() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let library = try await fixture.library("Music", kind: .music)
        try fixture.touch("Music/Joy Division/Closer/01 Atrocity Exhibition.m4a")
        try fixture.touch("Music/Joy Division/Unknown Pleasures/01 Disorder.m4a")
        try await fixture.sync(library)
        let reads = await fixture.reader.audioReads
        let embedded = await fixture.embedder.embeddedTexts.count

        let summary = try await fixture.sync(library)
        #expect(summary.unchanged == 2)
        #expect(summary.added + summary.updated + summary.embedded == 0)
        #expect(await fixture.reader.audioReads == reads)
        #expect(await fixture.embedder.embeddedTexts.count == embedded)
    }

    @Test func mergesLocationsAndPrefersLossless() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let music = try await fixture.library("Music", kind: .music)
        let lossless = try await fixture.library("Music_Lossless", kind: .music)
        try fixture.touch("Music/Joy Division/Closer/01 Atrocity Exhibition.m4a")
        try fixture.touch("Music_Lossless/Joy Division/Closer/01 Atrocity Exhibition.m4a")

        try await fixture.sync(music)
        try await fixture.sync(lossless)

        #expect(try await fixture.store.mediaItemCount() == 1)
        let losslessPath = lossless.rootPath + "/Joy Division/Closer"
        let text = try await fixture.profileText(itemPath: losslessPath)
        #expect(text.contains("Music_Lossless (ALAC) · Music (AAC)"))
        #expect(try await fixture.store.chunks(forPath: music.rootPath + "/Joy Division/Closer").isEmpty)
        #expect(try await fixture.store.stats().mediaProfileCount == 1)

        // Mediathek entfernt: Eintrag bleibt, Steckbrief wandert zum verbliebenen Fundort.
        try await fixture.indexer.removeLibrary(lossless, embedder: fixture.embedder)
        #expect(try await fixture.store.mediaItemCount() == 1)
        let remaining = try await fixture.profileText(itemPath: music.rootPath + "/Joy Division/Closer")
        #expect(remaining.contains("Music (AAC)") && !remaining.contains("Lossless"))
    }

    @Test func prefersFilmVersionInChosenLanguage() async throws {
        var fixture = try Fixture()
        defer { fixture.dir.remove() }
        fixture.preference = .german
        let english = try await fixture.library("movies", kind: .films, language: "en")
        let german = try await fixture.library("movies_german", kind: .films, language: "de")
        try fixture.touch("movies/Alien (1979).mp4")
        try fixture.touch("movies_german/Alien (1979).m4v")
        try await fixture.sync(english)
        try await fixture.sync(german)

        #expect(try await fixture.store.mediaItemCount() == 1)
        // Bevorzugt (Pfad des Steckbriefs) ist die deutsche Fassung; im Text stehen die Fassungen fest
        // in der Reihenfolge der Mediatheken – eine andere Einstellung braucht kein neues Einbetten.
        let text = try await fixture.profileText(itemPath: german.rootPath + "/Alien (1979).m4v")
        #expect(text.contains("Film · Alien · 1979"))
        #expect(text.contains("1 h 0 min"))
        let englishIndex = try #require(text.range(of: "movies ("))
        let germanIndex = try #require(text.range(of: "movies_german"))
        #expect(englishIndex.lowerBound < germanIndex.lowerBound)
    }

    @Test func unavailableLibraryDeletesNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let library = try await fixture.library("Music", kind: .music)
        try fixture.touch("Music/Joy Division/Closer/01 Atrocity Exhibition.m4a")
        try await fixture.sync(library)

        // Ordner leer (z. B. Einhängepunkt ohne Laufwerk) …
        let root = URL(fileURLWithPath: library.rootPath)
        let moved = fixture.dir.url.appending(path: "Weg")
        try FileManager.default.moveItem(at: root, to: moved)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        await #expect(throws: MediaSyncError.libraryUnavailable("Music")) { try await fixture.sync(library) }

        // … oder gar nicht da.
        try FileManager.default.removeItem(at: root)
        await #expect(throws: MediaSyncError.libraryUnavailable("Music")) { try await fixture.sync(library) }

        #expect(try await fixture.store.mediaItemCount() == 1)
        #expect(try await fixture.store.stats().mediaProfileCount == 1)
    }

    @Test func removedAlbumDisappearsWithProfile() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let library = try await fixture.library("Music", kind: .music)
        try fixture.touch("Music/Joy Division/Closer/01 Atrocity Exhibition.m4a")
        try fixture.touch("Music/Joy Division/Unknown Pleasures/01 Disorder.m4a")
        try await fixture.sync(library)

        try FileManager.default.removeItem(at: URL(fileURLWithPath: library.rootPath + "/Joy Division/Closer"))
        let summary = try await fixture.sync(library)
        #expect(summary.removed == 1)
        #expect(try await fixture.store.mediaItemCount() == 1)
        #expect(try await fixture.store.stats().mediaProfileCount == 1)
        #expect(try await fixture.store.chunks(forPath: library.rootPath + "/Joy Division/Closer").isEmpty)
    }

    @Test func profilesComeBackAfterIndexResetWithoutReadingFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let library = try await fixture.library("Music", kind: .music)
        try fixture.touch("Music/Joy Division/Closer/01 Atrocity Exhibition.m4a")
        try await fixture.sync(library)
        let reads = await fixture.reader.audioReads

        try await fixture.store.reset()
        #expect(try await fixture.store.stats().mediaProfileCount == 0)
        #expect(try await fixture.store.mediaItemCount() == 1)

        let rebuilt = try await fixture.indexer.rebuildProfiles(embedder: fixture.embedder)
        #expect(rebuilt == 1)
        #expect(try await fixture.store.stats().mediaProfileCount == 1)
        #expect(await fixture.reader.audioReads == reads)
    }

    @Test func longTrackListsAreSplitIntoChunks() {
        let tracks = (1...120).map { (index: Int) in
            MediaTrack(disc: nil, number: index, title: "A fairly long song title number \(index)", fileName: "\(index).m4a")
        }
        let location = MediaLocationRecord(
            id: 1, libraryID: 1, libraryName: "Music", language: nil, path: "/x", mtime: 0, size: 0,
            title: "Box Set", artist: "Band", year: 1990, genre: "Rock", format: "AAC", isLossless: false,
            duration: nil, width: nil, height: nil, subtitles: [], tracks: tracks
        )
        let chunks = MediaProfile.chunks(kind: .album, locations: [location])
        #expect(chunks.count > 1)
        #expect(chunks.allSatisfy { $0.text.count <= MediaProfile.maxChunkLength })
        #expect(chunks.allSatisfy { $0.text.hasPrefix("Album · Band · Box Set") })
        let all = chunks.map(\.text).joined()
        #expect(all.contains("tracks: 1. A fairly long song title number 1 ·"))
        #expect(all.contains("120. A fairly long song title number 120"))
    }

    // MARK: Verwaltung (Schritt 1b)

    @Test func guessesKindAndLanguageFromFolderName() {
        #expect(MediaController.guessedKind(forFolderName: "movies_german") == .films)
        #expect(MediaController.guessedKind(forFolderName: "Filme") == .films)
        #expect(MediaController.guessedKind(forFolderName: "Music_Lossless") == .music)
        #expect(MediaController.guessedLanguage(forFolderName: "movies_german") == "de")
        #expect(MediaController.guessedLanguage(forFolderName: "Filme Deutsch") == "de")
        #expect(MediaController.guessedLanguage(forFolderName: "movies") == nil)
    }

    @Test func rejectsOverlappingLibraries() {
        let music = MediaLibrary(id: 1, name: "Music", kind: .music, rootPath: "/Volumes/datenwolke/Music")
        #expect(MediaController.overlappingLibrary("/Volumes/datenwolke/Music", in: [music]) == music)
        #expect(MediaController.overlappingLibrary("/Volumes/datenwolke/Music/Joy Division", in: [music]) == music)
        #expect(MediaController.overlappingLibrary("/Volumes/datenwolke", in: [music]) == music)
        #expect(MediaController.overlappingLibrary("/Volumes/datenwolke/Music_Lossless", in: [music]) == nil)
    }

    @Test func syncsOnStartOnlyWhenStale() {
        let now = Date()
        #expect(MediaController.isStale(nil, now: now))
        #expect(MediaController.isStale(now.addingTimeInterval(-13 * 3600), now: now))
        #expect(!MediaController.isStale(now.addingTimeInterval(-2 * 3600), now: now))
    }

    /// Sprachwechsel: Alle Steckbriefe werden als veraltet markiert und ohne Lesen der Laufwerke neu gebaut.
    @Test func languageChangeRebuildsAllProfilesWithoutReading() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let library = try await fixture.library("Music", kind: .music)
        try fixture.touch("Music/Joy Division/Closer/01 Atrocity Exhibition.m4a")
        try fixture.touch("Music/Joy Division/Unknown Pleasures/01 Disorder.m4a")
        try await fixture.sync(library)
        let reads = await fixture.reader.audioReads
        #expect(try await fixture.store.mediaItemsNeedingProfile().isEmpty)

        try await fixture.store.markAllMediaItemsNeedProfile()
        #expect(try await fixture.store.mediaItemsNeedingProfile().count == 2)
        // Gleicher Text → keine neuen Embeddings, aber der Vermerk ist erledigt.
        #expect(try await fixture.indexer.rebuildProfiles(embedder: fixture.embedder) == 0)
        #expect(try await fixture.store.mediaItemsNeedingProfile().isEmpty)
        #expect(await fixture.reader.audioReads == reads)
    }

    @Test func indexResetForgetsProfileLanguage() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        try await fixture.store.setMeta(.mediaProfileLanguage, "de")
        try await fixture.store.reset()
        #expect(try await fixture.store.meta(.mediaProfileLanguage) == nil)
    }

    @Test func countsLocationsPerLibrary() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let music = try await fixture.library("Music", kind: .music)
        let films = try await fixture.library("movies", kind: .films)
        try fixture.touch("Music/Joy Division/Closer/01 Atrocity Exhibition.m4a")
        try fixture.touch("Music/Joy Division/Unknown Pleasures/01 Disorder.m4a")
        try fixture.touch("movies/Alien (1979).mp4")
        try await fixture.sync(music)
        try await fixture.sync(films)
        #expect(try await fixture.store.mediaLocationCounts() == [music.id: 2, films.id: 1])
    }

    // MARK: Suche, Sprachen, Abspielen (Schritt 1c)

    @Test func parsesLanguageCodes() {
        #expect(MediaNaming.languageCode("deu") == "de")
        #expect(MediaNaming.languageCode("ger") == "de")
        #expect(MediaNaming.languageCode("German") == "de")
        #expect(MediaNaming.languageCode("en-US") == "en")
        #expect(MediaNaming.languageCode("eng") == "en")
        #expect(MediaNaming.languageCode("und") == nil)
        #expect(MediaNaming.subtitleLanguage(fileName: "Alien (1979).de.srt") == "de")
        #expect(MediaNaming.subtitleLanguage(fileName: "Alien (1979).german.srt") == "de")
        #expect(MediaNaming.subtitleLanguage(fileName: "Alien (1979).srt") == nil)
    }

    /// Sprache je Datei; die Sprache der Mediathek gilt nur für Dateien, die nichts verraten (avi).
    @Test func filmLanguagesComeFromFilesWithLibraryFallback() async throws {
        var fixture = try Fixture()
        defer { fixture.dir.remove() }
        fixture.preference = .english
        let mixed = try await fixture.library("movies", kind: .films)
        let german = try await fixture.library("movies_german", kind: .films, language: "de")
        try fixture.touch("movies/Control (2007).avi")
        try fixture.touch("movies/Control (2007).en.srt")
        try fixture.touch("movies_german/Control (2007).avi")
        try fixture.touch("movies/Multi (2010).mp4")
        try await fixture.sync(mixed)
        try await fixture.sync(german)

        let ids = try await fixture.store.mediaItemIDs(
            paths: [german.rootPath + "/Control (2007).avi", mixed.rootPath + "/Control (2007).avi"]
        )
        let controlID = try #require(ids.values.first)
        let control = try #require(try await fixture.store.mediaItemDetails(id: controlID))
        let english = try #require(control.locations.first { $0.libraryID == mixed.id })
        let deutsch = try #require(control.locations.first { $0.libraryID == german.id })
        #expect(english.effectiveAudioLanguages.isEmpty)
        #expect(english.subtitleLanguages == ["en"])
        #expect(deutsch.effectiveAudioLanguages == ["de"])

        // Englisch bevorzugt: die avi ohne Angaben (unbekannt) vor der deutschen.
        let ordered = MediaProfile.ordered(control.locations, kind: .film, preference: .english)
        #expect(ordered.first?.libraryID == mixed.id)
        let germanFirst = MediaProfile.ordered(control.locations, kind: .film, preference: .german)
        #expect(germanFirst.first?.libraryID == german.id)

        let multi = try await fixture.profileText(itemPath: mixed.rootPath + "/Multi (2010).mp4")
        #expect(multi.contains("Audio: German, English") || multi.contains("Audio: Deutsch, Englisch"))
    }

    /// Ein höherer Stand des Scanners liest bekannte Fundorte neu – auch ohne Änderung im Ordner.
    @Test func olderScanVersionIsReadAgain() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let library = try await fixture.library("movies", kind: .films)
        try fixture.touch("movies/Alien (1979).mp4")
        try await fixture.sync(library)
        let reads = await fixture.reader.videoReads

        let stored = try await fixture.store.mediaLocations(libraryID: library.id)
        #expect(stored.values.allSatisfy { $0.scanVersion == MediaScanner.scanVersion(for: .films) })
        let scan = MediaLocationScan(candidate: MediaCandidate(
            path: library.rootPath + "/Alien (1979).mp4", isDirectory: false, name: .film(title: "Alien", year: 1979),
            mtime: try #require(stored.values.first).signature.split(separator: "|").first.flatMap { Double($0) } ?? 0,
            size: 2
        ), title: "Alien", year: 1979)
        _ = try await fixture.store.saveMediaLocation(scan, libraryID: library.id, scanVersion: 1)

        let summary = try await fixture.sync(library)
        #expect(summary.updated == 1)
        #expect(await fixture.reader.videoReads == reads + 1)
    }

    @Test func titleMatchesPreferTitleThenArtistThenTrack() {
        let candidates = [
            MediaTitleCandidate(itemID: 1, title: "Violator", artist: "Depeche Mode", year: 1990),
            MediaTitleCandidate(itemID: 2, title: "Speak & Spell", artist: "Depeche Mode", year: 1981),
            MediaTitleCandidate(itemID: 3, title: "The Singles 86-98", artist: "Depeche Mode", year: 1998,
                                trackTitle: "Enjoy The Silence"),
            MediaTitleCandidate(itemID: 1, title: "Violator", artist: "Depeche Mode", year: 1990,
                                trackTitle: "Enjoy The Silence (Remastered)")
        ]
        #expect(MediaTitleMatch.matches(query: "violator", candidates: candidates).map(\.itemID) == [1])
        #expect(MediaTitleMatch.matches(query: "Depeche Mode", candidates: candidates).map(\.itemID) == [2, 1])
        #expect(MediaTitleMatch.matches(query: "depeche mode violator", candidates: candidates).map(\.itemID) == [1])
        let tracks = MediaTitleMatch.matches(query: "Enjoy the Silence", candidates: candidates)
        #expect(tracks.map(\.itemID) == [3, 1])
        #expect(MediaTitleMatch.matches(query: "Silence", candidates: candidates).isEmpty)
    }

    /// Liedtitel zählen als Titel-Treffer nur genau oder mit Zusatz in Klammern bzw. nach „ - “.
    @Test func trackTitleMatchesOnlyWithSuffix() {
        #expect(MediaTitleMatch.isSameTitle("Crusader", "crusader"))
        #expect(MediaTitleMatch.isSameTitle("Crusader (Orchestrated Version)", "crusader"))
        #expect(MediaTitleMatch.isSameTitle("Crusader - Live", "crusader"))
        #expect(MediaTitleMatch.isSameTitle("Milk It [LP Version]", "milk it"))
        #expect(!MediaTitleMatch.isSameTitle("Milk And Honey", "milk"))
        #expect(!MediaTitleMatch.isSameTitle("Alien Afternoon", "alien"))
        #expect(!MediaTitleMatch.isSameTitle("Milk It [LP Version]", "milk"))
    }

    @Test func languageWordNeedsMatchingVersion() {
        func location(_ library: String, language: String?, audio: [String] = []) -> MediaLocationRecord {
            MediaLocationRecord(
                id: 1, libraryID: 1, libraryName: library, language: language, path: "/x/\(library)/A (1979).mp4",
                mtime: 0, size: 0, title: "A", isLossless: false, subtitles: [], audioLanguages: audio, tracks: []
            )
        }
        let original = [location("movies", language: MediaLibrary.originalVersion)]
        let german = [location("movies_german", language: "de")]
        let multi = [location("movies", language: nil, audio: ["de", "en"])]
        #expect(!MediaTitleMatch.hasVersion(original, in: .german))
        #expect(MediaTitleMatch.hasVersion(original, in: .original))
        #expect(MediaTitleMatch.hasVersion(german, in: .german))
        #expect(!MediaTitleMatch.hasVersion(german, in: .english))
        #expect(MediaTitleMatch.hasVersion(multi, in: .english))
    }

    @Test func matchedTrackOnlyWhenTitleAndArtistDoNotMatch() {
        let summary = MediaProfile.Summary(title: "Violator", artist: "Depeche Mode")
        let tracks = [
            MediaTrack(disc: nil, number: 1, title: "World In My Eyes", fileName: "01 World In My Eyes.m4a"),
            MediaTrack(disc: nil, number: 6, title: "Enjoy The Silence", fileName: "06 Enjoy The Silence.m4a")
        ]
        #expect(MediaTitleMatch.matchedTrack(query: "enjoy silence", summary: summary, tracks: tracks)?.number == 6)
        #expect(MediaTitleMatch.matchedTrack(query: "Violator", summary: summary, tracks: tracks) == nil)
        // Lied mit genau dem Namen der Suche – auch auf dem gleichnamigen Album.
        let thunder = MediaProfile.Summary(title: "Heavy Metal Thunder", artist: "Saxon")
        let thunderTracks = [
            MediaTrack(disc: 1, number: 1, title: "Heavy Metal Thunder", fileName: "01 Heavy Metal Thunder.m4a"),
            MediaTrack(disc: 1, number: 2, title: "Strong Arm Of The Law", fileName: "02 Strong Arm Of The Law.m4a"),
            MediaTrack(disc: 1, number: 3, title: "Heavy Metal Thunder", fileName: "03 Heavy Metal Thunder.m4a")
        ]
        #expect(MediaTitleMatch.matchedTrack(query: "heavy metal thunder", summary: thunder, tracks: thunderTracks)?.number == 1)
        #expect(MediaTitleMatch.matchedTrack(query: "Saxon", summary: thunder, tracks: thunderTracks) == nil)
        #expect(MediaTitleMatch.matchedTrack(query: "Depeche", summary: summary, tracks: tracks) == nil)
    }

    /// Filtertypen „Filme“/„Musik“ und Ordnerfilter über alle Fassungen (auch der nicht bevorzugten).
    @Test func searchFilterSelectsMediaByKindAndAnyLocationFolder() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let music = try await fixture.library("Music", kind: .music)
        let lossless = try await fixture.library("Music_Lossless", kind: .music)
        let films = try await fixture.library("movies", kind: .films)
        try fixture.touch("Music/Joy Division/Closer/01 Atrocity Exhibition.m4a")
        try fixture.touch("Music/Depeche Mode/Violator/01 World In My Eyes.m4a")
        try fixture.touch("Music_Lossless/Joy Division/Closer/01 Atrocity Exhibition.m4a")
        try fixture.touch("movies/Alien (1979).mp4")
        for library in [music, lossless, films] { try await fixture.sync(library) }

        let store = fixture.store
        #expect(try await store.chunkIDs(matching: ResolvedSearchFilter(mediaKinds: ["film"])).count == 1)
        #expect(try await store.chunkIDs(matching: ResolvedSearchFilter(mediaKinds: ["album"])).count == 2)
        #expect(try await store.chunkIDs(matching: ResolvedSearchFilter(extensions: ["pdf"])).isEmpty)
        // „Closer“ liegt bevorzugt in Music_Lossless, ist aber auch in Music – beide passen zum Ordner Music.
        #expect(try await store.chunkIDs(matching: ResolvedSearchFilter(folders: [music.rootPath])).count == 2)
        #expect(try await store.chunkIDs(matching: ResolvedSearchFilter(folders: [lossless.rootPath])).count == 1)
        // Künstlerordner und Albumordner selbst.
        #expect(try await store.chunkIDs(matching: ResolvedSearchFilter(folders: [music.rootPath + "/Depeche Mode"])).count == 1)
        #expect(try await store.chunkIDs(matching: ResolvedSearchFilter(folders: [music.rootPath + "/Joy Division/Closer"])).count == 1)

        let counts = try await store.fileCountsByKindGroup()
        #expect(counts[.films] == 1)
        #expect(counts[.music] == 2)
    }

    /// Zeitraum: Datum der ältesten Fassung („in die Sammlung gekommen“).
    @Test func profileDateIsOldestLocation() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let music = try await fixture.library("Music", kind: .music)
        let lossless = try await fixture.library("Music_Lossless", kind: .music)
        try fixture.touch("Music/Joy Division/Closer/01 Atrocity Exhibition.m4a")
        try fixture.touch("Music_Lossless/Joy Division/Closer/01 Atrocity Exhibition.m4a")
        let old = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: music.rootPath + "/Joy Division/Closer")
        try await fixture.sync(music)
        try await fixture.sync(lossless)

        let dates = try await fixture.store.modificationDates(paths: [lossless.rootPath + "/Joy Division/Closer"])
        #expect(dates.values.first.map { abs($0 - old.timeIntervalSince1970) < 1 } == true)
    }

    /// Andere „Bevorzugte Filmfassung“: Steckbrief wandert, ohne neues Einbetten.
    @Test func changingFilmPreferenceMovesProfileWithoutEmbedding() async throws {
        var fixture = try Fixture()
        defer { fixture.dir.remove() }
        fixture.preference = .original
        let english = try await fixture.library("movies", kind: .films, language: "en")
        let german = try await fixture.library("movies_german", kind: .films, language: "de")
        try fixture.touch("movies/Alien (1979).avi")
        try fixture.touch("movies_german/Alien (1979).avi")
        try await fixture.sync(english)
        try await fixture.sync(german)
        #expect(!(try await fixture.profileText(itemPath: english.rootPath + "/Alien (1979).avi")).isEmpty)
        let embedded = await fixture.embedder.embeddedTexts.count

        fixture.preference = .german
        try await fixture.store.markAllMediaItemsNeedProfile(kind: .film)
        #expect(try await fixture.indexer.rebuildProfiles(embedder: fixture.embedder) == 0)
        #expect(await fixture.embedder.embeddedTexts.count == embedded)
        #expect(!(try await fixture.profileText(itemPath: german.rootPath + "/Alien (1979).avi")).isEmpty)
        #expect(try await fixture.profileText(itemPath: english.rootPath + "/Alien (1979).avi").isEmpty)
    }

    @Test func mediaHitOrdersVersionsAndKnowsPlayableFiles() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let music = try await fixture.library("Music", kind: .music)
        try fixture.touch("Music/Box/Set/CD1/1-01 Early.m4a")
        try fixture.touch("Music/Box/Set/CD2/2-01 Later.m4a")
        try await fixture.sync(music)
        let path = music.rootPath + "/Box/Set"
        let itemID = try #require(try await fixture.store.mediaItemIDs(paths: [path])[path])
        let hit = try #require(try await SearchService.mediaHit(itemID: itemID, store: fixture.store, preference: .original, query: "later"))
        #expect(hit.matchedTrack?.title == "Later")
        #expect(hit.playableVersion?.playableURLs.map(\.lastPathComponent) == ["1-01 Early.m4a", "2-01 Later.m4a"])
        #expect(hit.playableVersion?.playableURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) } == true)

        try FileManager.default.removeItem(atPath: music.rootPath)
        let offline = try #require(try await SearchService.mediaHit(itemID: itemID, store: fixture.store, preference: .original, query: nil))
        #expect(offline.playableVersion == nil)
    }

    @Test func mediaSourceInfosKnowAlbumsAndFilmsButNotDocuments() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let music = try await fixture.library("Music", kind: .music)
        try fixture.touch("Music/Box/Set/CD1/1-01 Early.m4a")
        try await fixture.sync(music)
        let films = try await fixture.library("movies", kind: .films)
        try fixture.touch("movies/Alien (1979).avi")
        try await fixture.sync(films)

        let album = music.rootPath + "/Box/Set"
        let film = films.rootPath + "/Alien (1979).avi"
        let infos = try await fixture.store.mediaSourceInfos(paths: [album, film, "/Users/x/Documents/a.pdf"])
        #expect(infos.count == 2)
        #expect(infos[album]?.kind == .album)
        #expect(infos[film]?.kind == .film)
        #expect(infos[film]?.title == "Alien")
        #expect(infos[film]?.year == 1979)
        #expect(infos[film]?.displayTitle == "Alien (1979)")
        #expect(try await fixture.store.mediaSourceInfos(paths: []).isEmpty)

        let candidates = try await fixture.store.mediaCollectionCandidates(paths: [film, album, "/Users/x/a.pdf"])
        #expect(candidates.count == 2)
        #expect(candidates[film]?.kind == .films)
        #expect(candidates[film]?.title == "Alien" && candidates[film]?.year == 1979 && candidates[film]?.artist == nil)
        #expect(candidates[film]?.itemKey.hasPrefix("film|") == true)
        #expect(candidates[album]?.kind == .music)
    }

    @Test func extractsLanguageWordsFromQuery() {
        #expect(MediaQueryLanguage.extract("Control deutsch") == ("Control", .german))
        #expect(MediaQueryLanguage.extract("Alien English") == ("Alien", .english))
        #expect(MediaQueryLanguage.extract("Alien OmU") == ("Alien", .original))
        #expect(MediaQueryLanguage.extract("Control") == ("Control", nil))
        // Nur ein Sprachwort: Dann ist das Wort selbst gemeint.
        #expect(MediaQueryLanguage.extract("Deutsch") == ("Deutsch", nil))
    }

    /// „Originalfassung“ als Sprache der Mediathek: bevorzugt bei der Einstellung „Originalfassung“,
    /// Sprache bleibt unbekannt (bis TMDb).
    @Test func originalVersionLibraryIsPreferredForOriginal() async throws {
        var fixture = try Fixture()
        defer { fixture.dir.remove() }
        fixture.preference = .original
        // Deutsche Mediathek zuerst angelegt – die Reihenfolge darf nicht mehr entscheiden.
        let german = try await fixture.library("movies_german", kind: .films, language: "de")
        let originals = try await fixture.library("movies", kind: .films, language: MediaLibrary.originalVersion)
        try fixture.touch("movies_german/Control (2007).avi")
        try fixture.touch("movies/Control (2007).avi")
        try await fixture.sync(german)
        try await fixture.sync(originals)

        let text = try await fixture.profileText(itemPath: originals.rootPath + "/Control (2007).avi")
        #expect(text.contains("Original Version") || text.contains("Originalfassung"))
        let ids = try await fixture.store.mediaItemIDs(paths: [originals.rootPath + "/Control (2007).avi"])
        let itemID = try #require(ids.values.first)
        let details = try #require(try await fixture.store.mediaItemDetails(id: itemID))
        let original = try #require(details.locations.first { $0.libraryID == originals.id })
        #expect(original.isOriginalVersion)
        #expect(original.effectiveAudioLanguages.isEmpty)
        #expect(MediaProfile.ordered(details.locations, kind: .film, preference: .german).first?.libraryID == german.id)
        #expect(try await fixture.store.mediaKind(forPath: originals.rootPath + "/Control (2007).avi") == .film)
        #expect(try await fixture.store.mediaKind(forPath: "/gibt/es/nicht.pdf") == nil)
    }

    // MARK: CDs und Teile

    @Test func parsesDiscAndPartNumbers() {
        #expect(MediaNaming.albumPart("In Rainbows (CD1)") == ("In Rainbows", 1))
        #expect(MediaNaming.albumPart("Violator Japan (CD 2)") == ("Violator Japan", 2))
        #expect(MediaNaming.albumPart("Remixes 81-04 [Disc 1]") == ("Remixes 81-04", 1))
        #expect(MediaNaming.albumPart("Live In London CD2") == ("Live In London", 2))
        #expect(MediaNaming.albumPart("Priest...Live! [The Re-Masters] - CD1") == ("Priest...Live! [The Re-Masters]", 1))
        #expect(MediaNaming.albumPart("Treasure Box Cd3") == ("Treasure Box", 3))
        #expect(MediaNaming.albumPart("Heavy Metal Thunder (2)") == ("Heavy Metal Thunder", 2))
        #expect(MediaNaming.albumPart("Pandora's Box (Disk 1)") == ("Pandora's Box", 1))
        // Keine CD-Angabe: „Part 2“ im Titel, „Abcd 2“, Zahl mitten im Namen.
        #expect(MediaNaming.albumPart("The Eagle Has Landed Part 2").part == nil)
        #expect(MediaNaming.albumPart("Abcd 2").part == nil)
        #expect(MediaNaming.albumPart("Bonfire (1) Live from The Atlantic Studios").part == nil)
        // Gleicher Schlüssel trotz unterschiedlicher Schreibweise.
        #expect(MediaNaming.normalized(MediaNaming.albumPart("Made In Japan (Disc 1) (Live)").base)
            == MediaNaming.normalized(MediaNaming.albumPart("Made in Japan (Disc 2) [Live]").base))

        #expect(MediaNaming.filmPart("Milk (2008) part 2") == 2)
        #expect(MediaNaming.filmPart("Alien (1979) - CD1") == 1)
        #expect(MediaNaming.filmPart("Harry Potter Part 2 (2011)") == nil)
        #expect(MediaNaming.filmEdition("Alien (1979) Extended") == "Extended")
        #expect(MediaNaming.filmEdition("Milk (2008) part 1") == nil)
        #expect(MediaNaming.filmEdition("Alien (1979)") == nil)
    }

    @Test func discFoldersBecomeOneAlbumWithOneVersion() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let music = try await fixture.library("Music", kind: .music)
        try fixture.touch("Music/Saxon/Heavy Metal Thunder (1)/01 Heavy Metal Thunder.m4a")
        try fixture.touch("Music/Saxon/Heavy Metal Thunder (1)/02 Motorcycle Man.m4a")
        try fixture.touch("Music/Saxon/Heavy Metal Thunder (2)/01 Crusader.m4a")
        try await fixture.sync(music)

        #expect(try await fixture.store.mediaItemCount() == 1)
        #expect(try await fixture.store.mediaLocationCounts() == [music.id: 1])
        let first = music.rootPath + "/Saxon/Heavy Metal Thunder (1)"
        let text = try await fixture.profileText(itemPath: first)
        #expect(text.contains("2 CDs"))
        #expect(text.contains("Album · Artist of Heavy Metal Thunder (1) · Heavy Metal Thunder · 1983"))
        #expect(text.contains("CD 1: 1. Heavy Metal Thunder"))
        #expect(text.contains("CD 2: 1. Crusader"))

        let itemID = try #require(try await fixture.store.mediaItemIDs(paths: [first])[first])
        let hit = try #require(try await SearchService.mediaHit(itemID: itemID, store: fixture.store, preference: .original, query: "Crusader"))
        #expect(hit.versions.count == 1)
        #expect(hit.preferred?.parts.count == 2)
        #expect(hit.tracks.map(\.disc) == [1, 1, 2])
        #expect(hit.matchedTrack?.title == "Crusader")
        #expect(hit.playableVersion?.playableURLs.map(\.lastPathComponent)
            == ["01 Heavy Metal Thunder.m4a", "02 Motorcycle Man.m4a", "01 Crusader.m4a"])
        let crusader = try #require(hit.matchedTrack)
        #expect(hit.preferred?.url(of: crusader)?.path.hasSuffix("Heavy Metal Thunder (2)/01 Crusader.m4a") == true)
    }

    @Test func filmPartsAndEditionsInOneLibrary() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let films = try await fixture.library("movies_german", kind: .films, language: "de")
        try fixture.touch("movies_german/Milk (2008) part 1.avi")
        try fixture.touch("movies_german/Milk (2008) part 2.avi")
        try fixture.touch("movies_german/Alien (1979) Extended.m4v")
        try fixture.touch("movies_german/Alien (1979) Kinofassung.m4v")
        try await fixture.sync(films)
        #expect(try await fixture.store.mediaLocationCounts() == [films.id: 2])

        let milkPath = films.rootPath + "/Milk (2008) part 1.avi"
        let alienPath = films.rootPath + "/Alien (1979) Extended.m4v"
        let ids = try await fixture.store.mediaItemIDs(paths: [milkPath, alienPath])
        let milkID = try #require(ids[milkPath])
        let milk = try #require(try await SearchService.mediaHit(itemID: milkID, store: fixture.store, preference: .german, query: nil))
        #expect(milk.versions.count == 1)
        #expect(milk.preferred?.parts.map(\.part) == [1, 2])
        #expect(milk.preferred?.playableURLs.count == 2)

        let alienID = try #require(ids[alienPath])
        let alien = try #require(try await SearchService.mediaHit(itemID: alienID, store: fixture.store, preference: .german, query: nil))
        #expect(alien.versions.count == 2)
        #expect(Set(alien.versions.compactMap(\.edition)) == ["Extended", "Kinofassung"])
        #expect(alien.versions.map(\.label).contains("movies_german · Extended"))
    }

    /// Bestand aus der Zeit vor dem Fix: CDs als eigene Einträge – werden ohne Lesen der Laufwerke
    /// zusammengeführt, das Cover bleibt.
    @Test func regroupsExistingDiscFoldersWithoutReading() async throws {
        let fixture = try Fixture()
        defer { fixture.dir.remove() }
        let music = try await fixture.library("Music", kind: .music)
        let store = fixture.store
        for disc in [1, 2] {
            let path = music.rootPath + "/Saxon/Heavy Metal Thunder (\(disc))"
            let scan = MediaLocationScan(candidate: MediaCandidate(
                path: path, isDirectory: true,
                name: .album(artist: "Saxon", album: "Heavy Metal Thunder (\(disc))"), mtime: 1, size: 0
            ), title: "Heavy Metal Thunder", tracks: [MediaTrack(disc: nil, number: 1, title: "T\(disc)", fileName: "01 T\(disc).m4a")])
            _ = try await store.saveMediaLocation(scan, libraryID: music.id, scanVersion: 2)
        }
        let before = try await store.mediaItemIDs(paths: [])
        #expect(before.isEmpty)
        #expect(try await store.mediaItemCount() == 2)
        let firstItem = try #require(try await store.mediaLocations(libraryID: music.id).values.first?.itemID)
        try await store.setMediaArtwork(itemID: firstItem, file: "cover.jpg")
        try await store.setMeta(.mediaGroupingVersion, "1")

        #expect(try await store.regroupMediaLocationsIfNeeded() == 2)
        #expect(try await store.mediaItemCount() == 1)
        let item = try #require(try await store.mediaLocations(libraryID: music.id).values.first?.itemID)
        let details = try #require(try await store.mediaItemDetails(id: item))
        #expect(details.locations.map(\.part).sorted { ($0 ?? 0) < ($1 ?? 0) } == [1, 2])
        #expect(details.artworkFile == "cover.jpg")
        #expect(try await store.mediaItemsNeedingProfile().contains(item))
        // Nur einmal je Stand.
        #expect(try await store.regroupMediaLocationsIfNeeded() == 0)
    }

    // MARK: Echte Tags (AVFoundation)

    /// Schreibt eine kurze ALAC-Datei mit iTunes-Tags und liest sie mit dem echten Tag-Leser.
    @Test func readsRealTagsWithAVFoundation() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let raw = dir.url.appending(path: "raw.m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
            AVEncoderBitDepthHintKey: 16
        ]
        do {
            let file = try AVAudioFile(forWriting: raw, settings: settings)
            let format = file.processingFormat
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 22_050))
            buffer.frameLength = 22_050
            try file.write(from: buffer)
        }

        let tagged = dir.url.appending(path: "01 Messages.m4a")
        let session = try #require(AVAssetExportSession(asset: AVURLAsset(url: raw), presetName: AVAssetExportPresetPassthrough))
        func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            return item
        }
        session.metadata = [
            item(.iTunesMetadataSongName, "Messages"),
            item(.iTunesMetadataArtist, "A Flock of Seagulls"),
            item(.iTunesMetadataAlbum, "Listen"),
            item(.iTunesMetadataUserGenre, "Synthpop/New Wave"),
            item(.iTunesMetadataReleaseDate, "1983-05-01T07:00:00Z")
        ]
        if #available(macOS 15.0, *) {
            try await session.export(to: tagged, as: .m4a)
        } else {
            session.outputURL = tagged
            session.outputFileType = .m4a
            await session.export()
        }

        let tags = await AVMediaTagReader().audioTags(of: tagged)
        #expect(tags.title == "Messages")
        #expect(tags.artist == "A Flock of Seagulls")
        #expect(tags.album == "Listen")
        #expect(tags.genre == "Synthpop/New Wave")
        #expect(tags.year == 1983)
        #expect(tags.format == "ALAC")
        #expect(tags.isLossless)
        #expect(abs((tags.duration ?? 0) - 0.5) < 0.1)
    }
}
