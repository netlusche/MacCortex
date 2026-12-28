import SwiftUI

struct IssuesCard: View {
    @Environment(IndexingController.self) private var indexing

    var body: some View {
        DashboardCard(title: "Notices", systemImage: "exclamationmark.bubble") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(IndexingController.issueStatuses, id: \.self) { status in
                    if let files = indexing.issues[status], !files.isEmpty {
                        IssueGroup(status: status, files: files)
                    }
                }
            }
        }
    }
}

private struct IssueGroup: View {
    @Environment(IndexingController.self) private var indexing
    @State private var isExpanded = false

    let status: FileStatus
    let files: [FileRecord]

    private static let visibleLimit = 50

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(files.prefix(Self.visibleLimit), id: \.path) { file in
                    Button {
                        indexing.revealInFinder(file.path)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(URL(fileURLWithPath: file.path).lastPathComponent)
                                .lineLimit(1)
                            Text(file.error ?? (file.path as NSString).abbreviatingWithTildeInPath)
                                .font(.detail)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Show in Finder")
                }
                if files.count > Self.visibleLimit {
                    Text("… and \(files.count - Self.visibleLimit) more")
                        .font(.detail)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 4)
            .padding(.top, 4)
        } label: {
            HStack {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
                    .frame(width: 18)
                Text(status.title)
                Text("\(files.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
                Text(explanation)
                    .font(.detail)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var symbol: String {
        switch status {
        case .failed: "xmark.circle"
        case .noText: "doc.text.magnifyingglass"
        case .cloudOnly: "icloud.and.arrow.down"
        case .tooLarge: "externaldrive.badge.exclamationmark"
        case .indexed: "checkmark.circle"
        case .nameOnly: "textformat"
        }
    }

    private var tint: Color {
        status == .failed ? .red : .secondary
    }

    private var explanation: String {
        switch status {
        case .failed: String(localized: "Could not be read")
        case .noText: String(localized: "Empty or only images/scans")
        case .cloudOnly: String(localized: "Not downloaded – skipped")
        case .tooLarge: String(localized: "Above the size limit")
        case .indexed, .nameOnly: ""
        }
    }
}
