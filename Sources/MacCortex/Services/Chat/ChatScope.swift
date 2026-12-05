import Foundation

/// Worauf sich ein Chat stützt: alle Dokumente, bestimmte Ordner (samt Unterordnern) oder eine Mappe.
/// Gilt je Chat und ab der nächsten Frage; jede Frage merkt sich den Bereich, mit dem sie gestellt wurde.
enum ChatScope: Codable, Equatable, Hashable, Sendable {
    case all
    case folders([String])
    case collection(id: Int64, name: String)

    var isAll: Bool { self == .all }

    /// Kurzer Name für Chip und Hinweise: „Versicherungen“, „2 Ordner“, Mappenname.
    var title: String {
        switch self {
        case .all:
            String(localized: "All Documents")
        case .folders(let folders):
            folders.count == 1
                ? (folders[0] as NSString).lastPathComponent
                : String(localized: "\(folders.count) folders")
        case .collection(_, let name):
            name
        }
    }

    var systemImage: String {
        switch self {
        case .all: "books.vertical"
        case .folders: "folder"
        case .collection: "briefcase"
        }
    }

    /// Für den (deutschen) System-Prompt, z. B. „den Ordner ‚Steuer‘“ oder „die Mappe ‚Scrum‘“.
    var promptDescription: String? {
        switch self {
        case .all:
            nil
        case .folders(let folders):
            folders.count == 1
                ? "den Ordner „\((folders[0] as NSString).lastPathComponent)“"
                : "die Ordner " + folders.map { "„\(($0 as NSString).lastPathComponent)“" }.joined(separator: ", ")
        case .collection(_, let name):
            "die Mappe „\(name)“"
        }
    }

    /// „im Ordner ‚Steuer‘“, „in den Ordnern …“, „in der Mappe ‚Scrum‘“ – für die Antwort ohne Treffer im Prompt.
    var promptLocation: String? {
        switch self {
        case .all:
            nil
        case .folders(let folders):
            folders.count == 1
                ? "im Ordner „\((folders[0] as NSString).lastPathComponent)“"
                : "in den Ordnern " + folders.map { "„\(($0 as NSString).lastPathComponent)“" }.joined(separator: ", ")
        case .collection(_, let name):
            "in der Mappe „\(name)“"
        }
    }

    /// Ordnerpfade nach einem Umzug nachziehen – nil, wenn nichts betroffen ist.
    func remapped(_ remap: PathRemap) -> ChatScope? {
        guard case .folders(let folders) = self else { return nil }
        let mapped = folders.map { remap.mappedFolder($0) ?? $0 }
        return mapped == folders ? nil : .folders(mapped)
    }

    // MARK: Speichern

    var json: String? {
        guard !isAll, let data = try? JSONEncoder().encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Fehlt oder ist unlesbar: alle Dokumente.
    static func decode(_ json: String?) -> ChatScope {
        guard let json, let scope = try? JSONDecoder().decode(ChatScope.self, from: Data(json.utf8)) else { return .all }
        return scope
    }
}

/// Der Bereich, aufgelöst für die Suche: Ordner oder einzelne Dateien (Mappe). Beides leer = alle Dokumente.
struct ResolvedChatScope: Sendable, Equatable {
    let scope: ChatScope
    let folders: [String]
    let files: [String]
    private let fileSet: Set<String>

    init(scope: ChatScope = .all, folders: [String] = [], files: [String] = []) {
        self.scope = scope
        self.folders = folders.map(CollectionFolders.normalized)
        self.files = files
        fileSet = Set(files)
    }

    static let all = ResolvedChatScope()

    var isAll: Bool { scope.isAll }

    /// Liegt die Datei im Bereich?
    func contains(_ path: String) -> Bool {
        isAll || fileSet.contains(path) || CollectionFolders.isInside(path, folders)
    }
}
