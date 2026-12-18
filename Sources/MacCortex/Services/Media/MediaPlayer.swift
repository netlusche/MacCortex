import AppKit
import Foundation

/// Spielt Musik und Filme ab: in VLC, sonst im QuickTime Player. Die Musik-App wird bewusst nicht
/// genommen – sie würde die Dateien in ihre Mediathek übernehmen.
enum MediaPlayer {
    static let vlcBundleID = "org.videolan.vlc"
    static let quickTimeBundleID = "com.apple.QuickTimePlayerX"

    static var isVLCInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: vlcBundleID) != nil
    }

    /// Spielt die Dateien in Reihenfolge – in VLC als Playlist, im QuickTime Player nur die erste.
    @MainActor
    static func play(_ urls: [URL]) {
        guard let first = urls.first else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        if let vlc = NSWorkspace.shared.urlForApplication(withBundleIdentifier: vlcBundleID) {
            NSWorkspace.shared.open(urls, withApplicationAt: vlc, configuration: configuration)
        } else if let quickTime = NSWorkspace.shared.urlForApplication(withBundleIdentifier: quickTimeBundleID) {
            NSWorkspace.shared.open([first], withApplicationAt: quickTime, configuration: configuration)
        } else {
            NSWorkspace.shared.open(first)
        }
    }

    /// Ganzes Album (alle CDs) bzw. alle Teile eines Films aus der bevorzugten erreichbaren Fassung.
    @MainActor
    static func play(_ hit: MediaHit) {
        guard let version = hit.playableVersion else { return }
        play(version.playableURLs)
    }

    /// Ein einzelner Titel – aus der bevorzugten erreichbaren Fassung, die ihn enthält
    /// (gleicher Titel und gleiche CD).
    @MainActor
    static func play(_ track: MediaTrack, of hit: MediaHit) {
        for version in hit.versions where hit.isAvailable(version) {
            let match = version.tracks.first { $0.title == track.title && $0.disc == track.disc }
                ?? version.tracks.first { $0.title == track.title }
            if let match, let url = version.url(of: match) {
                play([url])
                return
            }
        }
    }
}
