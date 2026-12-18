import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Verkleinerte Cover der Mediatheken als JPEG-Dateien – damit Trefferliste und Vorschau sie zeigen
/// können, auch wenn das Netzlaufwerk nicht eingebunden ist.
struct MediaArtworkStore: Sendable {
    let directory: URL
    var maxPixelSize = 600

    /// `~/Library/Application Support/MacCortex/MediaArtwork`
    static func defaultDirectory() throws -> URL {
        try IndexStore.defaultURL().deletingLastPathComponent().appending(path: "MediaArtwork", directoryHint: .isDirectory)
    }

    /// Dateiname je Eintrag, abgeleitet aus dem Gruppenschlüssel.
    static func fileName(for groupKey: String) -> String {
        SHA256.hash(data: Data(groupKey.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    func url(for fileName: String) -> URL { directory.appending(path: fileName) }

    /// Verkleinert und speichert das Bild. `nil`, wenn es sich nicht lesen lässt.
    func save(_ data: Data, groupKey: String) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
              ] as CFDictionary)
        else { return nil }
        let name = Self.fileName(for: groupKey)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        guard let destination = CGImageDestinationCreateWithURL(
            url(for: name) as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? name : nil
    }
}
