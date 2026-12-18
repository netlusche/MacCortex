import AppKit
import Observation
import SwiftUI

/// Navigation, Fenster und globaler Hotkey an einer Stelle.
@MainActor
@Observable
final class AppCoordinator {
    var selection: SidebarItem? = .dashboard
    /// Wird hochgezählt, wenn das Suchfeld fokussiert und markiert werden soll.
    private(set) var searchFocusRequest = 0
    private(set) var hotKeyRegistered = true

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let ollama: OllamaController
    @ObservationIgnored private let indexing: IndexingController
    @ObservationIgnored private let search: SearchController
    @ObservationIgnored private let media: MediaController
    @ObservationIgnored private var openMainWindow: (() -> Void)?
    @ObservationIgnored private var suppressInitialWindow = true
    @ObservationIgnored private var started = false

    init(
        settings: AppSettings, ollama: OllamaController, indexing: IndexingController,
        search: SearchController, media: MediaController
    ) {
        self.settings = settings
        self.ollama = ollama
        self.indexing = indexing
        self.search = search
        self.media = media
    }

    // MARK: Start

    func didFinishLaunching() {
        applyDockPolicy()
        applyHotKey()
        HotKeyManager.shared.onPress = { [weak self] in self?.toggleFromHotKey() }
        Task.detached(priority: .utility) { CollectionsController.removeTemporaryFiles() }

        // Ohne Fenster (Anmeldung) startet niemand `ContentView.task` – daher hier.
        if LaunchContext.isLoginLaunch { startServices() }
    }

    /// Einmalig: Index laden, Ollama prüfen, ggf. synchronisieren.
    /// Beim Start per Anmeldung wird Ollama nicht gestartet und nur synchronisiert, wenn es schon läuft.
    func startServices() {
        guard !started else { return }
        started = true
        let isLoginLaunch = LaunchContext.isLoginLaunch
        Task {
            search.reloadIndex()
            await ollama.start(allowLaunch: !isLoginLaunch)
            await indexing.start(allowOllamaLaunch: !isLoginLaunch)
            await media.start(allowOllamaLaunch: !isLoginLaunch)
        }
    }

    /// Von `ContentView` aufgerufen: merkt sich die Aktion zum Öffnen des Fensters
    /// und schließt das Fenster sofort wieder, wenn die App per Anmeldung gestartet wurde.
    func mainWindowAppeared(open: @escaping () -> Void, dismiss: () -> Void) {
        openMainWindow = open
        guard suppressInitialWindow else { return }
        suppressInitialWindow = false
        if LaunchContext.isLoginLaunch { dismiss() }
    }

    func registerOpenWindow(_ open: @escaping () -> Void) {
        if openMainWindow == nil { openMainWindow = open }
    }

    // MARK: Fenster & Navigation

    func show(_ item: SidebarItem) {
        selection = item
        bringToFront()
        if item == .search { searchFocusRequest += 1 }
    }

    /// ⌥Space: holt die Suche nach vorne – oder blendet MacCortex aus, wenn es schon vorne ist.
    func toggleFromHotKey() {
        if NSApp.isActive, let key = NSApp.keyWindow, key.isVisible, key.canBecomeMain {
            NSApp.hide(nil)
        } else {
            show(.search)
        }
    }

    private func bringToFront() {
        NSApp.unhide(nil)
        openMainWindow?()
        NSApp.activate()
    }

    // MARK: Einstellungen anwenden

    func applyHotKey() {
        hotKeyRegistered = HotKeyManager.shared.register(settings.hotKey)
    }

    func applyDockPolicy() {
        NSApp.setActivationPolicy(settings.showInDock ? .regular : .accessory)
    }
}
