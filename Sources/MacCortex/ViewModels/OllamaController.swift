import Foundation
import Observation

enum OllamaConnectionState: Equatable {
    case unknown
    case connected(version: String)
    case starting
    case unreachable
    case notInstalled

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var title: String {
        switch self {
        case .unknown: String(localized: "Checking Ollama …")
        case .connected: String(localized: "Ollama connected")
        case .starting: String(localized: "Starting Ollama …")
        case .unreachable: String(localized: "Ollama not reachable")
        case .notInstalled: String(localized: "Ollama not installed")
        }
    }
}

/// Hält Verbindungsstatus und Modell-Liste aktuell und startet Ollama bei Bedarf.
///
/// Regeln für den Autostart:
/// - beim App-Start und wenn der Nutzer eine Aktion auslöst, die Ollama braucht (`ensureRunning()`),
/// - nie durch die Hintergrund-Statusprüfung,
/// - nie, wenn die Adresse nicht auf diesen Mac zeigt oder der Schalter in den Einstellungen aus ist.
@MainActor
@Observable
final class OllamaController {
    private(set) var state: OllamaConnectionState = .unknown {
        didSet {
            if state.isConnected && !oldValue.isConnected { onConnected?() }
        }
    }
    private(set) var models: [OllamaModel] = []
    private(set) var lastError: String?

    var chatModels: [OllamaModel] { models.filter(\.isChatModel) }
    var embeddingModels: [OllamaModel] { models.filter(\.isEmbeddingModel) }

    var selectedChatModel: OllamaModel? { models.first { $0.name == settings.chatModel } }
    var selectedEmbeddingModel: OllamaModel? { models.first { $0.name == settings.embeddingModel } }

    var isPreferredEmbeddingModelMissing: Bool {
        state.isConnected && !models.contains { $0.matches(AppSettings.preferredEmbeddingModels[0]) }
    }

    var canLaunch: Bool { OllamaLauncher.isLocal(settings.ollamaBaseURL) }

    @ObservationIgnored let settings: AppSettings
    /// Ollama ist (wieder) erreichbar – z. B. um einen vorgemerkten Abgleich nachzuholen.
    @ObservationIgnored var onConnected: (@MainActor () -> Void)?
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var startTask: Task<Bool, Never>?
    @ObservationIgnored private let pollInterval: Duration = .seconds(5)
    @ObservationIgnored private let startupTimeout: Duration = .seconds(20)
    @ObservationIgnored private var contextLengths: [String: Int?] = [:]

    init(settings: AppSettings) {
        self.settings = settings
    }

    var service: OllamaService { OllamaService(baseURL: settings.ollamaBaseURL) }

    /// Modelle ohne eigene Kontextlänge bekommen 16k; Modelle mit fester Länge (z. B. „-64k“) nichts,
    /// damit Ollama ein bereits geladenes Modell nicht neu laden muss. Gemeinsam für Chat und Mappen.
    func contextLengthOverride(for model: String) async -> Int? {
        if contextLengths[model] == nil {
            contextLengths[model] = .some(try? await service.contextLength(of: model))
        }
        return (contextLengths[model] ?? nil) == nil ? 16_384 : nil
    }

    /// Bei Modellen, die „denken“ können, abschalten – das kostet nur Zeit.
    var thinkOption: Bool? { selectedChatModel?.supportsThinking == true ? false : nil }

    // MARK: Lebenszyklus

    /// Beim App-Start: einmal prüfen, ggf. starten, danach Status im Hintergrund beobachten.
    /// `allowLaunch: false` beim Start per Anmeldung – dann wird Ollama nur geprüft, nicht gestartet.
    func start(allowLaunch: Bool = true) async {
        guard monitorTask == nil else { return }
        if allowLaunch {
            _ = await ensureRunning()
        } else {
            await refreshStatus()
        }
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: self?.pollInterval ?? .seconds(5))
                guard let self else { return }
                await self.refreshStatus()
            }
        }
    }

    // MARK: Status

    /// Prüft nur den Status – startet Ollama niemals.
    func refreshStatus() async {
        guard state != .starting else { return }
        do {
            let version = try await service.version()
            let wasConnected = state.isConnected
            state = .connected(version: version)
            if !wasConnected || models.isEmpty {
                await reloadModels()
            }
        } catch {
            state = canLaunch && !OllamaLauncher.isInstalled ? .notInstalled : .unreachable
        }
    }

    func reloadModels() async {
        do {
            models = try await service.listModels()
            lastError = nil
            applyDefaultSelections()
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Stellt sicher, dass Ollama läuft. Startet die App, falls erlaubt und nötig.
    /// Für alle nutzergetriebenen Aktionen (Suche, Chat, Sync) aufrufen.
    @discardableResult
    func ensureRunning() async -> Bool {
        await refreshStatus()
        if state.isConnected { return true }
        guard settings.autoStartOllama, canLaunch else { return false }
        return await launchOllama()
    }

    /// Manueller Start über den Button – unabhängig vom Autostart-Schalter.
    @discardableResult
    func launchOllama() async -> Bool {
        if let startTask { return await startTask.value }
        let task = Task { await performLaunch() }
        startTask = task
        let result = await task.value
        startTask = nil
        return result
    }

    private func performLaunch() async -> Bool {
        guard canLaunch else {
            lastError = String(localized: "Automatic start is only possible for a local Ollama address.")
            return false
        }
        guard OllamaLauncher.isInstalled else {
            state = .notInstalled
            return false
        }

        state = .starting
        lastError = nil
        do {
            try await OllamaLauncher.launchInBackground()
        } catch {
            lastError = error.localizedDescription
            state = .unreachable
            return false
        }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: startupTimeout)
        while clock.now < deadline {
            if let version = try? await service.version(timeout: 1) {
                state = .connected(version: version)
                await reloadModels()
                return true
            }
            try? await Task.sleep(for: .milliseconds(500))
        }

        state = .unreachable
        lastError = String(localized: "Ollama didn’t respond in time after starting.")
        return false
    }

    // MARK: Modellauswahl

    private func applyDefaultSelections() {
        if !chatModels.contains(where: { $0.name == settings.chatModel }) {
            if let match = chatModels.first(where: { $0.matches(settings.chatModel) }) {
                settings.chatModel = match.name
            } else if let first = chatModels.first {
                settings.chatModel = first.name
            }
        }

        if !embeddingModels.contains(where: { $0.name == settings.embeddingModel }) {
            let candidates = [settings.embeddingModel] + AppSettings.preferredEmbeddingModels
            if let match = candidates.lazy.compactMap({ name in self.embeddingModels.first { $0.matches(name) } }).first {
                settings.embeddingModel = match.name
            } else if let first = embeddingModels.first {
                settings.embeddingModel = first.name
            }
        }
    }
}
