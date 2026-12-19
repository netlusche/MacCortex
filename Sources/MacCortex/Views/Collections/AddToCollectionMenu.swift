import SwiftUI

/// Untermenü „Zu einer Mappe hinzufügen“ – für Treffer der Suche und Quellen im Chat.
/// Mappen in der Reihenfolge der Mappenliste (zuletzt geändert zuerst), Häkchen dort, wo das Dokument schon liegt.
/// Notfallmappen: Wahl der Kategorie und Unterkategorie, auch neu angelegt.
/// Alben und Filme gehören nicht in Mappen (dafür gibt es Mediensammlungen) – für sie erscheint das Menü nicht.
struct AddToCollectionMenu: View {
    enum Style {
        /// Eintrag in einem Kontextmenü.
        case menuItem
        /// Symbol im Kopf der Vorschau.
        case icon
        /// Knopf mit Text – in der großen Vorschau.
        case labeled
    }

    @Environment(CollectionsController.self) private var collections
    @Environment(MediaController.self) private var media
    let document: CollectionDocument
    let origin: CollectionsController.AdditionOrigin
    var style: Style = .menuItem

    var body: some View {
        if !media.isMediaProfile(document.path) {
            menu
        } else if style != .menuItem {
            // Vorschau eines Albums oder Films: dort gehören sie hin. (Im Kontextmenü lässt sich der Eintrag
            // nicht nachladen – die Suche bietet dafür ein eigenes Menü an.)
            MediaItemCollectionMenu(path: document.path, style: style == .icon ? .icon : .labeled)
        }
    }

    @ViewBuilder
    private var menu: some View {
        switch style {
        case .menuItem:
            Menu("Add to a Collection") { collectionItems }
                .disabled(collections.summaries.isEmpty)
        case .icon:
            Menu {
                collectionItems
            } label: {
                Image(systemName: "briefcase")
            }
            // Wie „Ordner ausschließen“ im Kopf der Mappen-Vorschau.
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Add to a Collection")
            .accessibilityLabel("Add to a Collection")
            .disabled(collections.summaries.isEmpty)
            .task { if !collections.isLoaded { await collections.loadList() } }
        case .labeled:
            Menu {
                collectionItems
            } label: {
                Label("Add to a Collection", systemImage: "briefcase")
            }
            .fixedSize()
            .disabled(collections.summaries.isEmpty)
            .task { if !collections.isLoaded { await collections.loadList() } }
        }
    }

    @ViewBuilder
    private var collectionItems: some View {
        let memberships = collections.memberships[document.path] ?? []
        ForEach(collections.summaries) { summary in
            let collection = summary.collection
            let current = memberships.filter { $0.collectionID == collection.id }.map { $0.category ?? "" }
            if collection.kind == .emergency {
                Menu {
                    categoryItems(in: collection, current: Set(current))
                } label: {
                    checkedLabel(collection.name, checked: !current.isEmpty)
                }
            } else {
                Button {
                    add(category: nil, to: collection.id)
                } label: {
                    checkedLabel(collection.name, checked: !current.isEmpty)
                }
            }
        }
    }

    /// Wie das Kategoriemenü einer Mappe: Hauptkategorie ohne Unterkategorien direkt, sonst als Untermenü
    /// mit „Allgemein“. Nur Kategorien, die zutreffen.
    @ViewBuilder
    private func categoryItems(in collection: DocumentCollection, current: Set<String>) -> some View {
        let all = collections.menuCategories[collection.id] ?? []
        let categories = all.filter { all.isActive($0) }
        ForEach(categories.topLevel) { parent in
            let children = categories.children(of: parent.key)
            if children.isEmpty {
                categoryButton(parent.title, key: parent.key, in: collection, current: current)
            } else {
                Menu {
                    categoryButton(EmergencyCategories.generalTitle, key: parent.key, in: collection, current: current)
                    Divider()
                    ForEach(children) { child in
                        categoryButton(child.title, key: child.key, in: collection, current: current)
                    }
                    Divider()
                    Button("New Subcategory …") { askForName(in: collection, parent: parent) }
                } label: {
                    checkedLabel(parent.title, checked: !current.isDisjoint(with: categories.family(of: parent.key)))
                }
            }
        }
        Divider()
        Button("New Category …") { askForName(in: collection, parent: nil) }
    }

    private func categoryButton(
        _ title: String, key: String, in collection: DocumentCollection, current: Set<String>
    ) -> some View {
        Button {
            add(category: key, to: collection.id)
        } label: {
            checkedLabel(title, checked: current.contains(key))
        }
    }

    @ViewBuilder
    private func checkedLabel(_ title: String, checked: Bool) -> some View {
        if checked {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    private func add(category: String?, to id: Int64) {
        Task { await collections.add(document, category: category, to: id, from: origin) }
    }

    private func askForName(in collection: DocumentCollection, parent: EmergencyCategory?) {
        collections.categoryPrompt = .init(collectionID: collection.id, parent: parent, document: document, origin: origin)
    }
}

/// Hinweis nach dem Hinzufügen – mit „Öffnen“ und „Rückgängig“. Bleibt stehen bis zur nächsten Aktion
/// (neue Suche bzw. Frage, nächstes Hinzufügen, anderer Bereich) oder bis ✕. Erscheint nur dort, wo hinzugefügt wurde.
struct CollectionAdditionNotice: View {
    @Environment(CollectionsController.self) private var collections
    @Environment(AppCoordinator.self) private var coordinator
    let origin: CollectionsController.AdditionOrigin
    /// Verschwindet die Ansicht (anderer Bereich), schließt sich der Hinweis. Nicht in der großen Vorschau –
    /// dort soll er nach dem Schließen in der Liste stehen bleiben.
    var dismissesOnDisappear = true

    var body: some View {
        ZStack {
            if let notice = collections.lastAddition, notice.origin == origin {
                content(notice)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.25), value: collections.lastAddition?.id)
        .onDisappear { if dismissesOnDisappear { collections.dismissAddition(from: origin) } }
    }

    private func content(_ notice: CollectionsController.AdditionNotice) -> some View {
        HStack(spacing: 8) {
            Image(systemName: notice.addition.outcome == .alreadyIn ? "info.circle" : "checkmark.circle.fill")
                .foregroundStyle(notice.addition.outcome == .alreadyIn ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.green))
            Text(message(notice))
                .lineLimit(1)
                .truncationMode(.middle)
            Button("Open") {
                collections.dismissAddition(notice.id)
                coordinator.selection = .collections
                collections.path = [notice.addition.collectionID]
            }
            .buttonStyle(.link)
            if notice.addition.outcome != .alreadyIn {
                Button("Undo") {
                    Task { await collections.undoLastAddition() }
                }
                .buttonStyle(.link)
            }
            Button {
                collections.dismissAddition(notice.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.badge.weight(.semibold))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Close")
            .accessibilityLabel("Close")
        }
        .font(.hint)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator.opacity(0.6)))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .task(id: notice.id) {
            AccessibilityNotification.Announcement(message(notice)).post()
        }
    }

    private func message(_ notice: CollectionsController.AdditionNotice) -> String {
        let target = notice.categoryTitle.map { "\(notice.collectionName) › \($0)" } ?? notice.collectionName
        return switch notice.addition.outcome {
        case .added, .accepted: String(localized: "Added to “\(target)”")
        case .wasRejected: String(localized: "Added to “\(target)” – it was excluded before")
        case .recategorized: String(localized: "Moved to “\(target)”")
        case .alreadyIn: String(localized: "Already in “\(target)”")
        }
    }
}

extension View {
    /// Fragt den Namen einer neuen (Unter-)Kategorie ab, die über „Zu einer Mappe hinzufügen“ entsteht.
    func newCategoryPrompt(for origin: CollectionsController.AdditionOrigin) -> some View {
        modifier(NewCategoryPrompt(origin: origin))
    }

    /// Hinweis nach dem Hinzufügen unter dem Inhalt – Liste bzw. Verlauf rücken zusammen, nichts wird verdeckt.
    func collectionAdditionNotice(for origin: CollectionsController.AdditionOrigin) -> some View {
        VStack(spacing: 0) {
            self
            CollectionAdditionNotice(origin: origin)
        }
    }
}

private struct NewCategoryPrompt: ViewModifier {
    @Environment(CollectionsController.self) private var collections
    let origin: CollectionsController.AdditionOrigin
    @State private var name = ""

    private var prompt: CollectionsController.CategoryPrompt? {
        collections.categoryPrompt.flatMap { $0.origin == origin ? $0 : nil }
    }

    private var title: String {
        guard let prompt else { return "" }
        if let parent = prompt.parent {
            return String(localized: "New Subcategory in “\(parent.title)”")
        }
        let name = collections.summaries.first { $0.id == prompt.collectionID }?.collection.name ?? ""
        return String(localized: "New Category in “\(name)”")
    }

    func body(content: Content) -> some View {
        content
            .alert(
                title,
                isPresented: Binding(
                    get: { prompt != nil },
                    set: { if !$0 { collections.categoryPrompt = nil } }
                ),
                presenting: prompt
            ) { prompt in
                TextField("Name", text: $name)
                Button("Add") {
                    let title = name
                    Task { await collections.createCategory(named: title, for: prompt) }
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) {}
            } message: { prompt in
                Text("“\(URL(fileURLWithPath: prompt.document.path).lastPathComponent)” will be added to it. The name is also used as a search term the next time the collection is updated.")
            }
            .onChange(of: collections.categoryPrompt?.id) { name = "" }
    }
}
