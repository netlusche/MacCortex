import Foundation

/// Eine von der Ordnerüberwachung gemeldete Änderung – unabhängig von FSEvents beschrieben, damit testbar.
struct FolderChange: Sendable, Equatable {
    enum ItemKind: Sendable, Equatable {
        case file
        case directory
        case unknown
    }

    let path: String
    var itemKind: ItemKind = .unknown
    /// Angelegt, gelöscht, umbenannt oder Inhalt geändert – nicht nur Metadaten (Tags, Rechte, Erweiterte Attribute).
    var isContentChange = true
    /// macOS hat Ereignisse verworfen oder ein Wurzelordner hat sich geändert: alles neu prüfen.
    var needsFullScan = false
}

/// Regeln des automatischen Abgleichs: welche Änderungen zählen und wann der Abgleich startet.
enum AutoSyncPolicy {
    /// So lange muss Ruhe herrschen, bevor der Abgleich startet.
    static let quietPeriod: TimeInterval = 30
    /// Spätestens so lange nach der ersten Änderung startet er trotzdem.
    static let maximumDelay: TimeInterval = 5 * 60
    /// Ab so vielen neuen oder geänderten Dateien gilt ein Abgleich als groß (Hinweis mit Restzeit).
    static let largeSyncThreshold = 200

    /// Startzeitpunkt nach der ersten und der letzten Änderung.
    static func deadline(firstChange: Date, lastChange: Date) -> Date {
        min(lastChange.addingTimeInterval(quietPeriod), firstChange.addingTimeInterval(maximumDelay))
    }

    /// Kann die Änderung den Index betreffen? Dieselben Regeln wie beim Scan: versteckte Dateien,
    /// ausgeschlossene Ordner, Sperrdateien und technische Dateien (siehe `NameOnlyFiles`) zählen nicht.
    static func isRelevant(_ change: FolderChange, roots: [String], excludedFolderNames: Set<String>) -> Bool {
        if change.needsFullScan { return true }
        guard change.isContentChange else { return false }

        let path = change.path
        guard let root = roots.first(where: { path == $0 || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }) else {
            return false
        }
        let relative = path.dropFirst(root.count).split(separator: "/").map(String.init)
        guard let name = relative.last else { return true } // der Wurzelordner selbst

        let excluded = Set(excludedFolderNames.map { $0.lowercased() })
        for component in relative {
            if component.hasPrefix(".") { return false }
            if excluded.contains(component.lowercased()) { return false }
        }

        // Ordner (auch umbenannte oder gelöschte) – darin können Dokumente liegen.
        if change.itemKind == .directory { return true }

        let fileExtension = (name as NSString).pathExtension
        if FileScanner.isJunk(name) { return false }
        // Inhalte von Paketen wie einer Fotos-Mediathek überspringt der Scan – auch Bilder darin.
        if isInsidePackage(relative) { return false }
        if DocumentKind(fileExtension: fileExtension) != nil { return true }
        // Ältere iWork-Dokumente sind Ordner-Pakete: Änderungen darin betreffen das Dokument.
        if isInsideIWorkPackage(relative) { return true }
        // Andere Dateien (z. B. Archive) sind über ihren Namen auffindbar.
        if NameOnlyFiles.isIncluded(name) { return true }
        // Art unbekannt und ohne Endung: wahrscheinlich ein Ordner – sicherheitshalber zählen.
        return change.itemKind == .unknown && fileExtension.isEmpty
    }

    /// Übliche Ordner-Pakete, deren Inhalt keine eigenen Dateien für die Suche sind.
    static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "plugin", "photoslibrary", "photolibrary", "musiclibrary", "tvlibrary",
        "imovielibrary", "fcpbundle", "theater", "xcodeproj", "xcworkspace", "lrdata", "rtfd"
    ]

    private static func isInsidePackage(_ components: [String]) -> Bool {
        components.dropLast().contains { packageExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
    }

    private static func isInsideIWorkPackage(_ components: [String]) -> Bool {
        components.dropLast().contains { DocumentKind(fileExtension: ($0 as NSString).pathExtension)?.isIWork == true }
    }
}

/// Grobe Restzeit eines laufenden Abgleichs – erst, wenn genug Dateien durch sind.
struct SyncTimeEstimate: Sendable, Equatable {
    /// Ab hier wird gemessen (nach dem Fortsetzen neu, damit die Pause nicht mitzählt).
    var startedAt: Date
    var startProcessed: Int

    static let minimumFiles = 5
    static let minimumElapsed: TimeInterval = 20

    func remaining(processed: Int, total: Int, now: Date) -> TimeInterval? {
        let done = processed - startProcessed
        let elapsed = now.timeIntervalSince(startedAt)
        guard done >= Self.minimumFiles, elapsed >= Self.minimumElapsed, total > processed else { return nil }
        return elapsed / Double(done) * Double(total - processed)
    }

    /// „etwa 1 Std. 50 Min.“ – auf Minuten gerundet, darunter „weniger als eine Minute“.
    static func text(for remaining: TimeInterval) -> String {
        let minutes = Int((remaining / 60).rounded())
        guard minutes >= 1 else { return String(localized: "less than a minute left") }
        let duration = Duration.seconds(minutes * 60)
        let formatted = duration.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
        return String(localized: "about \(formatted) left")
    }
}
