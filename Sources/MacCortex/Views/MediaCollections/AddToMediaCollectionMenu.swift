import SwiftUI

/// Untermenü „Song …“, „Album …“ bzw. „Zu einer Filmsammlung hinzufügen“. Zeigt nur passende Sammlungen
/// (Playlists bzw. Filmsammlungen), ganz oben eine neue. Ein Album kommt als seine Songs in die Playlist:
/// Häkchen, wenn alle drin sind (Klick nimmt sie wieder heraus), „3 von 10“, wenn nur einige drin sind
/// (Klick ergänzt die fehlenden).
struct AddToMediaCollectionMenu: View {
    enum Style {
        /// Eintrag in einem Kontextmenü.
        case menuItem
        /// Symbol im Kopf der Vorschau.
        case icon
        /// Knopf mit Text – in der großen Vorschau.
        case labeled
        /// Kleiner Knopf mit Text in einer Kopfzeile (Song- und Albenliste im Chat).
        case header
    }

    @Environment(MediaCollectionsController.self) private var mediaCollections
    /// Was hinzukommt: ein Song, alle Songs eines Albums oder ein Film; nil, solange der Eintrag noch lädt.
    let candidates: [MediaCollectionCandidate]?
    let title: String
    /// Name für den Hinweis im Dialog einer neuen Sammlung.
    let itemTitle: String?
    var style: Style = .menuItem
    /// Vorschlag für den Namen einer neuen Sammlung.
    var suggestedName: String? = nil

    var body: some View {
        switch style {
        case .menuItem:
            Menu(title) { items }
                .disabled(candidates?.isEmpty ?? true)
        case .icon:
            Menu {
                items
            } label: {
                Image(systemName: "rectangle.stack.badge.plus")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help(title)
            .accessibilityLabel(title)
            .disabled(candidates?.isEmpty ?? true)
        case .labeled:
            Menu {
                items
            } label: {
                Label(title, systemImage: "rectangle.stack.badge.plus")
            }
            .fixedSize()
            .disabled(candidates?.isEmpty ?? true)
        case .header:
            Menu {
                items
            } label: {
                Label(title, systemImage: "rectangle.stack.badge.plus")
                    .font(.detail)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(candidates?.isEmpty ?? true)
        }
    }

    @ViewBuilder
    private var items: some View {
        if let candidates, let kind = candidates.first?.kind {
            Button(kind == .music ? String(localized: "New Playlist …") : String(localized: "New Film Collection …")) {
                mediaCollections.promptNew(kind, adding: candidates, title: itemTitle, suggestedName: suggestedName)
            }
            let summaries = mediaCollections.summaries(of: kind)
            if !summaries.isEmpty {
                Divider()
            }
            ForEach(summaries) { summary in
                let contained = mediaCollections.containedCount(candidates, in: summary.id)
                Button {
                    Task { await mediaCollections.toggle(candidates, in: summary.id) }
                } label: {
                    if contained == candidates.count {
                        Label(summary.collection.name, systemImage: "checkmark")
                    } else if contained > 0 {
                        Text("\(summary.collection.name) (\(contained) of \(candidates.count))")
                    } else {
                        Text(summary.collection.name)
                    }
                }
            }
        }
    }
}

extension AddToMediaCollectionMenu {
    /// Ein Song eines Albums. `named`: Titel im Menütext nennen (wenn daneben auch das Album angeboten wird).
    static func song(_ track: MediaTrack, of hit: MediaHit, named: Bool = false, style: Style = .menuItem) -> Self {
        AddToMediaCollectionMenu(
            candidates: [.song(track, of: hit)],
            title: named ? String(localized: "Add Song “\(track.title)” to a Playlist") : String(localized: "Add Song to a Playlist"),
            itemTitle: track.title, style: style
        )
    }

    /// Album (als seine Songs) bzw. Film – nil, solange der Eintrag noch lädt.
    static func item(_ hit: MediaHit?, kind: MediaItemKind? = nil, named: Bool = false, style: Style = .menuItem) -> Self {
        let isFilm = (hit?.kind ?? kind) == .film
        let title: String
        if isFilm {
            title = String(localized: "Add to a Film Collection")
        } else if named, let name = hit?.summary.title {
            title = String(localized: "Add Album “\(name)” to a Playlist")
        } else {
            title = String(localized: "Add Album to a Playlist")
        }
        return AddToMediaCollectionMenu(
            candidates: hit.map(MediaCollectionCandidate.entries(for:)), title: title, itemTitle: hit?.summary.title, style: style
        )
    }
}

/// Für die Vorschau eines Albums oder Films: lädt den Eintrag und bietet die passenden Sammlungen an.
struct MediaItemCollectionMenu: View {
    @Environment(MediaController.self) private var media
    let path: String
    var style: AddToMediaCollectionMenu.Style = .icon
    @State private var hit: MediaHit?

    var body: some View {
        AddToMediaCollectionMenu.item(hit, style: style)
            .task(id: path) { hit = await media.hit(forPath: path) }
    }
}
