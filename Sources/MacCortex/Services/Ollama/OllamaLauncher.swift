import AppKit
import CoreServices

/// Startet die Ollama-Desktop-App – entspricht `open -a Ollama`, aber im Hintergrund.
/// Beendet Ollama nie; das bleibt Aufgabe des Nutzers (z. B. `ai-off`).
@MainActor
enum OllamaLauncher {
    static let bundleIdentifier = "com.electron.ollama"
    private static let fallbackPath = "/Applications/Ollama.app"

    enum LaunchError: LocalizedError {
        case notInstalled

        var errorDescription: String? {
            String(localized: "The Ollama app was not found. Install it, for example with “brew install --cask ollama-app”.")
        }
    }

    static func applicationURL() -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return url
        }
        let fallback = URL(fileURLWithPath: fallbackPath)
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }

    static var isInstalled: Bool { applicationURL() != nil }

    /// Ein Autostart ergibt nur Sinn, wenn die konfigurierte Adresse auf diesen Mac zeigt.
    static func isLocal(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    static func launchInBackground() async throws {
        guard let url = applicationURL() else { throw LaunchError.notInstalled }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        // Ollama.app öffnet sein Chat-Fenster nur bei einem normalen Start („open -a“),
        // nicht beim Start als Anmeldeobjekt. Wir starten es daher wie beim Anmelden.
        configuration.appleEvent = loginItemOpenEvent()
        // Sicherheitsnetz, falls eine künftige Ollama-Version das ignoriert.
        configuration.hides = true

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    /// „Open Application“-Event mit der Markierung, die macOS auch Anmeldeobjekten mitgibt.
    private static func loginItemOpenEvent() -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEOpenApplication),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setParam(
            NSAppleEventDescriptor(enumCode: OSType(keyAELaunchedAsLogInItem)),
            forKeyword: AEKeyword(keyAEPropData)
        )
        return event
    }
}
