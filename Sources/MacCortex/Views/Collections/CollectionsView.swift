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
    @State private var showsCreateEmergency = false
    @State private var editing: TopicEditing?
    @State private var editingEmergency: EmergencyEditing?
    @State private var deleting: DocumentCollection?
    @State private var exporting: DocumentCollection?

    var body: some View {
        content
            .navigationTitle("Mappen")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Neue Themenmappe …") { showsCreate = true }
                            .keyboardShortcut("n", modifiers: .command)
                        Button("Neue Notfallmappe …") { showsCreateEmergency = true }
                    } label: {
                        Label("Neue Mappe", systemImage: "plus")
                    }
                    .menuIndicator(.hidden)
                    .help("Neue Themenmappe (⌘N) oder Notfallmappe")
                }
            }
            .sheet(isPresented: $showsCreateEmergency) {
                EmergencyCollectionSheet(mode: .create) { name, categories, folders in
                    Task { await collections.createEmergency(name: name, categories: categories, searchFolders: folders) }
                }
            }
            .sheet(item: $editingEmergency) { editing in
                EmergencyCollectionSheet(
                    mode: .edit, initialName: editing.collection.name, initialCategories: editing.categories,
                    initialSearchFolders: editing.searchFolders
                ) { name, categories, folders in
                    Task {
                        await collections.updateEmergency(
                            editing.collection.id, name: name, categories: categories, searchFolders: folders
                        )
                    }
                }
            }
            .sheet(isPresented: $showsCreate) {
                CollectionEditorSheet(mode: .create) { name, topic, folders in
                    Task { await collections.create(name: name, topic: topic, searchFolders: folders) }
                }
            }
            .sheet(item: $editing) { editing in
                CollectionEditorSheet(
                    mode: .edit, initialName: editing.collection.name, initialTopic: editing.collection.topic,
                    initialSearchFolders: editing.searchFolders
                ) { name, topic, folders in
                    Task {
                        await collections.update(editing.collection.id, name: name, topic: topic, searchFolders: folders)
                    }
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
                Text("Eine Mappe sammelt Dokumente zu einem Thema, z. B. „Agiles Projektmanagement“ – oder als Notfallmappe deine wichtigsten persönlichen Unterlagen. MacCortex schlägt passende Dateien vor, du entscheidest, was hineinkommt – und kannst die Mappe später jederzeit aktualisieren.")
            } actions: {
                HStack {
                    Button("Neue Themenmappe") { showsCreate = true }
                        .buttonStyle(.borderedProminent)
                    Button("Neue Notfallmappe") { showsCreateEmergency = true }
                }
            }
        } else {
            List(collections.summaries) { summary in
                // „⋯“ steht neben dem Link, nicht darin – sonst gilt die ganze Zeile für VoiceOver als Menü-Knopf.
                HStack(spacing: 10) {
                    // Knopf statt NavigationLink: Die Liste merkt sich sonst die zuletzt geöffnete Zeile,
                    // und nach „Zurück“ lässt sich genau diese Mappe nicht erneut öffnen.
                    Button {
                        collections.path = [summary.id]
                    } label: {
                        CollectionSummaryRow(summary: summary, isSearching: collections.isSearching(summary.id))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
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
        Button("Bearbeiten …") {
            let collection = summary.collection
            Task {
                let folders = await collections.loadSearchFolders(collection.id)
                if collection.kind == .emergency {
                    editingEmergency = EmergencyEditing(
                        collection: collection, categories: await collections.loadCategories(collection.id),
                        searchFolders: folders
                    )
                } else {
                    editing = TopicEditing(collection: collection, searchFolders: folders)
                }
            }
        }
        // Notfallmappe: Export mit Einträgen und Kategorie-Ordnern folgt (Etappe 4c).
        if summary.collection.kind != .emergency {
            Button("Exportieren …") { exporting = summary.collection }
                .disabled(summary.acceptedCount == 0)
        }
        Divider()
        Button("Löschen …", role: .destructive) { deleting = summary.collection }
    }
}

private struct CollectionSummaryRow: View {
    let summary: CollectionSummary
    let isSearching: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: summary.collection.kind == .emergency ? "cross.case.fill" : "folder.fill")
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
                Text(summary.collection.kind == .emergency ? "Notfallmappe · wichtige persönliche Unterlagen" : summary.collection.topic)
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

/// Notfallmappe zum Bearbeiten – mit ihren Kategorien (aus der Liste heraus ist die Mappe nicht geöffnet).
private struct EmergencyEditing: Identifiable {
    let collection: DocumentCollection
    let categories: [EmergencyCategory]
    let searchFolders: [String]
    var id: Int64 { collection.id }
}

private struct TopicEditing: Identifiable {
    let collection: DocumentCollection
    let searchFolders: [String]
    var id: Int64 { collection.id }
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
