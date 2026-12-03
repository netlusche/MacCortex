import Foundation

/// Schreibt die Übersicht einer Mappe als HTML (zum Anklicken, Vorlage für das PDF) und als Markdown.
///
/// Beide verlinken die Dokumente relativ (`Dokumente/…`) – die Links funktionieren, sobald die
/// Übersicht neben dem Ordner „Dokumente“ im Paket liegt.
enum OverviewRenderer {
    /// Datum und Sprache der Übersicht folgen der Oberfläche.
    static var locale: Locale { .current }
    static var htmlLanguage: String { AppLanguage.running }

    // MARK: HTML

    static func html(_ overview: CollectionOverview) -> String {
        var body = """
            <header>
              <p class="eyebrow">\(escapeHTML(String(localized: "Collection")))</p>
              <h1>\(escapeHTML(overview.title))</h1>
              <p class="meta">\(escapeHTML(String(localized: "Topic: \(overview.topic)")))</p>
              <p class="meta">\(escapeHTML(metaLine(overview)))</p>
            </header>

            """

        if let summary = overview.summary {
            let badge = summary.isGenerated
                ? #" <span class="badge">"# + escapeHTML(String(localized: "Created automatically")) + "</span>" : ""
            let paragraphs = paragraphs(in: summary.text).map { paragraph in
                "<p>" + CollectionPrompt.mapCitations(
                    in: paragraph,
                    plain: { escapeHTML($0).replacingOccurrences(of: "\n", with: "<br>") },
                    citation: { numbers in
                        numbers.map { number in
                            overview.documents.indices.contains(number - 1)
                                ? "<a class=\"cite\" href=\"#doc-\(number)\">[\(number)]</a>" : "[\(number)]"
                        }.joined()
                    }
                ) + "</p>"
            }
            body += """
                <section class="summary">
                  <h2>\(escapeHTML(String(localized: "Summary")))\(badge)</h2>
                  \(paragraphs.joined(separator: "\n  "))
                </section>

                """
        }

        let rows = overview.documents.map { document in
            var row = """
                    <li id="doc-\(document.number)">
                      <span class="number">\(document.number)</span>
                      <div>
                        <a class="file" href="\(escapeHTML(linkPath(document.packagePath)))">\(escapeHTML(document.fileName))</a>
                """
            if let description = document.description {
                row += "\n          <p>\(escapeHTML(description).replacingOccurrences(of: "\n", with: "<br>"))</p>"
            }
            return row + "\n        </div>\n      </li>"
        }
        body += """
            <section>
              <h2>\(escapeHTML(String(localized: "Documents")))</h2>
              <ol class="documents">
            \(rows.joined(separator: "\n"))
              </ol>
            </section>

            <footer>
            \(footerLines(overview).map { "  <p>\(escapeHTML($0))</p>" }.joined(separator: "\n"))
            </footer>
            """

        return """
            <!doctype html>
            <html lang="\(htmlLanguage)">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>\(escapeHTML(overview.title)) – \(escapeHTML(String(localized: "Overview")))</title>
            <style>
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

    static let stylesheet = """
        :root { color-scheme: light; }
        * { box-sizing: border-box; }
        body {
          margin: 0;
          background: #ffffff;
          color: #1d1d1f;
          font: 15px/1.55 -apple-system, BlinkMacSystemFont, "Helvetica Neue", Helvetica, Arial, sans-serif;
          -webkit-font-smoothing: antialiased;
        }
        main { max-width: 760px; margin: 0 auto; padding: 48px 32px 56px; }
        header { margin-bottom: 36px; }
        .eyebrow {
          margin: 0 0 6px; font-size: 12px; font-weight: 600; letter-spacing: .08em;
          text-transform: uppercase; color: #6e6e73;
        }
        h1 { margin: 0 0 10px; font-size: 30px; line-height: 1.2; font-weight: 700; }
        .meta { margin: 2px 0; color: #6e6e73; }
        h2 {
          margin: 0 0 14px; padding-bottom: 8px; border-bottom: 1px solid #e5e5ea;
          font-size: 19px; font-weight: 650;
        }
        section { margin-bottom: 36px; }
        .summary p { margin: 0 0 12px; }
        .badge {
          display: inline-block; margin-left: 8px; padding: 1px 8px; vertical-align: 3px;
          border: 1px solid #b7c9f5; border-radius: 999px;
          font-size: 11px; font-weight: 600; color: #2f5bd3;
        }
        a { color: #0a59d1; text-decoration: none; }
        a:hover { text-decoration: underline; }
        .cite { font-variant-numeric: tabular-nums; }
        .documents { list-style: none; margin: 0; padding: 0; }
        .documents li {
          display: flex; gap: 14px; padding: 12px 0; border-bottom: 1px solid #f0f0f3;
          break-inside: avoid; page-break-inside: avoid;
        }
        .documents li:last-child { border-bottom: none; }
        .number {
          flex: 0 0 28px; text-align: right; color: #8e8e93;
          font-variant-numeric: tabular-nums;
        }
        .documents div { min-width: 0; }
        .file { font-weight: 600; overflow-wrap: anywhere; }
        .documents p { margin: 4px 0 0; color: #3a3a3c; }
        footer { margin-top: 12px; padding-top: 14px; border-top: 1px solid #e5e5ea; font-size: 12.5px; color: #6e6e73; }
        footer p { margin: 0 0 4px; }
        h1, h2 { break-after: avoid; page-break-after: avoid; }
        @media print {
          main { max-width: none; padding: 0; }
          body { font-size: 11pt; }
          h1 { font-size: 22pt; }
          h2 { font-size: 14pt; }
          a { color: #1d1d1f; }
          .cite, .file { color: #0a59d1; }
        }
        """

    // MARK: Markdown

    static func markdown(_ overview: CollectionOverview) -> String {
        var lines = [
            "# \(escapeMarkdown(overview.title))",
            "",
            escapeMarkdown(String(localized: "Topic: \(overview.topic)")) + "  ",
            escapeMarkdown(metaLine(overview)),
            "",
        ]

        if let summary = overview.summary {
            lines += ["## " + String(localized: "Summary"), ""]
            if summary.isGenerated { lines += ["*" + String(localized: "Created automatically") + "*", ""] }
            let text = CollectionPrompt.mapCitations(
                in: summary.text,
                plain: escapeMarkdown,
                citation: { numbers in
                    numbers.map { number in
                        overview.documents.indices.contains(number - 1)
                            ? "[\\[\(number)\\]](\(linkPath(overview.documents[number - 1].packagePath)))"
                            : "\\[\(number)\\]"
                    }.joined()
                }
            )
            lines += [text, ""]
        }

        lines += ["## " + String(localized: "Documents"), ""]
        for document in overview.documents {
            let marker = "\(document.number)."
            let indent = String(repeating: " ", count: marker.count + 1)
            let link = "[\(escapeMarkdown(document.fileName))](\(linkPath(document.packagePath)))"
            if let description = document.description {
                lines.append("\(marker) **\(link)**  ")
                lines.append(indent + escapeMarkdown(description).replacingOccurrences(of: "\n", with: " "))
            } else {
                lines.append("\(marker) **\(link)**")
            }
        }

        lines += ["", "---", ""]
        lines += footerLines(overview).map { "*\(escapeMarkdown($0))*  " }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    // MARK: Gemeinsame Texte

    static func metaLine(_ overview: CollectionOverview) -> String {
        let count = overview.documents.count == 1
            ? String(localized: "1 document") : String(localized: "\(overview.documents.count) documents")
        let date = overview.createdAt.formatted(.dateTime.day().month(.wide).year().locale(locale))
        return "\(count) · \(date)"
    }

    static func footerLines(_ overview: CollectionOverview) -> [String] {
        var lines: [String] = []
        if overview.hasGeneratedText {
            lines.append(String(localized: "The summary and short descriptions were created from the documents by a local language model – they may contain errors."))
        }
        lines.append(String(localized: "Created with MacCortex."))
        return lines
    }

    // MARK: Hilfsfunktionen

    /// Relativer Link mit kodierten Sonderzeichen (Leerzeichen, Klammern, Umlaute …).
    static func linkPath(_ path: String) -> String {
        path.addingPercentEncoding(withAllowedCharacters: linkAllowed) ?? path
    }

    private static let linkAllowed = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/"
    )

    static func escapeHTML(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&#39;"
            default: result.append(character)
            }
        }
        return result
    }

    /// Maskiert Zeichen, die Markdown als Formatierung oder Link lesen würde.
    static func escapeMarkdown(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for character in text {
            if "\\`*_[]<>#|".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }

    private static func paragraphs(in text: String) -> [String] {
        text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
