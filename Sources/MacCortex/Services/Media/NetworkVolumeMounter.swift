import Foundation
import NetFS

/// Bindet ein Netzlaufwerk über seine Adresse ein (z. B. `smb://pi@raspi/datenbackup`) – still mit den
/// Zugangsdaten aus dem Schlüsselbund; nur wenn nötig, zeigt macOS den eigenen Anmeldedialog.
enum NetworkVolumeMounter {
    enum MountError: LocalizedError, Equatable {
        case cancelled
        case failed(Int32)

        var errorDescription: String? {
            switch self {
            case .cancelled: String(localized: "Connecting was cancelled.")
            case .failed(let status):
                String(localized: "The network drive could not be connected (error \(status)).")
            }
        }
    }

    /// Adresse zum Wiedereinbinden des Laufwerks, auf dem `url` liegt – `nil` bei lokalen Ordnern.
    static func remountURL(for url: URL) -> URL? {
        try? url.resourceValues(forKeys: [.volumeURLForRemountingKey]).volumeURLForRemounting
    }

    /// Bindet das Laufwerk ein. - Returns: die Einhängepunkte (z. B. `/Volumes/datenbackup`).
    @MainActor
    static func mount(_ url: URL) async throws -> [String] {
        try await withCheckedThrowingContinuation { continuation in
            let openOptions = NSMutableDictionary()
            openOptions[kNAUIOptionKey] = kNAUIOptionAllowUI
            var requestID: AsyncRequestID?
            let status = NetFSMountURLAsync(
                url as CFURL, nil, nil, nil, openOptions, nil, &requestID, DispatchQueue.main
            ) { status, _, mountPoints in
                switch status {
                case 0, EEXIST: continuation.resume(returning: (mountPoints as? [String]) ?? [])
                case ECANCELED, Int32(userCanceledErr): continuation.resume(throwing: MountError.cancelled)
                default: continuation.resume(throwing: MountError.failed(status))
                }
            }
            if status != 0 {
                continuation.resume(throwing: MountError.failed(status))
            }
        }
    }
}
