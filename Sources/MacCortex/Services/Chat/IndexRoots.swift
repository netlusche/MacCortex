import Foundation

/// Die eingelesenen Wurzelordner – für Ordnerpfade, wie man sie im Chat liest:
/// ab dem Wurzelordner und mit dessen Anzeigename („Documents/Finanzen/Versicherungen“, „iCloud Drive/…“).
struct IndexRoots: Sendable, Equatable {
    struct Root: Sendable, Equatable {
        /// Ohne abschließenden Schrägstrich.
        let path: String
        let name: String
    }

    let roots: [Root]

    init(_ roots: [Root]) {
        // Tiefere Wurzeln zuerst: Liegt eine Wurzel in einer anderen, gewinnt die nähere.
        self.roots = roots.sorted { $0.path.count > $1.path.count }
    }

    /// Eingeschaltete Ordner aus den Einstellungen. Gleiche Anzeigenamen (zwei „Documents“) werden
    /// durch den Pfad mit Tilde unterschieden.
    init(folders: [IndexedFolder]) {
        let enabled = folders.filter(\.isEnabled)
        let names = enabled.map(\.displayName)
        self.init(enabled.map { folder in
            let isAmbiguous = names.filter { $0 == folder.displayName }.count > 1
            return Root(
                path: CollectionFolders.normalized(folder.path),
                name: isAmbiguous ? folder.abbreviatedPath : folder.displayName
            )
        })
    }

    /// Anzeigenamen, alphabetisch – für den System-Prompt.
    var names: [String] { roots.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }

    /// Die Wurzel, in der ein Pfad liegt (oder die er selbst ist).
    func root(of path: String) -> Root? {
        roots.first { path == $0.path || path.hasPrefix($0.path + "/") }
    }

    /// Ordnerpfad ab der Wurzel, z. B. „Documents/Finanzen/Versicherungen“; außerhalb aller Wurzeln mit Tilde.
    func displayPath(ofFolder folder: String) -> String {
        let folder = CollectionFolders.normalized(folder)
        guard let root = root(of: folder) else { return (folder as NSString).abbreviatingWithTildeInPath }
        return root.name + folder.dropFirst(root.path.count)
    }

    /// Ordner, in dem eine Datei liegt – als Pfad ab der Wurzel.
    func displayFolder(ofFile path: String) -> String {
        displayPath(ofFolder: (path as NSString).deletingLastPathComponent)
    }
}
