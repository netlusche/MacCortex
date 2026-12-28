import Foundation

/// Identische Kopien einer Datei (gleicher Prüfwert) erscheinen als **ein** Eintrag. Vorne steht die lokale Kopie –
/// nicht die aus iCloud Drive, von einem Cloud-Anbieter oder von einem Laufwerk unter `/Volumes`.
/// Unter mehreren lokalen Kopien gewinnt der kürzere Pfad (näher am obersten Ordner) – identische Inhalte sind
/// gleich relevant, ihre Reihenfolge unter den Treffern wäre Zufall.
enum CopyPreference {
    /// Wo eine Kopie liegt – in dieser Reihenfolge bevorzugt.
    enum Location: Int, Comparable, Sendable {
        case local
        /// iCloud Drive (`~/Library/Mobile Documents`) und Cloud-Anbieter (`~/Library/CloudStorage`).
        case cloud
        /// Netzlaufwerke und externe Platten unter `/Volumes` – nicht immer verbunden.
        case volume

        static func < (lhs: Location, rhs: Location) -> Bool { lhs.rawValue < rhs.rawValue }

        var systemImage: String {
            switch self {
            case .local: "folder"
            case .cloud: "icloud"
            case .volume: "externaldrive"
            }
        }
    }

    /// Nur nach dem Pfad – ohne Zugriff auf die Datei oder das Laufwerk.
    static func location(of path: String, home: String = NSHomeDirectory()) -> Location {
        let home = home.hasSuffix("/") ? String(home.dropLast()) : home
        if path.hasPrefix(home + "/Library/Mobile Documents/") || path.hasPrefix(home + "/Library/CloudStorage/") {
            return .cloud
        }
        if path.hasPrefix("/Volumes/") { return .volume }
        return .local
    }

    /// Kopien in bevorzugter Reihenfolge: Ort, dann kürzerer Pfad, dann alphabetisch.
    static func ordered(_ paths: [String], home: String = NSHomeDirectory()) -> [String] {
        var unique: [String] = []
        for path in paths where !unique.contains(path) { unique.append(path) }
        return unique.sorted { a, b in
            let locationA = location(of: a, home: home), locationB = location(of: b, home: home)
            if locationA != locationB { return locationA < locationB }
            if a.count != b.count { return a.count < b.count }
            return a < b
        }
    }

    /// Fasst Treffer mit gleichem Prüfwert zu einem zusammen – an der Stelle des besten Treffers, mit der bevorzugten
    /// Kopie vorne. `copies`: alle bekannten Pfade je Prüfwert (auch Kopien, die nicht unter den Treffern sind).
    /// Bereits gesammelte weitere Orte (z. B. Bilder ohne Inhalt, siehe `SearchService`) werden mit sortiert.
    static func collapse(
        _ results: [DocumentResult], hashes: [String: String], copies: [String: [String]],
        home: String = NSHomeDirectory()
    ) -> [DocumentResult] {
        var merged: [DocumentResult] = []
        var seen = Set<String>()
        for result in results {
            let hash = hashes[result.path]
            if let hash {
                guard seen.insert(hash).inserted else { continue }
            }
            let group = [result.path] + result.otherLocations + (hash.flatMap { copies[$0] } ?? [])
            let order = ordered(group, home: home)
            guard let preferred = order.first else { continue }
            // Gleicher Inhalt: Fundstellen bleiben gültig, nur der Pfad wechselt zur bevorzugten Kopie.
            var entry = DocumentResult(
                path: preferred, best: result.best, more: result.more, modified: result.modified, media: result.media,
                isTitleMatch: result.isTitleMatch, isNameMatch: result.isNameMatch,
                unsearchedContent: result.unsearchedContent
            )
            entry.otherLocations = Array(order.dropFirst())
            merged.append(entry)
        }
        return merged
    }
}
