import Foundation

struct ScanConfiguration: Sendable {
    var roots: [URL]
    /// Ordnernamen, die samt Inhalt übersprungen werden (exakter Name, ohne Groß-/Kleinschreibung).
    var excludedFolderNames: Set<String>
    var maxFileSize: Int64

    static let defaultExcludedFolderNames: Set<String> = ["node_modules", "DerivedData", ".Trash"]
    static let defaultMaxFileSize: Int64 = 50 * 1024 * 1024
}

struct ScannedFile: Sendable, Hashable {
    enum Availability: Sendable, Hashable {
        case local
        /// Nur als Platzhalter vorhanden (iCloud, Google Drive, OneDrive …) – wird nicht heruntergeladen.
        case cloudOnly
        case tooLarge
    }

    let url: URL
    let kind: DocumentKind
    let size: Int64
    let mtime: Double
    let availability: Availability
    /// Ältere iWork-Dokumente sind Ordner-Pakete.
    let isPackage: Bool

    var path: String { url.path }
}

struct ScanResult: Sendable {
    var files: [ScannedFile]
    /// Wurzelordner, die nicht gelesen werden konnten (fehlend, keine Berechtigung).
    /// Deren Dateien dürfen nicht als „gelöscht“ gewertet werden.
    var unreadableRoots: [URL]
}

/// Durchläuft die konfigurierten Ordner und sammelt unterstützte Dokumente.
struct FileScanner: Sendable {
    /// `SF_DATALESS` aus `<sys/stat.h>`: Datei ist ein Platzhalter ohne lokale Daten.
    private static let datalessFlag: UInt32 = 0x4000_0000

    private static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isRegularFileKey, .fileSizeKey,
        .contentModificationDateKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
    ]

    func scan(_ configuration: ScanConfiguration) throws -> ScanResult {
        let excluded = Set(configuration.excludedFolderNames.map { $0.lowercased() })
        var files: [String: ScannedFile] = [:]
        var unreadable: [URL] = []

        for root in configuration.roots {
            try Task.checkCancellation()
            let root = root.standardizedFileURL.resolvingSymlinksInPath()
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue,
                  FileManager.default.isReadableFile(atPath: root.path),
                  let enumerator = FileManager.default.enumerator(
                      at: root,
                      includingPropertiesForKeys: Self.resourceKeys,
                      options: [.skipsHiddenFiles, .skipsPackageDescendants],
                      errorHandler: { _, _ in true }
                  )
            else {
                unreadable.append(root)
                continue
            }

            var visited = 0
            for case let url as URL in enumerator {
                visited += 1
                if visited % 500 == 0 { try Task.checkCancellation() }

                guard let values = try? url.resourceValues(forKeys: Set(Self.resourceKeys)) else { continue }
                let name = url.lastPathComponent
                let isPackage = values.isPackage ?? false

                if values.isDirectory == true, !isPackage {
                    if excluded.contains(name.lowercased()) { enumerator.skipDescendants() }
                    continue
                }
                guard !Self.isJunk(name), let kind = DocumentKind(url: url) else { continue }
                // Ein Ordner-Paket nur akzeptieren, wenn es ein iWork-Dokument ist.
                if isPackage && !kind.isIWork { continue }

                let file = Self.makeFile(url: url, kind: kind, values: values, isPackage: isPackage, maxSize: configuration.maxFileSize)
                files[file.path] = file
            }
        }

        let sorted = files.values.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return ScanResult(files: sorted, unreadableRoots: unreadable)
    }

    /// Office-Sperrdateien (`~$…`) und AppleDouble-Reste (`._…`).
    static func isJunk(_ name: String) -> Bool {
        name.hasPrefix("~$") || name.hasPrefix("._")
    }

    private static func makeFile(url: URL, kind: DocumentKind, values: URLResourceValues, isPackage: Bool, maxSize: Int64) -> ScannedFile {
        var size = Int64(values.fileSize ?? 0)
        var mtime = values.contentModificationDate?.timeIntervalSince1970 ?? 0
        if isPackage {
            (size, mtime) = packageSizeAndDate(url)
        }

        let availability: ScannedFile.Availability
        if isCloudPlaceholder(url: url, values: values) {
            availability = .cloudOnly
        } else if size > maxSize {
            availability = .tooLarge
        } else {
            availability = .local
        }
        return ScannedFile(url: url, kind: kind, size: size, mtime: mtime, availability: availability, isPackage: isPackage)
    }

    static func isCloudPlaceholder(url: URL, values: URLResourceValues) -> Bool {
        if values.isUbiquitousItem == true,
           let status = values.ubiquitousItemDownloadingStatus, status != .current {
            return true
        }
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return info.st_flags & datalessFlag != 0
    }

    /// Summe der Dateigrößen und jüngstes Änderungsdatum innerhalb eines Pakets.
    private static func packageSizeAndDate(_ url: URL) -> (Int64, Double) {
        var size: Int64 = 0
        var latest = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate?.timeIntervalSince1970 ?? 0
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) {
            for case let item as URL in enumerator {
                guard let values = try? item.resourceValues(forKeys: Set(keys)) else { continue }
                size += Int64(values.fileSize ?? 0)
                latest = max(latest, values.contentModificationDate?.timeIntervalSince1970 ?? 0)
            }
        }
        return (size, latest)
    }
}
