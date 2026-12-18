import SwiftUI

struct DashboardView: View {
    @Environment(IndexingController.self) private var indexing

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                OllamaCard()
                IndexCard()
                FoldersCard()
                MediaLibrariesCard()
                if indexing.hasIssues {
                    IssuesCard()
                }
            }
            .padding(24)
            .frame(maxWidth: ContentWidth.reading, alignment: .leading)
            .frame(maxWidth: .infinity)
            .animation(.default, value: indexing.hasIssues)
        }
    }
}
