import Foundation
import Observation

/// Persistente Einstellungen (UserDefaults).
@MainActor
@Observable
final class AppSettings {
    static let preferredEmbeddingModels = ["bge-m3", "nomic-embed-text", "mxbai-embed-large"]

    private enum Key {
        static let ollamaBaseURL = "ollamaBaseURL"
        static let autoStartOllama = "autoStartOllama"
        static let chatModel = "chatModel"
        static let embeddingModel = "embeddingModel"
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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ollamaBaseURLString = defaults.string(forKey: Key.ollamaBaseURL) ?? OllamaService.defaultBaseURL.absoluteString
        autoStartOllama = defaults.object(forKey: Key.autoStartOllama) as? Bool ?? true
        chatModel = defaults.string(forKey: Key.chatModel) ?? ""
        embeddingModel = defaults.string(forKey: Key.embeddingModel) ?? Self.preferredEmbeddingModels[0]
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
}
