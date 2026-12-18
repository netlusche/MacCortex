import Foundation

enum MediaSyncError: LocalizedError, Equatable {
    /// Ordner nicht erreichbar (z. B. Netzlaufwerk nicht eingebunden) – es wird nichts gelöscht.
    case libraryUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .libraryUnavailable(let name):
            String(localized: "The media library “\(name)” is not available – nothing was changed.")
        }
    }
}

/// Liest Mediatheken mit möglichst wenigen Dateizugriffen – Netzlaufwerke sind langsam:
/// - Musik `Künstler/Album/Titel`: je Album nur die Dateiliste und die Tags **eines** Titels;
///   ob sich ein Album geändert hat, zeigt das Änderungsdatum seines Ordners.
/// - Filme `Titel (Jahr).ext` oder ein Ordner je mehrteiligem Film.
/// Nichts wird gehasht oder vollständig gelesen.
struct MediaScanner: Sendable {
    /// Stand des Lesens je Art – wird er erhöht, liest der nächste Abgleich die Fundorte neu
    /// (2: Titel mit Unterordner, Sprachen der Tonspuren und Untertitel).
    static func scanVersion(for kind: MediaLibraryKind) -> Int {
        switch kind {
        case .music: 2
        case .films: 2
        }
    }

    var tagReader: any MediaTagReading = AVMediaTagReader()
    /// Cover-Bilder im Ordner nur bis zu dieser Größe einlesen.
    var maxCoverBytes: Int64 = 5_000_000

    private static let listingKeys: [URLResourceKey] = [
        .isDirectoryKey, .contentModificationDateKey, .fileSizeKey, .isPackageKey
    ]

    // MARK: Erreichbarkeit

    /// Ist der Ordner da und lesbar? Unter `/Volumes/…` muss außerdem ein eigenes Laufwerk eingebunden sein –
    /// ein leerer Einhängepunkt auf dem Startvolume zählt als „nicht erreichbar“.
    static func isAvailable(_ root: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue,
              FileManager.default.isReadableFile(atPath: root.path) else { return false }
        let components = root.standardizedFileURL.pathComponents
        guard components.count > 2, components[1] == "Volumes" else { return true }
        let volume = try? root.resourceValues(forKeys: [.volumeURLKey]).volume
        let bootVolume = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeURLKey]).volume
        guard let volume else { return false }
        return volume.standardizedFileURL.path != (bootVolume?.standardizedFileURL.path ?? "/")
    }

    // MARK: Ordnerliste

    /// Alle Alben bzw. Filme der Mediathek, ohne Dateien zu öffnen.
    func list(_ library: MediaLibrary) throws -> MediaListing {
        let root = library.rootURL
        guard Self.isAvailable(root), let entries = try? Self.contents(of: root) else {
            throw MediaSyncError.libraryUnavailable(library.name)
        }
        switch library.kind {
        case .music: return listMusic(entries)
        case .films: return listFilms(entries)
        }
    }

    private func listMusic(_ artists: [URL]) -> MediaListing {
        var listing = MediaListing()
        for artist in artists where Self.isDirectory(artist) {
            guard let albums = try? Self.contents(of: artist) else {
                listing.unreadableFolders.append(artist.path)
                continue
            }
            for album in albums where Self.isDirectory(album) {
                let naming = MediaNaming.name(forPath: album.path, kind: .music)
                listing.candidates.append(MediaCandidate(
                    path: album.path, isDirectory: true, name: naming.name,
                    mtime: Self.mtime(album), size: 0, part: naming.part
                ))
            }
        }
        return listing
    }

    private func listFilms(_ entries: [URL]) -> MediaListing {
        var listing = MediaListing()
        let subtitles = entries.filter(MediaNaming.isSubtitle)
        for entry in entries {
            if Self.isDirectory(entry) {
                let naming = MediaNaming.name(forPath: entry.path, kind: .films)
                listing.candidates.append(MediaCandidate(
                    path: entry.path, isDirectory: true, name: naming.name,
                    mtime: Self.mtime(entry), size: 0, part: naming.part
                ))
            } else if MediaNaming.isVideo(entry) {
                let base = entry.deletingPathExtension().lastPathComponent
                let naming = MediaNaming.name(forPath: entry.path, kind: .films)
                listing.candidates.append(MediaCandidate(
                    path: entry.path, isDirectory: false, name: naming.name,
                    mtime: Self.mtime(entry), size: Self.size(entry),
                    subtitles: Self.subtitles(for: base, in: subtitles), part: naming.part
                ))
            }
        }
        return listing
    }

    /// „Film (2000).srt“, „Film (2000).de.srt“ gehören zu „Film (2000).mp4“.
    static func subtitles(for base: String, in files: [URL]) -> [String] {
        files.map(\.lastPathComponent)
            .filter { name in
                let stem = (name as NSString).deletingPathExtension
                return stem == base || stem.hasPrefix(base + ".")
            }
            .sorted()
    }

    // MARK: Einzelner Fundort

    /// Liest einen Fundort. `nil`, wenn der Ordner keine Medien enthält (z. B. leerer Albumordner).
    func read(_ candidate: MediaCandidate) async throws -> MediaLocationScan? {
        switch candidate.name {
        case .album(let artist, let album):
            return try await readAlbum(candidate, folderArtist: artist, folderAlbum: album)
        case .film(let title, let year):
            return try await readFilm(candidate, title: title, year: year)
        }
    }

    private func readAlbum(_ candidate: MediaCandidate, folderArtist: String, folderAlbum: String) async throws -> MediaLocationScan? {
        // Titel direkt im Album und eine Ebene tiefer (z. B. „CD1“, „CD2“) – mit Pfad relativ zum Album.
        var files: [(url: URL, relative: String)] = []
        for entry in try Self.contents(of: candidate.url) {
            if Self.isDirectory(entry) {
                for file in ((try? Self.contents(of: entry)) ?? []) where !Self.isDirectory(file) {
                    files.append((file, entry.lastPathComponent + "/" + file.lastPathComponent))
                }
            } else {
                files.append((entry, entry.lastPathComponent))
            }
        }
        let audio = files.filter { MediaNaming.isAudio($0.url) }
            .sorted { $0.relative.localizedStandardCompare($1.relative) == .orderedAscending }
        guard let first = audio.first?.url else { return nil }

        var scan = MediaLocationScan(candidate: candidate, title: folderAlbum, artist: folderArtist)
        scan.tracks = MediaNaming.sortedTracks(audio.map { file in
            var track = MediaNaming.track(fromFileName: file.url.lastPathComponent)
            track.fileName = file.relative
            return track
        })
        scan.size = audio.reduce(0) { $0 + Self.size($1.url) }

        let tags = await tagReader.audioTags(of: first)
        if let album = tags.album { scan.title = album }
        if let artist = tags.albumArtist ?? tags.artist { scan.artist = artist }
        scan.year = tags.year
        scan.genre = tags.genre
        scan.format = tags.format
        scan.isLossless = tags.isLossless
        scan.artwork = tags.artwork ?? coverImage(in: files.map(\.url))
        return scan
    }

    private func readFilm(_ candidate: MediaCandidate, title: String, year: Int?) async throws -> MediaLocationScan? {
        var scan = MediaLocationScan(candidate: candidate, title: title, year: year)
        let parts: [URL]
        if candidate.isDirectory {
            let entries = try Self.contents(of: candidate.url)
            parts = entries.filter(MediaNaming.isVideo)
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            scan.subtitles = entries.filter(MediaNaming.isSubtitle).map(\.lastPathComponent).sorted()
        } else {
            parts = [candidate.url]
            scan.subtitles = candidate.subtitles
        }
        guard let first = parts.first else { return nil }

        scan.tracks = parts.enumerated().map { index, url in
            MediaTrack(disc: nil, number: parts.count > 1 ? index + 1 : nil,
                       title: url.deletingPathExtension().lastPathComponent, fileName: url.lastPathComponent)
        }
        scan.size = candidate.isDirectory ? parts.reduce(0) { $0 + Self.size($1) } : candidate.size
        scan.format = first.pathExtension.uppercased()

        var duration = 0.0
        var hasDuration = true
        for (index, part) in parts.enumerated() {
            let info = await tagReader.videoInfo(of: part)
            if index == 0 {
                scan.width = info.width
                scan.height = info.height
                scan.audioLanguages = info.audioLanguages
                scan.subtitleLanguages = info.subtitleLanguages
            }
            if hasDuration, let seconds = info.duration {
                duration += seconds
            } else {
                hasDuration = false
            }
        }
        scan.duration = hasDuration && duration > 0 ? duration : nil
        // Untertitel-Dateien wie „Film (2000).de.srt“ ergänzen die eingebetteten.
        scan.subtitleLanguages = MediaNaming.uniqueLanguages(
            scan.subtitleLanguages + scan.subtitles.compactMap(MediaNaming.subtitleLanguage)
        )
        return scan
    }

    /// Cover-Bild im Albumordner (cover.jpg, folder.jpg …), falls die Tags keins enthalten.
    private func coverImage(in files: [URL]) -> Data? {
        let images = files.filter { MediaNaming.imageExtensions.contains($0.pathExtension.lowercased()) }
        let named = images.first { MediaNaming.coverNames.contains($0.deletingPathExtension().lastPathComponent.lowercased()) }
        guard let image = named ?? (images.count == 1 ? images.first : nil),
              Self.size(image) <= maxCoverBytes else { return nil }
        return try? Data(contentsOf: image)
    }

    // MARK: Dateisystem

    /// Sichtbare Einträge eines Ordners (ohne „._*“-Dateien von macOS und andere versteckte Dateien).
    private static func contents(of folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: listingKeys, options: [.skipsHiddenFiles]
        ).filter { !$0.lastPathComponent.hasPrefix("._") }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return values?.isDirectory == true && values?.isPackage != true
    }

    private static func mtime(_ url: URL) -> Double {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?
            .timeIntervalSince1970 ?? 0
    }

    private static func size(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
}
