import SwiftUI

struct DashboardView: View {
    @Environment(IndexingController.self) private var indexing

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                OllamaCard()
                IndexCard()
                FoldersCard()
                if indexing.hasIssues {
                    IssuesCard()
                }
            }
            .padding(24)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.default, value: indexing.hasIssues)
        }
    }
}
