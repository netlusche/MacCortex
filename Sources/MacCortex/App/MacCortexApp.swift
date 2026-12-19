import AppKit
import SwiftUI

@main
struct MacCortexApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @State private var settings: AppSettings
    @State private var ollama: OllamaController
    @State private var indexing: IndexingController
    @State private var search: SearchController
    @State private var chat: ChatController
    @State private var collections: CollectionsController
    @State private var mediaCollections: MediaCollectionsController
    @State private var media: MediaController
    @State private var coordinator: AppCoordinator
    @State private var loginItem = LoginItem()
    @State private var largePreview = LargePreviewController()

    init() {
        // Tooltips nach 0,3 s statt nach der macOS-Vorgabe (≈ 1 s) – gilt nur für MacCortex.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 300])

        let settings = AppSettings()
        let ollama = OllamaController(settings: settings)
        let indexing = IndexingController(settings: settings, ollama: ollama)
        let search = SearchController(settings: settings, ollama: ollama, indexing: indexing)
        indexing.onIndexChanged = { [weak search] in search?.reloadIndex() }
        let media = MediaController(settings: settings, ollama: ollama, indexing: indexing)
        media.onIndexChanged = { [weak search] in search?.reloadIndex() }
        ollama.onConnected = { [weak indexing, weak media] in
            indexing?.ollamaDidConnect()
            media?.ollamaDidConnect()
        }
        // „Index neu aufbauen“: Medienabgleich vorher beenden, Steckbriefe danach wiederherstellen.
        indexing.onBeforeReset = { [weak media] in await media?.cancelAndWait() }
        indexing.onAfterReset = { [weak media] in media?.indexWasReset() }
        _media = State(initialValue: media)

        _settings = State(initialValue: settings)
        _ollama = State(initialValue: ollama)
        _indexing = State(initialValue: indexing)
        _search = State(initialValue: search)
        let chat = ChatController(settings: settings, ollama: ollama, indexing: indexing, search: search)
        let collections = CollectionsController(settings: settings, ollama: ollama, indexing: indexing, search: search)
        chat.collectionDocuments = { [weak collections] id in await collections?.chatDocuments(id) }
        indexing.onFilesMoved = { [weak chat, weak collections] remap in
            await collections?.applyMoves(remap)
            await chat?.applyMoves(remap)
        }
        _chat = State(initialValue: chat)
        _collections = State(initialValue: collections)
        _mediaCollections = State(initialValue: MediaCollectionsController(
            store: collections.store, indexing: indexing, settings: settings
        ))
        let coordinator = AppCoordinator(settings: settings, ollama: ollama, indexing: indexing, search: search, media: media)
        _coordinator = State(initialValue: coordinator)
        AppDelegate.coordinator = coordinator
    }

    var body: some Scene {
        Window("MacCortex", id: "main") {
            ContentView()
                .modifier(AppEnvironment(app: self))
        }
        .defaultSize(width: 980, height: 700)
        .windowToolbarStyle(.unified)

        MenuBarExtra {
            MenuBarContent()
                .modifier(AppEnvironment(app: self))
        } label: {
            MenuBarLabel()
                .modifier(AppEnvironment(app: self))
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView()
                .modifier(AppEnvironment(app: self))
        }
    }

    /// Alle Controller als Environment – für Fenster, Menüleiste und Einstellungen gleich.
    private struct AppEnvironment: ViewModifier {
        let app: MacCortexApp

        func body(content: Content) -> some View {
            content
                .environment(app.settings)
                .environment(app.ollama)
                .environment(app.indexing)
                .environment(app.search)
                .environment(app.chat)
                .environment(app.collections)
                .environment(app.mediaCollections)
                .environment(app.media)
                .environment(app.coordinator)
                .environment(app.loginItem)
                .environment(app.largePreview)
        }
    }
}
