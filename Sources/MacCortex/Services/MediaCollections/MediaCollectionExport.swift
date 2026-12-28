import AppKit
import Foundation

/// Formate für den Export einer Mediensammlung.
enum MediaCollectionExportFormat: String, CaseIterable, Identifiable, Sendable {
    case m3u, csv, pdf

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .m3u: "m3u8"
        case .csv: "csv"
        case .pdf: "pdf"
        }
    }

    var title: String {
        switch self {
        case .m3u: String(localized: "M3U8 Playlist")
        case .csv: String(localized: "CSV Table")
        case .pdf: String(localized: "PDF")
        }
    }

    var explanation: String {
        switch self {
        case .m3u: String(localized: "For playing in VLC and other players – on this Mac and wherever the media library is connected the same way.")
        case .csv: String(localized: "A table for Excel, Numbers or LibreOffice.")
        case .pdf: String(localized: "For viewing, printing and sharing – without file paths.")
        }
    }
}

/// Ein Eintrag für den Export: die Momentaufnahme und – falls es ihn in der Mediathek noch gibt – der Eintrag des Index.
struct MediaCollectionExportItem: Sendable {
    var candidate: MediaCollectionCandidate
    var hit: MediaHit?
}

/// Export einer Mediensammlung als M3U8, CSV oder HTML (Vorlage für das PDF) – reine Funktionen, gut testbar.
enum MediaCollectionExport {
    // MARK: M3U8

    /// Playlist mit den Dateien der bevorzugten Fassung (auch wenn das Laufwerk gerade nicht verbunden ist).
    /// - Returns: Text und wie viele Einträge fehlen (nicht mehr in der Mediathek).
    static func m3u(name: String, items: [MediaCollectionExportItem]) -> (text: String, skipped: Int) {
        var lines = ["#EXTM3U", "#PLAYLIST:" + singleLine(name)]
        var skipped = 0
        for item in items {
            guard let hit = item.hit, let version = hit.preferred else { skipped += 1; continue }
            let candidate = item.candidate
            if let title = candidate.trackTitle {
                guard let track = MediaCollectionPlayback.track(titled: title, disc: candidate.trackDisc, in: version.tracks),
                      let url = version.url(of: track) else { skipped += 1; continue }
                lines.append("#EXTINF:-1," + singleLine([candidate.artist, title].compactMap { $0 }.joined(separator: " - ")))
                lines.append(url.path)
            } else {
                // Film (alle Teile) bzw. ein ganzes Album aus einer älteren Playlist.
                let label = candidate.kind == .films
                    ? candidate.year.map { "\(candidate.title) (\($0))" } ?? candidate.title
                    : [candidate.artist, candidate.title].compactMap { $0 }.joined(separator: " - ")
                for url in version.playableURLs {
                    lines.append("#EXTINF:-1," + singleLine(label))
                    lines.append(url.path)
                }
            }
        }
        return (lines.joined(separator: "\n") + "\n", skipped)
    }

    // MARK: CSV

    /// Trennzeichen wie in Excel der jeweiligen Sprache: Semikolon auf Deutsch, sonst Komma.
    static var csvSeparator: Character { AppLanguage.running == "de" ? ";" : "," }

    /// Tabelle mit Kopfzeile; UTF-8 mit Kennung (BOM), damit Excel Umlaute erkennt; Zeilenende CRLF.
    static func csv(kind: MediaCollectionKind, items: [MediaCollectionExportItem], separator: Character = csvSeparator) -> String {
        let header: [String]
        switch kind {
        case .music:
            header = [String(localized: "No."), String(localized: "Title"), String(localized: "Artist"), String(localized: "Album"),
                      String(localized: "Year"), String(localized: "File")]
        case .films:
            header = [String(localized: "No."), String(localized: "Title"), String(localized: "Year"), String(localized: "Genre"),
                      String(localized: "Runtime (min)"), String(localized: "Director"), String(localized: "Media Library"),
                      String(localized: "File")]
        }
        var rows = [header]
        for (index, item) in items.enumerated() {
            let candidate = item.candidate
            let version = item.hit?.preferred
            switch kind {
            case .music:
                var file = ""
                if let version, let title = candidate.trackTitle,
                   let track = MediaCollectionPlayback.track(titled: title, disc: candidate.trackDisc, in: version.tracks) {
                    file = version.url(of: track)?.path ?? ""
                } else if let version {
                    file = version.primary.path
                }
                rows.append([
                    String(index + 1), candidate.title, candidate.artist ?? "", candidate.album ?? "",
                    candidate.year.map(String.init) ?? "", file
                ])
            case .films:
                let film = item.hit?.details.film
                rows.append([
                    String(index + 1), candidate.title, candidate.year.map(String.init) ?? "",
                    film?.localizedGenres().joined(separator: ", ") ?? "", runtimeMinutes(item).map(String.init) ?? "",
                    film?.director ?? "", version?.label ?? "", version?.primary.path ?? ""
                ])
            }
        }
        let text = rows.map { row in row.map { csvField($0, separator: separator) }.joined(separator: String(separator)) }
            .joined(separator: "\r\n")
        return "\u{FEFF}" + text + "\r\n"
    }

    static func csvField(_ value: String, separator: Character) -> String {
        guard value.contains(separator) || value.contains("\"") || value.contains("\n") || value.contains("\r") else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: HTML (für das PDF)

    /// Ruhige Liste mit Cover bzw. Poster – ohne Dateipfade.
    /// - Parameter artwork: Cover-Datei → eingebettetes Bild (`data:`-URL); nil = ohne Bild.
    static func html(
        name: String, kind: MediaCollectionKind, items: [MediaCollectionExportItem], date: Date = .now,
        artwork: (String) -> String? = { _ in nil }
    ) -> String {
        let escape = OverviewRenderer.escapeHTML
        let count: String
        switch kind {
        case .music: count = items.count == 1 ? String(localized: "1 song") : String(localized: "\(items.count) songs")
        case .films: count = items.count == 1 ? String(localized: "1 film") : String(localized: "\(items.count) films")
        }
        let rows = items.enumerated().map { index, item -> String in
            let candidate = item.candidate
            var lines: [String] = []
            switch kind {
            case .music:
                lines.append("<p class=\"file\">\(escape(candidate.title))</p>")
                var detail = [candidate.artist, candidate.album].compactMap { $0 }.joined(separator: " – ")
                if let year = candidate.year { detail += " (\(year))" }
                if !detail.isEmpty { lines.append("<p>\(escape(detail))</p>") }
            case .films:
                let title = candidate.year.map { "\(candidate.title) (\($0))" } ?? candidate.title
                lines.append("<p class=\"file\">\(escape(title))</p>")
                let film = item.hit?.details.film
                var facts: [String] = []
                if let genres = film?.localizedGenres(), !genres.isEmpty { facts.append(genres.prefix(3).joined(separator: ", ")) }
                if let minutes = runtimeMinutes(item) { facts.append(String(localized: "\(minutes) min")) }
                if let director = film?.director { facts.append(String(localized: "Director: \(director)")) }
                if !facts.isEmpty { lines.append("<p>\(escape(facts.joined(separator: " · ")))</p>") }
                if let overview = film?.localizedOverview(), !overview.isEmpty {
                    lines.append("<p class=\"overview\">\(escape(overview))</p>")
                }
            }
            if item.hit == nil {
                lines.append("<p class=\"missing\">\(escape(String(localized: "No longer in your media library")))</p>")
            }
            let image = candidate.artwork.flatMap { $0.isEmpty ? nil : artwork($0) }
                .map { "<img class=\"\(kind == .films ? "poster" : "cover")\" src=\"\($0)\" alt=\"\">" }
                ?? "<span class=\"\(kind == .films ? "poster" : "cover") placeholder\"></span>"
            return "<li><span class=\"number\">\(index + 1)</span>\(image)<div>\(lines.joined())</div></li>"
        }
        let kindTitle = kind == .music ? String(localized: "Music Playlist") : String(localized: "Film Collection")
        let dateText = date.formatted(.dateTime.day().month(.wide).year().locale(OverviewRenderer.locale))
        return """
            <!doctype html>
            <html lang="\(OverviewRenderer.htmlLanguage)">
            <head>
            <meta charset="utf-8">
            <title>\(escape(name))</title>
            <style>
            \(OverviewRenderer.stylesheet)
            \(extraStylesheet)
            </style>
            </head>
            <body>
            <main>
            <header>
              <p class="eyebrow">\(escape(kindTitle))</p>
              <h1>\(escape(name))</h1>
              <p class="meta">\(escape(count)) · \(escape(dateText))</p>
            </header>
            <ul class="documents media">
            \(rows.joined(separator: "\n"))
            </ul>
            <footer><p>\(escape(String(localized: "Created with MacCortex.")))</p></footer>
            </main>
            </body>
            </html>

            """
    }

    static let extraStylesheet = """
        .media li { align-items: flex-start; }
        .media .number { padding-top: 2px; }
        .media .cover, .media .poster { flex: 0 0 auto; border-radius: 6px; object-fit: cover; background: #f0f0f3; }
        .media .cover { width: 44px; height: 44px; }
        .media .poster { width: 48px; height: 72px; }
        .media .placeholder { display: inline-block; }
        .media .overview {
          color: #6e6e73; font-size: 13px;
          display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden;
        }
        .media .missing { color: #c93400; font-size: 13px; }
        """

    // MARK: Hilfen

    /// Laufzeit in Minuten: von TMDb, sonst aus der Datei.
    static func runtimeMinutes(_ item: MediaCollectionExportItem) -> Int? {
        if let runtime = item.hit?.details.film?.runtime, runtime > 0 { return runtime }
        guard let seconds = item.hit?.preferred?.duration ?? item.hit?.summary.duration, seconds > 0 else { return nil }
        return Int((seconds / 60).rounded())
    }

    private static func singleLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
    }

    /// Cover verkleinert (längste Seite 160 px) als JPEG zum Einbetten – damit das PDF klein bleibt.
    static func embeddedArtwork(_ file: String) -> String? {
        guard let directory = try? MediaArtworkStore.defaultDirectory(),
              let image = NSImage(contentsOf: directory.appending(path: file)),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let longest = CGFloat(max(cgImage.width, cgImage.height))
        let scale = min(1, 160 / max(longest, 1))
        let width = max(1, Int(CGFloat(cgImage.width) * scale))
        let height = max(1, Int(CGFloat(cgImage.height) * scale))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage(),
              let data = NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [.compressionFactor: 0.75])
        else { return nil }
        return "data:image/jpeg;base64," + data.base64EncodedString()
    }
}
