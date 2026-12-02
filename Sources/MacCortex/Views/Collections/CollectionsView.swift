import SwiftUI

/// Mappen: Liste aller Mappen → Detail einer Mappe.
struct CollectionsView: View {
    @Environment(CollectionsController.self) private var collections
    @Environment(AppCoordinator.self) private var coordinator

    /// Beim Wechsel in einen anderen Bereich setzt SwiftUI den Pfad beim Abbau der Ansicht zurück –
    /// die geöffnete Mappe soll aber offen bleiben. Zurück (‹) passiert immer innerhalb von „Mappen“.
    private var path: Binding<[Int64]> {
        Binding(
            get: { collections.path },
            set: { newValue in
                guard coordinator.selection == .collections else { return }
                collections.path = newValue
            }
        )
    }

    var body: some View {
        NavigationStack(path: path) {
            CollectionListView()
                .navigationDestination(for: Int64.self) { id in
                    CollectionDetailView(id: id)
                }
        }
        .task { await collections.loadList() }
    }
}

private struct CollectionListView: View {
    @Environment(CollectionsController.self) private var collections
    @State private var showsCreate = false
    @State private var editing: DocumentCollection?
    @State private var deleting: DocumentCollection?
    @State private var exporting: DocumentCollection?

    var body: some View {
        content
            .navigationTitle("Mappen")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showsCreate = true
                    } label: {
                        Label("Neue Themenmappe", systemImage: "plus")
                    }
                    .help("Neue Themenmappe (⌘N)")
                    .keyboardShortcut("n", modifiers: .command)
                }
            }
            .sheet(isPresented: $showsCreate) {
                CollectionEditorSheet(mode: .create) { name, topic in
                    Task { await collections.create(name: name, topic: topic) }
                }
            }
            .sheet(item: $editing) { collection in
                CollectionEditorSheet(mode: .edit, initialName: collection.name, initialTopic: collection.topic) { name, topic in
                    Task { await collections.update(collection.id, name: name, topic: topic) }
                }
            }
            .sheet(item: $exporting) { collection in
                CollectionExportSheet(collectionID: collection.id, name: collection.name)
            }
            .collectionDeleteConfirmation(item: $deleting) { collection in
                Task { await collections.delete(collection.id) }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let error = collections.loadError {
            ContentUnavailableView("Mappen konnten nicht geladen werden", systemImage: "exclamationmark.triangle", description: Text(error))
        } else if !collections.isLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if collections.summaries.isEmpty {
            ContentUnavailableView {
                Label("Noch keine Mappen", systemImage: "briefcase")
            } description: {
                Text("Eine Mappe sammelt Dokumente zu einem Thema, z. B. „Agiles Projektmanagement“. MacCortex schlägt passende Dateien vor, du entscheidest, was hineinkommt – und kannst die Mappe später jederzeit aktualisieren.")
            } actions: {
                Button("Neue Themenmappe") { showsCreate = true }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            List(collections.summaries) { summary in
                // „⋯“ steht neben dem Link, nicht darin – sonst gilt die ganze Zeile für VoiceOver als Menü-Knopf.
                HStack(spacing: 10) {
                    NavigationLink(value: summary.id) {
                        CollectionSummaryRow(summary: summary, isSearching: collections.isSearching(summary.id))
                    }
                    Menu {
                        actions(for: summary)
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Aktualisieren, bearbeiten, exportieren oder löschen")
                    .accessibilityLabel("Aktionen für „\(summary.collection.name)“")
                }
                .contextMenu { actions(for: summary) }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            // Wie Startseite und Mappen-Übersicht: begrenzte Breite, damit „⋯“ nah am Namen bleibt.
            .frame(maxWidth: ContentWidth.reading)
            .frame(maxWidth: .infinity)
        }
    }

    /// Dieselben Aktionen im „⋯“-Menü der Zeile und im Rechtsklick-Menü.
    @ViewBuilder
    private func actions(for summary: CollectionSummary) -> some View {
        Button("Aktualisieren") { collections.refresh(summary.id) }
            .disabled(collections.isSearching(summary.id))
        Button("Bearbeiten …") { editing = summary.collection }
        Button("Exportieren …") { exporting = summary.collection }
            .disabled(summary.acceptedCount == 0)
        Divider()
        Button("Löschen …", role: .destructive) { deleting = summary.collection }
    }
}

private struct CollectionSummaryRow: View {
    let summary: CollectionSummary
    let isSearching: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "folder.fill")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(summary.collection.name)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if isSearching {
                        ProgressView()
                            .controlSize(.small)
                    } else if summary.newCount > 0 {
                        NewBadge(text: summary.newCount == 1 ? "1 neu" : "\(summary.newCount) neu")
                            .help("Neue passende Dokumente seit der letzten Aktualisierung")
                    }
                }
                Text(summary.collection.topic)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 6)
    }

    private var details: String {
        var parts = [summary.acceptedCount == 1 ? "1 Dokument" : "\(summary.acceptedCount) Dokumente"]
        if summary.suggestedCount > 0 {
            parts.append(summary.suggestedCount == 1 ? "1 Vorschlag" : "\(summary.suggestedCount) Vorschläge")
        }
        if let date = summary.collection.lastRefresh {
            parts.append("aktualisiert " + date.formatted(.relative(presentation: .named)))
        }
        return parts.joined(separator: " · ")
    }
}

/// Kleine Plakette für neue Vorschläge.
struct NewBadge: View {
    var text = "neu"

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(.white)
            .background(Capsule().fill(Color.accentColor))
    }
}

extension View {
    /// Rückfrage vor dem Löschen einer Mappe – die Dateien selbst bleiben unberührt.
    func collectionDeleteConfirmation(
        item: Binding<DocumentCollection?>,
        onDelete: @escaping (DocumentCollection) -> Void
    ) -> some View {
        confirmationDialog(
            "„\(item.wrappedValue?.name ?? "")“ löschen?",
            isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
            presenting: item.wrappedValue
        ) { collection in
            Button("Mappe löschen", role: .destructive) { onDelete(collection) }
        } message: { _ in
            Text("Die Mappe und deine Auswahl werden gelöscht. Deine Dateien bleiben unverändert.")
        }
    }
}
