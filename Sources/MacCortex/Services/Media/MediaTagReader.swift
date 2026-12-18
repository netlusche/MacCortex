import AVFoundation
import Foundation

/// Tags und technische Angaben eines Musiktitels.
struct AudioTags: Sendable, Equatable {
    var title: String?
    var artist: String?
    var albumArtist: String?
    var album: String?
    var year: Int?
    var genre: String?
    /// z. B. „ALAC“, „AAC“, „MP3“.
    var format: String?
    var isLossless = false
    var duration: Double?
    var artwork: Data?
}

/// Technische Angaben einer Filmdatei.
struct VideoInfo: Sendable, Equatable {
    var duration: Double?
    var width: Int?
    var height: Int?
    /// Sprachen der Tonspuren und eingebetteten Untertitel („de“, „en“).
    var audioLanguages: [String] = []
    var subtitleLanguages: [String] = []
}

/// Liest Tags – in der App über AVFoundation, in Tests ein Fake.
protocol MediaTagReading: Sendable {
    func audioTags(of url: URL) async -> AudioTags
    func videoInfo(of url: URL) async -> VideoInfo
}

/// Liest Tags über AVFoundation. Fehler ergeben leere Angaben – Ordner- und Dateinamen reichen dann.
struct AVMediaTagReader: MediaTagReading {
    /// Diese Filmformate kann AVFoundation öffnen; bei den übrigen (avi, mkv …) bleiben Dauer und Auflösung leer.
    static let readableVideoExtensions: Set<String> = ["mp4", "m4v", "mov"]

    func audioTags(of url: URL) async -> AudioTags {
        let asset = AVURLAsset(url: url)
        var tags = AudioTags()
        let items = (try? await asset.load(.metadata)) ?? []
        for item in items {
            guard let identifier = item.identifier else { continue }
            switch identifier {
            case .commonIdentifierTitle, .iTunesMetadataSongName, .id3MetadataTitleDescription:
                if tags.title == nil { tags.title = await Self.string(item) }
            case .commonIdentifierArtist, .iTunesMetadataArtist, .id3MetadataLeadPerformer:
                if tags.artist == nil { tags.artist = await Self.string(item) }
            case .iTunesMetadataAlbumArtist, .id3MetadataBand:
                if tags.albumArtist == nil { tags.albumArtist = await Self.string(item) }
            case .commonIdentifierAlbumName, .iTunesMetadataAlbum, .id3MetadataAlbumTitle:
                if tags.album == nil { tags.album = await Self.string(item) }
            case .iTunesMetadataReleaseDate, .id3MetadataYear, .id3MetadataRecordingTime, .commonIdentifierCreationDate:
                if tags.year == nil { tags.year = MediaNaming.year(from: await Self.string(item)) }
            case .iTunesMetadataUserGenre, .id3MetadataContentType, .quickTimeMetadataGenre:
                if tags.genre == nil { tags.genre = Self.cleanGenre(await Self.string(item)) }
            case .commonIdentifierArtwork, .iTunesMetadataCoverArt, .id3MetadataAttachedPicture:
                if tags.artwork == nil { tags.artwork = try? await item.load(.dataValue) }
            default:
                break
            }
        }
        if let track = try? await asset.loadTracks(withMediaType: .audio).first,
           let description = try? await track.load(.formatDescriptions).first {
            (tags.format, tags.isLossless) = Self.audioFormat(CMFormatDescriptionGetMediaSubType(description))
        }
        if tags.format == nil {
            (tags.format, tags.isLossless) = Self.audioFormat(fileExtension: url.pathExtension)
        }
        if let duration = try? await asset.load(.duration), duration.isNumeric, duration.seconds > 0 {
            tags.duration = duration.seconds
        }
        return tags
    }

    func videoInfo(of url: URL) async -> VideoInfo {
        guard Self.readableVideoExtensions.contains(url.pathExtension.lowercased()) else { return VideoInfo() }
        let asset = AVURLAsset(url: url)
        var info = VideoInfo()
        if let duration = try? await asset.load(.duration), duration.isNumeric, duration.seconds > 0 {
            info.duration = duration.seconds
        }
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let size = try? await track.load(.naturalSize), size.width > 0 {
            info.width = Int(size.width.rounded())
            info.height = Int(size.height.rounded())
        }
        info.audioLanguages = await Self.languages(of: (try? await asset.loadTracks(withMediaType: .audio)) ?? [])
        info.subtitleLanguages = await Self.languages(of: (try? await asset.loadTracks(withMediaCharacteristic: .legible)) ?? [])
        return info
    }

    /// Sprachcodes der Spuren („deu“ → „de“), ohne „und“ (unbestimmt) und doppelte.
    private static func languages(of tracks: [AVAssetTrack]) async -> [String] {
        var codes: [String] = []
        for track in tracks {
            let tag = try? await track.load(.extendedLanguageTag)
            let code = try? await track.load(.languageCode)
            if let language = (tag ?? code).flatMap(MediaNaming.languageCode) { codes.append(language) }
        }
        return MediaNaming.uniqueLanguages(codes)
    }

    private static func string(_ item: AVMetadataItem) async -> String? {
        guard let value = try? await item.load(.stringValue) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// ID3-Genres stehen teils als „(17)“ oder „(17)Rock“ – Nummern allein helfen nicht weiter.
    static func cleanGenre(_ genre: String?) -> String? {
        guard var genre else { return nil }
        genre = genre.replacing(/^\(\d+\)/, with: "").trimmingCharacters(in: .whitespaces)
        guard !genre.isEmpty, Int(genre) == nil else { return nil }
        return genre
    }

    static func audioFormat(_ subtype: FourCharCode) -> (String?, Bool) {
        switch subtype {
        case kAudioFormatAppleLossless: ("ALAC", true)
        case kAudioFormatFLAC: ("FLAC", true)
        case kAudioFormatLinearPCM: ("PCM", true)
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatMPEG4AAC_LD:
            ("AAC", false)
        case kAudioFormatMPEGLayer3: ("MP3", false)
        default: (nil, false)
        }
    }

    static func audioFormat(fileExtension: String) -> (String?, Bool) {
        switch fileExtension.lowercased() {
        case "flac": ("FLAC", true)
        case "wav", "aif", "aiff": ("PCM", true)
        case "mp3": ("MP3", false)
        case "aac": ("AAC", false)
        case "": (nil, false)
        default: (fileExtension.uppercased(), false)
        }
    }
}
