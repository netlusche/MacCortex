import SwiftUI

/// Hinweis während eines großen Abgleichs: wie viele Dateien, dass es dauern kann, grobe Restzeit.
/// In der Suche mit eigenen Knöpfen; im Dashboard stehen Anhalten/Abbrechen schon darunter.
struct LargeSyncNotice: View {
    @Environment(IndexingController.self) private var indexing
    var showsControls = false

    var body: some View {
        if let total = indexing.largeSyncTotal {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "hourglass")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Large sync: \(total.formatted()) new or changed files")
                        .fontWeight(.semibold)
                    Text("This can take a while; search and chat use the previous state until then.")
                        .fixedSize(horizontal: false, vertical: true)
                    if let status {
                        Text(status)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Spacer(minLength: 8)
                if showsControls {
                    controls
                }
            }
            .font(.hint)
            .padding(10)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private var status: String? {
        if indexing.isPaused { return String(localized: "Paused") }
        return indexing.estimatedRemaining().map(SyncTimeEstimate.text(for:))
    }

    private var controls: some View {
        HStack {
            if indexing.isPaused {
                Button("Resume", systemImage: "play.fill") { indexing.resume() }
            } else {
                Button("Pause", systemImage: "pause.fill") { indexing.pause() }
            }
            Button("Cancel", role: .cancel) { indexing.cancel() }
        }
        .controlSize(.small)
    }
}
