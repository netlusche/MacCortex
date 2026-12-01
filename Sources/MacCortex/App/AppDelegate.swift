import AppKit
import CoreServices

/// Wie wurde die App gestartet? Beim Start als Anmeldeobjekt bleibt MacCortex still:
/// kein Fenster, kein Ollama-Start, Sync nur wenn Ollama ohnehin läuft.
@MainActor
enum LaunchContext {
    private(set) static var isLoginLaunch = false

    /// Wertet das „Open Application“-Event aus, das macOS beim Start mitschickt.
    static func detect() {
        guard !isLoginLaunch, let event = NSAppleEventManager.shared().currentAppleEvent else { return }
        isLoginLaunch = isLoginItemEvent(event)
    }

    static func isLoginItemEvent(_ event: NSAppleEventDescriptor) -> Bool {
        event.eventID == AEEventID(kAEOpenApplication)
            && event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Wird in `MacCortexApp.init` gesetzt – also bevor macOS die Start-Ereignisse schickt.
    @MainActor static var coordinator: AppCoordinator?
    @MainActor private var coordinator: AppCoordinator? { Self.coordinator }

    func applicationWillFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            LaunchContext.detect()
            coordinator?.applyDockPolicy()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            LaunchContext.detect()
            if LaunchContext.isLoginLaunch {
                // Verhindert, dass das Hauptfenster kurz aufblitzt; es wird gleich geschlossen.
                NSApp.hide(nil)
            }
            coordinator?.didFinishLaunching()
        }
    }

    /// Fenster schließen beendet die App nicht – Menüleiste und Hotkey bleiben aktiv.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Klick auf das Dock-Symbol ohne offenes Fenster.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            MainActor.assumeIsolated { coordinator?.show(.dashboard) }
        }
        return true
    }
}
