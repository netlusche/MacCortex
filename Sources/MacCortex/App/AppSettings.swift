import Foundation
import Observation

/// Ein zu indexierender Ordner.
struct IndexedFolder: Codable, Hashable, Identifiable, Sendable {
    var path: String
    var isEnabled: Bool

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    var displayName: String {
        path.hasSuffix("com~apple~CloudDocs") ? "iCloud Drive" : url.lastPathComponent
    }

    var abbreviatedPath: String { (path as NSString).abbreviatingWithTildeInPath }

    var isReachable: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

/// Persistente Einstellungen (UserDefaults).
@MainActor
@Observable
final class AppSettings {
    static let preferredEmbeddingModels = ["bge-m3", "nomic-embed-text", "mxbai-embed-large"]

    /// `~/Documents` und iCloud Drive – anfangs ausgeschaltet, damit kein riesiger Erst-Sync startet.
    static var defaultFolders: [IndexedFolder] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            IndexedFolder(path: home.appending(path: "Documents").path, isEnabled: false),
            IndexedFolder(path: home.appending(path: "Library/Mobile Documents/com~apple~CloudDocs").path, isEnabled: false)
        ]
    }

    private enum Key {
        static let ollamaBaseURL = "ollamaBaseURL"
        static let autoStartOllama = "autoStartOllama"
        static let chatModel = "chatModel"
        static let embeddingModel = "embeddingModel"
        static let folders = "indexedFolders"
        static let excludedFolderNames = "excludedFolderNames"
        static let maxFileSizeMB = "maxFileSizeMB"
        static let recognizeImageText = "recognizeImageText"
        static let hotKey = "hotKey"
        static let showInDock = "showInDock"
        static let saveChats = "saveChats"
        static let autoSync = "autoSync"
        static let recentChatScopes = "recentChatScopes"
        static let filmVersionPreference = "filmVersionPreference"
        static let tmdbEnabled = "tmdbEnabled"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var ollamaBaseURLString: String {
        didSet { defaults.set(ollamaBaseURLString, forKey: Key.ollamaBaseURL) }
    }

    var autoStartOllama: Bool {
        didSet { defaults.set(autoStartOllama, forKey: Key.autoStartOllama) }
    }

    var chatModel: String {
        didSet { defaults.set(chatModel, forKey: Key.chatModel) }
    }

    var embeddingModel: String {
        didSet { defaults.set(embeddingModel, forKey: Key.embeddingModel) }
    }

    var folders: [IndexedFolder] {
        didSet { defaults.set(try? JSONEncoder().encode(folders), forKey: Key.folders) }
    }

    var excludedFolderNames: [String] {
        didSet { defaults.set(excludedFolderNames, forKey: Key.excludedFolderNames) }
    }

    var maxFileSizeMB: Int {
        didSet { defaults.set(maxFileSizeMB, forKey: Key.maxFileSizeMB) }
    }

    /// Text in Bilddateien per Texterkennung lesen; aus: Bilder sind nur über ihren Namen auffindbar.
    var recognizeImageText: Bool {
        didSet { defaults.set(recognizeImageText, forKey: Key.recognizeImageText) }
    }

    var hotKey: HotKeyShortcut {
        didSet { defaults.set(hotKey.rawValue, forKey: Key.hotKey) }
    }

    var showInDock: Bool {
        didSet { defaults.set(showInDock, forKey: Key.showInDock) }
    }

    /// Aus: Fragen und Antworten werden nicht mehr gespeichert; vorhandene Chats bleiben.
    var saveChats: Bool {
        didSet { defaults.set(saveChats, forKey: Key.saveChats) }
    }

    /// Änderungen in den eingelesenen Ordnern im laufenden Betrieb erkennen und abgleichen.
    var autoSync: Bool {
        didSet { defaults.set(autoSync, forKey: Key.autoSync) }
    }

    /// Zuletzt gewählte Bereiche im Chat (Ordner, Mappen) – neueste zuerst, höchstens `recentChatScopeLimit`.
    var recentChatScopes: [ChatScope] {
        didSet { defaults.set(try? JSONEncoder().encode(recentChatScopes), forKey: Key.recentChatScopes) }
    }
    static let recentChatScopeLimit = 5

    /// Filmangaben von TMDb laden (Schlüssel im Schlüsselbund). Aus: Es geht nichts ins Internet.
    var tmdbEnabled: Bool {
        didSet { defaults.set(tmdbEnabled, forKey: Key.tmdbEnabled) }
    }

    /// Welche Filmfassung zuerst steht und abgespielt wird (Mediatheken).
    var filmVersionPreference: FilmVersionPreference {
        didSet { defaults.set(filmVersionPreference.rawValue, forKey: Key.filmVersionPreference) }
    }

    /// Merkt sich einen gewählten Bereich ganz vorn in der Liste der zuletzt benutzten.
    func rememberChatScope(_ scope: ChatScope) {
        guard !scope.isAll else { return }
        recentChatScopes = Array(([scope] + recentChatScopes.filter { $0 != scope }).prefix(Self.recentChatScopeLimit))
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ollamaBaseURLString = defaults.string(forKey: Key.ollamaBaseURL) ?? OllamaService.defaultBaseURL.absoluteString
        autoStartOllama = defaults.object(forKey: Key.autoStartOllama) as? Bool ?? true
        chatModel = defaults.string(forKey: Key.chatModel) ?? ""
        embeddingModel = defaults.string(forKey: Key.embeddingModel) ?? Self.preferredEmbeddingModels[0]
        folders = defaults.data(forKey: Key.folders).flatMap { try? JSONDecoder().decode([IndexedFolder].self, from: $0) }
            ?? Self.defaultFolders
        excludedFolderNames = defaults.stringArray(forKey: Key.excludedFolderNames)
            ?? ScanConfiguration.defaultExcludedFolderNames.sorted()
        let storedSize = defaults.integer(forKey: Key.maxFileSizeMB)
        maxFileSizeMB = storedSize > 0 ? storedSize : Int(ScanConfiguration.defaultMaxFileSize / 1_048_576)
        recognizeImageText = defaults.object(forKey: Key.recognizeImageText) as? Bool ?? true
        hotKey = defaults.string(forKey: Key.hotKey).flatMap(HotKeyShortcut.init(rawValue:)) ?? .default
        showInDock = defaults.object(forKey: Key.showInDock) as? Bool ?? true
        saveChats = defaults.object(forKey: Key.saveChats) as? Bool ?? true
        autoSync = defaults.object(forKey: Key.autoSync) as? Bool ?? true
        recentChatScopes = defaults.data(forKey: Key.recentChatScopes)
            .flatMap { try? JSONDecoder().decode([ChatScope].self, from: $0) } ?? []
        tmdbEnabled = defaults.bool(forKey: Key.tmdbEnabled)
        filmVersionPreference = defaults.string(forKey: Key.filmVersionPreference)
            .flatMap(FilmVersionPreference.init(rawValue:)) ?? .original
    }

    /// Gültige Basis-URL; fällt bei Tippfehlern auf `http://localhost:11434` zurück.
    var ollamaBaseURL: URL {
        let trimmed = ollamaBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host() != nil
        else { return OllamaService.defaultBaseURL }
        return url
    }

    var hasEnabledFolders: Bool { folders.contains(where: \.isEnabled) }

    var scanConfiguration: ScanConfiguration {
        ScanConfiguration(
            roots: folders.filter(\.isEnabled).map(\.url),
            excludedFolderNames: Set(excludedFolderNames),
            maxFileSize: Int64(maxFileSizeMB) * 1_048_576,
            recognizeImageText: recognizeImageText
        )
    }

    // MARK: Ordner

    /// Fügt einen Ordner hinzu bzw. schaltet einen vorhandenen ein. Gibt `true` zurück, wenn sich etwas geändert hat.
    @discardableResult
    func addFolder(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        if let index = folders.firstIndex(where: { $0.path == path }) {
            guard !folders[index].isEnabled else { return false }
            folders[index].isEnabled = true
        } else {
            folders.append(IndexedFolder(path: path, isEnabled: true))
        }
        return true
    }

    func setFolder(_ folder: IndexedFolder, enabled: Bool) {
        guard let index = folders.firstIndex(where: { $0.path == folder.path }) else { return }
        folders[index].isEnabled = enabled
    }

    func removeFolder(_ folder: IndexedFolder) {
        folders.removeAll { $0.path == folder.path }
    }
}
