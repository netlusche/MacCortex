import AppKit
import Foundation

/// Sprache der Oberfläche. Standard ist die Systemsprache; in den Einstellungen lässt sie sich
/// für MacCortex festlegen. Gespeichert wird das wie bei der Sprachwahl je App in den
/// Systemeinstellungen: als `AppleLanguages` nur in MacCortex' eigenen Einstellungen.
/// macOS wertet das beim Start aus – eine Änderung wirkt deshalb erst nach einem Neustart.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case german = "de"

    static let supported = ["en", "de"]
    private static let key = "AppleLanguages"

    var id: String { rawValue }

    /// Sprachnamen in der jeweils eigenen Sprache – wie in den Systemeinstellungen.
    var title: String {
        switch self {
        case .system: String(localized: "System Language")
        case .english: "English"
        case .german: "Deutsch"
        }
    }

    /// Die in MacCortex festgelegte Sprache (nicht die globale Systemvorgabe).
    static var stored: AppLanguage {
        guard let domain = Bundle.main.bundleIdentifier,
              let languages = UserDefaults.standard.persistentDomain(forName: domain)?[key] as? [String],
              let first = languages.first
        else { return .system }
        return Bundle.preferredLocalizations(from: supported, forPreferences: [first]).first
            .flatMap(AppLanguage.init(rawValue:)) ?? .system
    }

    static func store(_ language: AppLanguage) {
        if language == .system {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set([language.rawValue], forKey: key)
        }
    }

    /// Sprache, in der MacCortex gerade läuft („en“ oder „de“).
    static var running: String {
        Bundle.main.preferredLocalizations.first ?? "en"
    }

    /// Sprache, in der MacCortex mit dieser Wahl starten würde.
    var effectiveLocalization: String {
        if self != .system { return rawValue }
        let global = CFPreferencesCopyValue(
            Self.key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost
        ) as? [String] ?? Locale.preferredLanguages
        return Bundle.preferredLocalizations(from: Self.supported, forPreferences: global).first ?? "en"
    }

    /// Beendet MacCortex und startet es neu. Ein kleiner Shell-Prozess wartet, bis die App
    /// wirklich beendet ist (höchstens 20 s), und öffnet sie dann wieder.
    @MainActor
    static func relaunch() {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        for _ in $(seq 100); do
          kill -0 \(pid) 2>/dev/null || { /usr/bin/open "$0"; exit 0; }
          sleep 0.2
        done
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, Bundle.main.bundlePath]
        do {
            try process.run()
        } catch {
            return
        }
        NSApp.terminate(nil)
    }
}
