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
    @State private var selection: SidebarItem? = .dashboard

    var body: some View {
        NavigationSplitView {
            List(SidebarItem.allCases, selection: $selection) { item in
                Label(item.title, systemImage: item.systemImage)
                    .tag(item)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            switch selection ?? .dashboard {
            case .dashboard:
                DashboardView()
            case .search:
                ContentUnavailableView(
                    "Semantische Suche",
                    systemImage: "magnifyingglass",
                    description: Text("Folgt in Etappe 3, sobald die ersten Dokumente indexiert sind.")
                )
            case .chat:
                ContentUnavailableView(
                    "Chat mit deinen Dokumenten",
                    systemImage: "bubble.left.and.text.bubble.right",
                    description: Text("Folgt in Etappe 4.")
                )
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ChatModelPicker()
                OllamaStatusBadge()
            }
        }
        .navigationTitle(selection?.title ?? "MacCortex")
    }
}
