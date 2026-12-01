import SwiftUI

enum SidebarItem: String, CaseIterable, Identifiable {
    case dashboard, search, chat

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: "Übersicht"
        case .search: "Suche"
        case .chat: "Chat"
        }
    }

    var systemImage: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .search: "magnifyingglass"
        case .chat: "bubble.left.and.text.bubble.right"
        }
    }
}

struct ContentView: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(ChatController.self) private var chat
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        @Bindable var coordinator = coordinator
        let selection = coordinator.selection

        NavigationSplitView {
            List(SidebarItem.allCases, selection: $coordinator.selection) { item in
                Label(item.title, systemImage: item.systemImage)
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
            }
        }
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
        }
    }
}
