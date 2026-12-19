import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case dashboard, search, chat, collections, mediaCollections

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: String(localized: "Overview")
        case .search: String(localized: "Search")
        case .chat: String(localized: "Chat")
        case .collections: String(localized: "Collections")
        case .mediaCollections: String(localized: "Media Collections")
        }
    }

    var systemImage: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .search: "magnifyingglass"
        case .chat: "bubble.left.and.text.bubble.right"
        case .collections: "briefcase"
        case .mediaCollections: "rectangle.stack"
        }
    }
}

struct ContentView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(ChatController.self) private var chat
    @Environment(CollectionsController.self) private var collections
    @Environment(MediaCollectionsController.self) private var mediaCollections
    @Environment(LargePreviewController.self) private var largePreview
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        @Bindable var coordinator = coordinator
        let selection = coordinator.selection

        NavigationSplitView {
            List(SidebarItem.allCases, selection: $coordinator.selection) { item in
                // Eigener Knopf je Zeile: So lässt sich ein erneuter Klick auf den schon gewählten Bereich erkennen.
                Button {
                    sidebarItemClicked(item)
                } label: {
                    Label(item.title, systemImage: item.systemImage)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            switch selection ?? .dashboard {
            case .dashboard:
                DashboardView()
            case .search:
                SearchView(onShowDashboard: { coordinator.selection = .dashboard })
            case .chat:
                ChatView(onShowDashboard: { coordinator.selection = .dashboard })
            case .collections:
                CollectionsView()
            case .mediaCollections:
                MediaCollectionsView()
            }
        }
        .overlay { LargePreviewOverlay() }
        // Name einer neuen Mediensammlung – auch aus dem Menü „Zu einer Mediensammlung hinzufügen“ heraus.
        .sheet(item: Bindable(mediaCollections).namePrompt) { prompt in
            MediaCollectionNameSheet(prompt: prompt) { name in
                Task { await mediaCollections.submitName(name, for: prompt) }
            }
        }
        .onChange(of: selection) { largePreview.close() }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ChatModelPicker()
                OllamaStatusBadge()
            }
        }
        .navigationTitle(selection?.title ?? "MacCortex")
        .onOpenURL { url in
            // Quellenverweise aus dem Chat, die über macOS ankommen (z. B. per VoiceOver aktiviert).
            if chat.handleOpenedURL(url) { coordinator.selection = .chat }
        }
        .onAppear {
            coordinator.mainWindowAppeared(
                open: { openWindow(id: "main") },
                dismiss: { dismissWindow(id: "main") }
            )
            coordinator.startServices()
            // Für die Häkchen im Menü „Zu einer Mediensammlung hinzufügen“.
            Task { await mediaCollections.loadList() }
        }
    }

    /// Erneuter Klick auf „Mappen“ führt zur Mappen-Liste. Beim Wechsel aus einem anderen Bereich
    /// bleibt die zuletzt geöffnete Mappe offen.
    private func sidebarItemClicked(_ item: SidebarItem) {
        if item == .collections, coordinator.selection == .collections {
            collections.path = []
        }
        if item == .mediaCollections, coordinator.selection == .mediaCollections {
            mediaCollections.path = []
        }
        coordinator.selection = item
    }
}
