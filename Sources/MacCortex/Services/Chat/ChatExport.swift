import Foundation

/// Format beim Export eines Chats.
enum ChatExportFormat: String, Sendable, CaseIterable {
    case markdown, pdf

    var fileExtension: String { self == .markdown ? "md" : "pdf" }
}

/// Album oder Film hinter einer Quelle – frisch aus dem Index, damit der Export Titel und Cover statt Pfad zeigt.
struct MediaSourceInfo: Sendable, Equatable {
    let kind: MediaItemKind
    let title: String
    let artist: String?
    let year: Int?
    /// Cover- bzw. Poster-Datei in MacCortex' Cover-Ordner.
    let artworkFile: String?

    /// „Künstler – Album (Jahr)“ bzw. „Film (Jahr)“.
    var displayTitle: String {
        var text = title.isEmpty ? String(localized: "Unknown") : title
        if kind == .album, let artist, !artist.isEmpty { text = artist + " – " + text }
        if let year { text += " (\(year))" }
        return text
    }
}

/// Ein Chat zum Exportieren: Fragen, Antworten und je Antwort die zitierten Quellen.
/// Speicherorte wie in der App (ab dem eingelesenen Ordner) – keine vollständigen Pfade, keine Datei-Links.
struct ChatExportDocument: Sendable, Equatable {
    enum Status: Sendable, Equatable {
        case complete, stopped, failed, incomplete
    }

    struct Source: Sendable, Equatable {
        let number: Int
        let isFolder: Bool
        let name: String
        /// Fundstelle, z. B. „Seite 3“ – in der Sprache der Oberfläche.
        let location: String?
        /// Ordner ab dem eingelesenen Ordner, z. B. „Documents/Finanzen“.
        let folder: String
        /// Album oder Film: Der Export zeigt dann Titel und Cover statt Dateiname und Ordner.
        var media: MediaSourceInfo? = nil

        /// „1“ bzw. „O1“ – wie im Antworttext.
        var reference: String { isFolder ? "O\(number)" : String(number) }
    }

    struct Exchange: Sendable, Equatable {
        let question: String
        /// „Ab hier: nur „Scrum““ – wenn sich der Bereich mit dieser Frage geändert hat.
        let scopeLine: String?
        let answer: String
        let status: Status
        let sources: [Source]
    }

    let title: String
    let createdAt: Date
    let exportedAt: Date
    let exchanges: [Exchange]

    /// Baut das Dokument aus den Nachrichten eines Chats.
    static func make(
        title: String, createdAt: Date, turns: [ChatTurn], roots: IndexRoots,
        media: [String: MediaSourceInfo] = [:], now: Date = .now
    ) -> ChatExportDocument {
        var exchanges: [Exchange] = []
        var previousScope: ChatScope?
        var index = 0
        while index < turns.count {
            let turn = turns[index]
            index += 1
            guard turn.role == .user else { continue }
            let scope = turn.scope ?? .all
            let scopeLine: String? = if let previousScope {
                previousScope == scope ? nil : scopeChangeLine(scope)
            } else {
                scope.isAll ? nil : scopeChangeLine(scope)
            }
            previousScope = scope

            var answer: ChatTurn?
            if index < turns.count, turns[index].role == .assistant {
                answer = turns[index]
                index += 1
            }
            exchanges.append(Exchange(
                question: turn.text,
                scopeLine: scopeLine,
                answer: answer?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                status: status(of: answer),
                sources: answer.map { citedSources(of: $0, roots: roots, media: media) } ?? []
            ))
        }
        return ChatExportDocument(title: title, createdAt: createdAt, exportedAt: now, exchanges: exchanges)
    }

    private static func status(of answer: ChatTurn?) -> Status {
        switch answer?.state {
        case .done?, .noSources?: .complete
        case .stopped?: .stopped
        case .failed?, nil: .failed
        case .retrieving?, .generating?: .incomplete
        }
    }

    private static func scopeChangeLine(_ scope: ChatScope) -> String {
        scope.isAll ? String(localized: "From here: all documents") : String(localized: "From here: only “\(scope.title)”")
    }

    /// Nur die Quellen, auf die die Antwort verweist – Dateien zuerst, dann Ordner.
    static func citedSources(of answer: ChatTurn, roots: IndexRoots, media: [String: MediaSourceInfo] = [:]) -> [Source] {
        let files = ChatPrompt.citedNumbers(in: answer.text)
        let folders = ChatPrompt.citedFolders(in: answer.text)
        let cited = answer.sources.filter { $0.isFolder ? folders.contains($0.number) : files.contains($0.number) }
        return (cited.filter { !$0.isFolder } + cited.filter(\.isFolder)).map { source in
            Source(
                number: source.number,
                isFolder: source.isFolder,
                name: source.fileName,
                location: source.location.map(PassageLocation.displayName),
                folder: source.isFolder
                    ? roots.displayPath(ofFolder: (source.path as NSString).deletingLastPathComponent)
                    : roots.displayFolder(ofFile: source.path),
                media: source.isFolder ? nil : media[source.path]
            )
        }
    }
}

/// Schreibt einen Chat als Markdown bzw. als HTML (Vorlage für das PDF) – im Stil der Mappen-Übersicht.
enum ChatExportRenderer {
    static var locale: Locale { .current }

    static func suggestedFileName(_ document: ChatExportDocument, format: ChatExportFormat) -> String {
        let name = CollectionsController.fileSafeName(document.title)
        return (name.isEmpty ? String(localized: "Chat") : name) + "." + format.fileExtension
    }

    static func metaLine(_ document: ChatExportDocument) -> String {
        let style = Date.FormatStyle.dateTime.day().month(.wide).year().locale(locale)
        return String(localized: "Started \(document.createdAt.formatted(style)) · exported \(document.exportedAt.formatted(style))")
    }

    static var footerLine: String {
        String(localized: "The answers were written by a local language model from your documents – please check them against the sources. Created with MacCortex.")
    }

    static func statusNote(_ status: ChatExportDocument.Status) -> String? {
        switch status {
        case .complete: nil
        case .stopped: String(localized: "(stopped)")
        case .failed: String(localized: "(no answer)")
        case .incomplete: String(localized: "(incomplete)")
        }
    }

    static func sourceLine(_ source: ChatExportDocument.Source) -> String {
        if let media = source.media { return media.displayTitle }
        return ([source.name, source.location, source.folder].compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: " · ")
    }

    // MARK: Markdown

    static func markdown(_ document: ChatExportDocument) -> String {
        let escape = OverviewRenderer.escapeMarkdown
        var lines = [
            "# \(escape(document.title))",
            "",
            "*" + escape(String(localized: "Chat in MacCortex")) + " · " + escape(metaLine(document)) + "*",
            "",
        ]
        for exchange in document.exchanges {
            lines += ["---", ""]
            if let scopeLine = exchange.scopeLine { lines += ["*\(escape(scopeLine))*", ""] }
            let question = exchange.question.replacingOccurrences(of: "\n", with: " ")
            lines += ["## \(escape(question))", ""]
            if !exchange.answer.isEmpty { lines += [exchange.answer, ""] }
            if let note = statusNote(exchange.status) { lines += ["*\(escape(note))*", ""] }
            if !exchange.sources.isEmpty {
                lines += ["**" + escape(String(localized: "Sources")) + "**", ""]
                lines += exchange.sources.map { source in
                    "- \\[\(source.reference)\\] " + (source.isFolder ? "📁 " : "") + escape(sourceLine(source))
                }
                lines.append("")
            }
        }
        lines += ["---", "", "*\(escape(footerLine))*"]
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: HTML

    /// - Parameter artwork: Cover-Datei → eingebettetes Bild (Data-URI); jede Datei wird nur einmal eingebettet.
    static func html(_ document: ChatExportDocument, artwork: (String) -> String? = { _ in nil }) -> String {
        let escape = OverviewRenderer.escapeHTML
        var images: [String: String?] = [:]
        func image(_ file: String) -> String? {
            if let cached = images[file] { return cached }
            let data = artwork(file)
            images[file] = data
            return data
        }
        var body = """
            <header>
              <p class="eyebrow">\(escape(String(localized: "Chat in MacCortex")))</p>
              <h1>\(escape(document.title))</h1>
              <p class="meta">\(escape(metaLine(document)))</p>
            </header>

            """
        for (index, exchange) in document.exchanges.enumerated() {
            let anchors = Dictionary(uniqueKeysWithValues: exchange.sources.map { ($0.reference, "s\(index)-\($0.reference)") })
            body += "<section class=\"exchange\">\n"
            if let scopeLine = exchange.scopeLine { body += "  <p class=\"scope\">\(escape(scopeLine))</p>\n" }
            body += "  <h2 class=\"question\">\(escape(exchange.question).replacingOccurrences(of: "\n", with: "<br>"))</h2>\n"
            if !exchange.answer.isEmpty {
                let answer = MarkdownHTML.convert(exchange.answer) { reference in anchors[reference].map { "#" + $0 } }
                body += "  <div class=\"answer\">\n\(answer)\n  </div>\n"
            }
            if let note = statusNote(exchange.status) { body += "  <p class=\"status\">\(escape(note))</p>\n" }
            if !exchange.sources.isEmpty {
                body += "  <div class=\"sources\">\n    <h3>\(escape(String(localized: "Sources")))</h3>\n    <ul>\n"
                for source in exchange.sources {
                    if let media = source.media {
                        let kind = media.kind == .film ? "film" : "album"
                        var line = "<span class=\"number\">[\(source.reference)]</span> "
                        if let file = media.artworkFile, !file.isEmpty, let data = image(file) {
                            line += "<img class=\"cover \(kind)\" src=\"\(data)\" alt=\"\">"
                        } else {
                            line += "<span class=\"cover \(kind) empty\">\(media.kind == .film ? "🎬" : "💿")</span>"
                        }
                        line += "<strong>\(escape(media.displayTitle))</strong>"
                        body += "      <li class=\"media\" id=\"\(anchors[source.reference] ?? "")\">\(line)</li>\n"
                        continue
                    }
                    var line = "<span class=\"number\">[\(source.reference)]</span> <strong>"
                        + (source.isFolder ? "📁 " : "") + escape(source.name) + "</strong>"
                    if let location = source.location { line += " · " + escape(location) }
                    if !source.folder.isEmpty { line += " <span class=\"folder\">· \(escape(source.folder))</span>" }
                    body += "      <li id=\"\(anchors[source.reference] ?? "")\">\(line)</li>\n"
                }
                body += "    </ul>\n  </div>\n"
            }
            body += "</section>\n\n"
        }
        body += "<footer>\n  <p>\(escape(footerLine))</p>\n</footer>"

        return """
            <!doctype html>
            <html lang="\(OverviewRenderer.htmlLanguage)">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>\(escape(document.title))</title>
            <style>
            \(OverviewRenderer.stylesheet)
            \(stylesheet)
            </style>
            </head>
            <body>
            <main>
            \(body)
            </main>
            </body>
            </html>

            """
    }

    /// Ergänzt den Stil der Mappen-Übersicht um Fragen, Antworten und Quellen.
    static let stylesheet = """
        .exchange { margin-bottom: 30px; padding-top: 22px; border-top: 1px solid #e5e5ea; }
        .exchange:first-of-type { border-top: none; padding-top: 0; }
        .scope { margin: 0 0 8px; font-size: 13px; font-style: italic; color: #6e6e73; }
        h2.question {
          margin: 0 0 12px; padding: 2px 0 2px 12px; border: none; border-left: 3px solid #0a59d1;
          font-size: 16px; font-weight: 600; line-height: 1.4;
        }
        .answer p { margin: 0 0 10px; }
        .answer h3, .answer h4 { margin: 16px 0 6px; font-size: 15px; font-weight: 650; }
        .answer ul, .answer ol { margin: 0 0 10px; padding-left: 22px; }
        .answer li { margin: 2px 0; }
        .answer blockquote { margin: 0 0 10px; padding-left: 12px; border-left: 3px solid #e5e5ea; color: #3a3a3c; }
        .answer pre { margin: 0 0 10px; padding: 10px; background: #f5f5f7; border-radius: 6px; white-space: pre-wrap; }
        .answer code { font: 12.5px ui-monospace, Menlo, monospace; }
        .answer table { border-collapse: collapse; margin: 0 0 12px; font-size: 13.5px; }
        .answer th, .answer td { border: 1px solid #e5e5ea; padding: 4px 8px; text-align: left; vertical-align: top; }
        .answer th { background: #f5f5f7; }
        .answer hr { border: none; border-top: 1px solid #e5e5ea; margin: 12px 0; }
        .status { margin: 0 0 10px; font-style: italic; color: #6e6e73; }
        .sources { margin-top: 12px; padding: 10px 14px; background: #fafafc; border-radius: 10px; font-size: 13px; }
        .sources h3 { margin: 0 0 6px; font-size: 12px; font-weight: 600; letter-spacing: .06em; text-transform: uppercase; color: #6e6e73; }
        .sources ul { list-style: none; margin: 0; padding: 0; }
        .sources li { margin: 3px 0; break-inside: avoid; page-break-inside: avoid; }
        .sources .number { color: #0a59d1; font-variant-numeric: tabular-nums; }
        .sources .folder { color: #6e6e73; overflow-wrap: anywhere; }
        .sources li.media { display: flex; align-items: center; gap: 8px; margin: 5px 0; }
        .sources .cover { flex: none; width: 34px; height: 34px; border-radius: 4px; object-fit: cover; background: #e5e5ea; }
        .sources .cover.film { width: 30px; height: 45px; }
        .sources .cover.empty { display: inline-flex; align-items: center; justify-content: center; font-size: 15px; }
        h2.question, .sources { break-inside: avoid; page-break-inside: avoid; }
        @media print { h2.question { font-size: 12pt; } .sources { font-size: 9.5pt; } }
        """
}
