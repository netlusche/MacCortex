import Foundation

/// Dateitypen, zu Gruppen zusammengefasst – so bleibt das Menü kurz.
enum SearchKindGroup: String, CaseIterable, Hashable, Sendable {
    case pdf, documents, notes, presentations, spreadsheets
    /// Bilddateien – mit erkanntem Text oder nur über den Namen auffindbar.
    case images
    /// Einträge der Mediatheken (Steckbriefe) – gefiltert über `media_kind`, nicht über Endungen.
    case films, music

    var kinds: [DocumentKind] {
        switch self {
        case .pdf: [.pdf]
        case .documents: [.docx, .doc, .odt, .rtf, .pages]
        case .notes: [.markdown, .plainText]
        case .presentations: [.pptx, .keynote]
        case .spreadsheets: [.xlsx, .ods, .numbers]
        case .images: [.image]
        case .films, .music: []
        }
    }

    /// Art der Medien-Einträge dieser Gruppe; `nil` bei Dokumenten.
    var mediaKind: MediaItemKind? {
        switch self {
        case .films: .film
        case .music: .album
        default: nil
        }
    }

    var fileExtensions: [String] { kinds.flatMap(\.fileExtensions) }

    var title: String {
        switch self {
        case .pdf: "PDF"
        case .documents: String(localized: "Text Documents")
        case .notes: String(localized: "Notes & Text")
        case .presentations: String(localized: "Presentations")
        case .spreadsheets: String(localized: "Spreadsheets")
        case .images: String(localized: "Images")
        case .films: String(localized: "Films")
        case .music: String(localized: "Music")
        }
    }

    /// Welche Programme dazugehören – als Erläuterung im Menü.
    var detail: String {
        switch self {
        case .pdf: ""
        case .documents: "Word, Pages, OpenDocument, RTF"
        case .notes: "Markdown, Text"
        case .presentations: "PowerPoint, Keynote"
        case .spreadsheets: "Excel, Numbers, OpenDocument"
        case .images: "JPEG, PNG, HEIC"
        case .films, .music: String(localized: "Media Libraries")
        }
    }

    var systemImage: String {
        switch self {
        case .pdf: "doc.richtext"
        case .documents: "doc.text"
        case .notes: "note.text"
        case .presentations: "rectangle.on.rectangle"
        case .spreadsheets: "tablecells"
        case .images: "photo"
        case .films: "film"
        case .music: "music.note"
        }
    }

    /// Gruppe einer Datei anhand ihrer Endung.
    init?(path: String) {
        guard let kind = DocumentKind(fileExtension: (path as NSString).pathExtension),
              let group = Self.allCases.first(where: { $0.kinds.contains(kind) }) else { return nil }
        self = group
    }
}

/// Zeitraum nach Änderungsdatum der Datei. Vorgaben gelten relativ zum Zeitpunkt der Suche.
enum SearchPeriod: Hashable, Sendable {
    case last7Days, last30Days, last12Months, thisYear, lastYear
    /// Ganze Tage, beide einschließlich.
    case custom(from: Date, to: Date)

    static let presets: [SearchPeriod] = [.last7Days, .last30Days, .last12Months, .thisYear, .lastYear]

    var title: String {
        switch self {
        case .last7Days: String(localized: "Last 7 Days")
        case .last30Days: String(localized: "Last 30 Days")
        case .last12Months: String(localized: "Last 12 Months")
        case .thisYear: String(localized: "This Year")
        case .lastYear: String(localized: "Last Year")
        case .custom(let from, let to):
            Calendar.current.isDate(from, inSameDayAs: to)
                ? from.formatted(Self.dayFormat)
                : "\(from.formatted(Self.dayFormat)) – \(to.formatted(Self.dayFormat))"
        }
    }

    static let dayFormat = Date.FormatStyle.dateTime.day(.twoDigits).month(.twoDigits).year()

    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }

    /// Beginn (einschließlich) und Ende (ausschließlich); nil = offen.
    func range(now: Date = Date(), calendar: Calendar = .current) -> (from: Date?, to: Date?) {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .last7Days:
            return (calendar.date(byAdding: .day, value: -6, to: today), nil)
        case .last30Days:
            return (calendar.date(byAdding: .day, value: -29, to: today), nil)
        case .last12Months:
            return (calendar.date(byAdding: .month, value: -12, to: today), nil)
        case .thisYear:
            return (calendar.dateInterval(of: .year, for: now)?.start, nil)
        case .lastYear:
            let thisYear = calendar.dateInterval(of: .year, for: now)?.start
            return (thisYear.flatMap { calendar.date(byAdding: .year, value: -1, to: $0) }, thisYear)
        case .custom(let from, let to):
            let start = calendar.startOfDay(for: min(from, to))
            let lastDay = calendar.startOfDay(for: max(from, to))
            return (start, calendar.date(byAdding: .day, value: 1, to: lastDay))
        }
    }
}

/// Filter der Suche: Dateityp, Ordner (samt Unterordnern) und Zeitraum. Gilt, solange die App läuft.
struct SearchFilter: Hashable, Sendable {
    var kind: SearchKindGroup?
    var folders: [String] = []
    var period: SearchPeriod?

    var isEmpty: Bool { kind == nil && folders.isEmpty && period == nil }

    /// „Steuer“ bzw. „2 Ordner“ – wie beim Bereich des Chats.
    var foldersTitle: String? {
        folders.isEmpty ? nil : ChatScope.folders(folders).title
    }

    /// Für die Abfrage: Endungen und feste Zeitgrenzen (Vorgaben werden jetzt ausgerechnet).
    func resolved(now: Date = Date(), calendar: Calendar = .current) -> ResolvedSearchFilter {
        let range = period?.range(now: now, calendar: calendar)
        return ResolvedSearchFilter(
            folders: CollectionFolders.withoutNested(folders),
            extensions: kind?.fileExtensions ?? [],
            mediaKinds: kind?.mediaKind.map { [$0.rawValue] } ?? [],
            from: range?.from?.timeIntervalSince1970,
            to: range?.to?.timeIntervalSince1970
        )
    }
}

/// Der Filter, wie ihn der Index abfragt: Pfad-Präfixe, Endungen, `mtime`-Grenzen. Alles leer = keine Einschränkung.
struct ResolvedSearchFilter: Hashable, Sendable {
    var folders: [String] = []
    var extensions: [String] = []
    /// Nur Einträge der Mediatheken dieser Art („film“, „album“).
    var mediaKinds: [String] = []
    /// Unix-Zeit, einschließlich.
    var from: Double?
    /// Unix-Zeit, ausschließlich.
    var to: Double?

    static let none = ResolvedSearchFilter()

    var isEmpty: Bool { folders.isEmpty && extensions.isEmpty && mediaKinds.isEmpty && from == nil && to == nil }

    /// Passt eine Datei (für Tests und Prüfungen ohne Datenbank)?
    func matches(path: String, mtime: Double) -> Bool {
        if !folders.isEmpty, !CollectionFolders.isInside(path, folders) { return false }
        if !extensions.isEmpty, !extensions.contains((path as NSString).pathExtension.lowercased()) { return false }
        if let from, mtime < from { return false }
        if let to, mtime >= to { return false }
        return true
    }
}
