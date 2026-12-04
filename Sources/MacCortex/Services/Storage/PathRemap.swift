import Foundation

/// Verschobene Dateien eines Abgleichs und die daraus abgeleiteten Ordner-Umzüge.
/// Mappen und Chats ziehen damit ihre gespeicherten Pfade nach.
struct PathRemap: Sendable, Equatable {
    /// Alter → neuer Pfad je Datei.
    var files: [String: String] = [:]
    /// Alter → neuer Ordner (ganz verschoben oder umbenannt); gilt samt Unterordnern.
    var folders: [String: String] = [:]

    var isEmpty: Bool { files.isEmpty && folders.isEmpty }

    /// Leitet Ordner-Umzüge aus den Datei-Umzügen ab. Als Ordner-Umzug zählt die oberste Ebene,
    /// deren alter Ordner verschwunden ist und deren neuer existiert – so wird aus
    /// `…/Eingang/Steuer 2024/a.pdf → …/Finanzen/Steuer 2024/a.pdf` nur dann „Eingang → Finanzen“,
    /// wenn `Eingang` wirklich weg ist, sonst „…/Eingang/Steuer 2024 → …/Finanzen/Steuer 2024“.
    init(files: [String: String], directoryExists: (String) -> Bool = PathRemap.directoryExists) {
        self.files = files
        var candidates: [String: String] = [:]
        var conflicting = Set<String>()
        for (old, new) in files {
            guard let pair = Self.folderMove(old: old, new: new, directoryExists: directoryExists) else { continue }
            if let known = candidates[pair.old], known != pair.new {
                conflicting.insert(pair.old)
            }
            candidates[pair.old] = pair.new
        }
        for old in conflicting { candidates[old] = nil }
        folders = candidates
    }

    init(files: [String: String], folders: [String: String]) {
        self.files = files
        self.folders = folders
    }

    /// Neuer Pfad einer Datei oder eines Ordners – nil, wenn er nicht betroffen ist.
    func mapped(_ path: String) -> String? {
        if let file = files[path] { return file }
        return mappedFolder(path)
    }

    /// Nur über die Ordner-Umzüge (für gespeicherte Ordner wie Suchbereiche); der längste passende gewinnt.
    func mappedFolder(_ path: String) -> String? {
        var best: (old: String, new: String)?
        for (old, new) in folders where path == old || path.hasPrefix(old + "/") {
            if best == nil || old.count > best!.old.count { best = (old, new) }
        }
        guard let best else { return nil }
        return best.new + path.dropFirst(best.old.count)
    }

    private static func folderMove(
        old: String, new: String, directoryExists: (String) -> Bool
    ) -> (old: String, new: String)? {
        var oldParts = old.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var newParts = new.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        // Gemeinsames Ende (Dateiname, gleich gebliebene Unterordner) abschneiden.
        var suffix: [String] = []
        while oldParts.count > 1, newParts.count > 1, oldParts.last == newParts.last {
            suffix.insert(oldParts.removeLast(), at: 0)
            newParts.removeLast()
        }
        // Dateiname anders → reine Umbenennung der Datei, kein Ordner-Umzug.
        guard !suffix.isEmpty else { return nil }

        // Von oben nach unten: erste Ebene, deren alter Ordner weg ist und deren neuer existiert.
        var oldFolder = oldParts.joined(separator: "/")
        var newFolder = newParts.joined(separator: "/")
        let deeper = suffix.dropLast() // die gleich gebliebenen Unterordner, ohne Dateiname
        var level = deeper.startIndex
        while true {
            if !oldFolder.isEmpty, !directoryExists(oldFolder), directoryExists(newFolder) {
                return (oldFolder, newFolder)
            }
            guard level < deeper.endIndex else { return nil }
            oldFolder += "/" + deeper[level]
            newFolder += "/" + deeper[level]
            level += 1
        }
    }

    static func directoryExists(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
