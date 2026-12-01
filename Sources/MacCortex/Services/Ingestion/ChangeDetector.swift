import Foundation

/// Unterschied zwischen aktuellem Scan und gespeichertem Index.
struct ChangeSet: Sendable {
    /// Neu oder geändert (nach `mtime`/Größe) – muss gehasht und ggf. neu verarbeitet werden.
    var toProcess: [ScannedFile] = []
    /// Platzhalter oder zu große Dateien, deren Status neu vermerkt werden muss.
    var toMark: [ScannedFile] = []
    /// Nicht mehr vorhanden – wird aus dem Index entfernt.
    var deletedPaths: [String] = []
    var unchangedCount = 0
}

enum ChangeDetector {
    /// Vergleicht Scan und Index. Reine Funktion, ohne Dateizugriffe.
    /// Dateien mit veraltetem Verarbeitungsstand werden – auch wenn sie unverändert sind – neu verarbeitet.
    static func diff(
        scan: ScanResult,
        existing: [String: FileRecord],
        currentVersion: (DocumentKind) -> Int = ProcessingVersion.current
    ) -> ChangeSet {
        var changes = ChangeSet()
        var seen = Set<String>()

        for file in scan.files {
            seen.insert(file.path)
            let record = existing[file.path]

            switch file.availability {
            case .cloudOnly:
                // Früher lokal indexiert und inzwischen ausgelagert: Inhalt bleibt gültig.
                if let record, record.status == .indexed || record.status == .cloudOnly {
                    changes.unchangedCount += 1
                } else {
                    changes.toMark.append(file)
                }
            case .tooLarge:
                if let record, record.status == .tooLarge, isSameVersion(file, record) {
                    changes.unchangedCount += 1
                } else {
                    changes.toMark.append(file)
                }
            case .local:
                if let record, record.status != .cloudOnly, record.status != .tooLarge, isSameVersion(file, record),
                   record.processingVersion >= currentVersion(file.kind) {
                    changes.unchangedCount += 1
                } else {
                    changes.toProcess.append(file)
                }
            }
        }

        let protectedRoots = scan.unreadableRoots.map { $0.path.hasSuffix("/") ? $0.path : $0.path + "/" }
        changes.deletedPaths = existing.keys
            .filter { path in !seen.contains(path) && !protectedRoots.contains { path.hasPrefix($0) } }
            .sorted()
        return changes
    }

    static func isSameVersion(_ file: ScannedFile, _ record: FileRecord) -> Bool {
        file.size == record.size && abs(file.mtime - record.mtime) < 0.001
    }
}
