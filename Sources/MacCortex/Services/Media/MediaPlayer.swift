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

    /// Ganzes Album bzw. alle Teile eines Films aus der bevorzugten erreichbaren Fassung.
    @MainActor
    static func play(_ hit: MediaHit) {
        guard let location = hit.playableLocation else { return }
        play(location.playableURLs)
    }

    /// Ein einzelner Titel (aus der bevorzugten erreichbaren Fassung, die ihn enthält).
    @MainActor
    static func play(_ track: MediaTrack, of hit: MediaHit) {
        let location = hit.ordered.first { location in
            hit.availableLocationIDs.contains(location.id) && location.tracks.contains { $0.title == track.title }
        }
        guard let location, let match = location.tracks.first(where: { $0.title == track.title }) else { return }
        play([location.url(of: match)])
    }
}
