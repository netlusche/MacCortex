import Foundation

/// Schreibt die Notfall-Übersicht als HTML (zum Anklicken, Vorlage für das PDF) und als Markdown.
/// Gleiche Gestaltung wie die Übersicht einer Themenmappe; Dokumente verlinken relativ in die Kategorie-Ordner.
enum EmergencyOverviewRenderer {
    private typealias R = OverviewRenderer

    // MARK: HTML

    static func html(_ overview: EmergencyOverviewDocument) -> String {
        var body = """
            <header>
              <p class="eyebrow">\(R.escapeHTML(String(localized: "Emergency Folder")))</p>
              <h1>\(R.escapeHTML(overview.title))</h1>
              <p class="meta">\(R.escapeHTML(metaLine(overview)))</p>
            </header>

            """

        if overview.uncheckedCount > 0 {
            body += """
                <p class="warning">\(R.escapeHTML(uncheckedWarning(overview)))</p>

                """
        }

        if !overview.notes.isEmpty {
            body += """
                <section class="notes">
                  <h2>\(R.escapeHTML(String(localized: "Important Notes")))</h2>
                  <p>\(multiline(overview.notes))</p>
                </section>

                """
        }

        for section in overview.sections {
            var html = "<section>\n  <h2>\(R.escapeHTML(section.title))</h2>\n"
            for group in section.groups {
                if let title = group.title {
                    html += "  <h3>\(R.escapeHTML(title))</h3>\n"
                }
                for entry in group.entries {
                    html += entryHTML(entry)
                }
                if !group.documents.isEmpty {
                    html += "  <p class=\"label\">\(R.escapeHTML(documentsLabel(group.entries.isEmpty)))</p>\n"
                    html += filesHTML(group.documents)
                }
            }
            body += html + "</section>\n\n"
        }

        if !overview.missingCategories.isEmpty || !overview.notApplicable.isEmpty {
            body += "<section class=\"status\">\n  <h2>\(R.escapeHTML(String(localized: "Status of the Categories")))</h2>\n"
            if !overview.missingCategories.isEmpty {
                body += "  <p><strong>\(R.escapeHTML(String(localized: "No papers yet:")))</strong> \(R.escapeHTML(overview.missingCategories.joined(separator: ", ")))</p>\n"
            }
            if !overview.notApplicable.isEmpty {
                body += "  <p><strong>\(R.escapeHTML(String(localized: "Doesn’t apply:")))</strong> \(R.escapeHTML(overview.notApplicable.joined(separator: ", ")))</p>\n"
            }
            body += "</section>\n\n"
        }

        body += """
            <footer>
            \(footerLines(overview).map { "  <p>\(R.escapeHTML($0))</p>" }.joined(separator: "\n"))
            </footer>
            """

        return """
            <!doctype html>
            <html lang="\(R.htmlLanguage)">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>\(R.escapeHTML(overview.title)) – \(R.escapeHTML(String(localized: "Emergency Overview")))</title>
            <style>
            \(R.stylesheet)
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

    private static func entryHTML(_ entry: EmergencyOverviewDocument.Entry) -> String {
        var html = "  <div class=\"entry\">\n    <p class=\"entry-title\">\(R.escapeHTML(entry.title))"
        if entry.isUnchecked { html += " <span class=\"unchecked\">\(R.escapeHTML(String(localized: "not checked")))</span>" }
        html += "</p>\n"
        if !entry.fields.isEmpty {
            html += "    <table>\n"
            for field in entry.fields {
                html += "      <tr><th>\(R.escapeHTML(field.label))</th><td>\(multiline(field.value))</td></tr>\n"
            }
            html += "    </table>\n"
        }
        if !entry.documents.isEmpty {
            html += filesHTML(entry.documents, indent: "    ")
        }
        return html + "  </div>\n"
    }

    private static func filesHTML(_ documents: [EmergencyOverviewDocument.Document], indent: String = "  ") -> String {
        let items = documents.map { document in
            "\(indent)  <li><a class=\"file\" href=\"\(R.escapeHTML(R.linkPath(document.packagePath)))\">\(R.escapeHTML(document.fileName))</a></li>"
        }
        return "\(indent)<ul class=\"files\">\n\(items.joined(separator: "\n"))\n\(indent)</ul>\n"
    }

    private static func multiline(_ text: String) -> String {
        R.escapeHTML(text).replacingOccurrences(of: "\n", with: "<br>")
    }

    private static let stylesheet = """
        h3 { margin: 22px 0 10px; font-size: 16px; font-weight: 650; break-after: avoid; page-break-after: avoid; }
        section > h2 + h3 { margin-top: 4px; }
        .warning {
          margin: 0 0 28px; padding: 10px 14px; border: 1px solid #f3c27a; border-radius: 8px;
          background: #fff8ec; color: #7a4a00;
        }
        .notes p { margin: 0; white-space: normal; }
        .entry {
          margin: 0 0 12px; padding: 12px 14px; border: 1px solid #e5e5ea; border-radius: 8px;
          break-inside: avoid; page-break-inside: avoid;
        }
        .entry-title { margin: 0 0 8px; font-weight: 650; }
        .unchecked {
          display: inline-block; margin-left: 6px; padding: 0 8px; vertical-align: 1px;
          border: 1px solid #f3c27a; border-radius: 999px; font-size: 11px; font-weight: 600; color: #b26a00;
        }
        .entry table { border-collapse: collapse; }
        .entry th {
          padding: 2px 14px 2px 0; text-align: left; vertical-align: top; white-space: nowrap;
          font-weight: 500; color: #6e6e73;
        }
        .entry td { padding: 2px 0; overflow-wrap: anywhere; }
        .label { margin: 10px 0 4px; font-size: 13px; font-weight: 600; color: #6e6e73; }
        .files { margin: 6px 0 0; padding-left: 18px; }
        .files li { margin: 2px 0; }
        .status p { margin: 0 0 6px; }
        @media print {
          h3 { font-size: 12pt; }
          .warning, .unchecked { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
        }
        """

    // MARK: Markdown

    static func markdown(_ overview: EmergencyOverviewDocument) -> String {
        let md = R.escapeMarkdown
        var lines = ["# \(md(overview.title))", "", md(metaLine(overview)), ""]

        if overview.uncheckedCount > 0 {
            lines += ["> ⚠︎ \(md(uncheckedWarning(overview)))", ""]
        }
        if !overview.notes.isEmpty {
            lines += ["## " + md(String(localized: "Important Notes")), ""]
            lines += overview.notes.components(separatedBy: "\n").map { md($0) + "  " }
            lines.append("")
        }

        for section in overview.sections {
            lines += ["## \(md(section.title))", ""]
            for group in section.groups {
                if let title = group.title { lines += ["### \(md(title))", ""] }
                for entry in group.entries {
                    lines.append("**\(md(entry.title))**" + (entry.isUnchecked ? " *(\(md(String(localized: "not checked"))))*" : ""))
                    lines.append("")
                    for field in entry.fields {
                        lines.append("- \(md(field.label)): \(md(field.value).replacingOccurrences(of: "\n", with: ", "))")
                    }
                    for document in entry.documents {
                        lines.append("- \(md(String(localized: "Document:"))) [\(md(document.fileName))](\(R.linkPath(document.packagePath)))")
                    }
                    lines.append("")
                }
                if !group.documents.isEmpty {
                    lines += ["*\(md(documentsLabel(group.entries.isEmpty)))*", ""]
                    lines += group.documents.map { "- [\(md($0.fileName))](\(R.linkPath($0.packagePath)))" }
                    lines.append("")
                }
            }
        }

        if !overview.missingCategories.isEmpty || !overview.notApplicable.isEmpty {
            lines += ["## " + md(String(localized: "Status of the Categories")), ""]
            if !overview.missingCategories.isEmpty {
                lines.append("**\(md(String(localized: "No papers yet:")))** \(md(overview.missingCategories.joined(separator: ", ")))  ")
            }
            if !overview.notApplicable.isEmpty {
                lines.append("**\(md(String(localized: "Doesn’t apply:")))** \(md(overview.notApplicable.joined(separator: ", ")))  ")
            }
            lines.append("")
        }

        lines += ["---", ""]
        lines += footerLines(overview).map { "*\(md($0))*  " }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    // MARK: Gemeinsame Texte

    static func metaLine(_ overview: EmergencyOverviewDocument) -> String {
        let count = overview.documentCount == 1
            ? String(localized: "1 document") : String(localized: "\(overview.documentCount) documents")
        let date = overview.createdAt.formatted(.dateTime.day().month(.wide).year().locale(R.locale))
        return String(localized: "\(count) · as of \(date)")
    }

    /// „Dokumente“ ohne Einträge in der Gruppe, sonst „Weitere Dokumente“.
    static func documentsLabel(_ withoutEntries: Bool) -> String {
        withoutEntries ? String(localized: "Documents") : String(localized: "More Documents")
    }

    static func uncheckedWarning(_ overview: EmergencyOverviewDocument) -> String {
        let count = overview.uncheckedCount
        return count == 1
            ? String(localized: "1 entry is not checked – the details were taken automatically from the documents and may contain errors. If in doubt, the document applies.")
            : String(localized: "\(count) entries are not checked – the details were taken automatically from the documents and may contain errors. If in doubt, the document applies.")
    }

    static func footerLines(_ overview: EmergencyOverviewDocument) -> [String] {
        var lines: [String] = []
        if overview.hasAutomaticEntries {
            lines.append(String(localized: "Some details were taken from the documents by a local language model."))
        }
        lines.append(String(localized: "This overview is not legal advice. Created with MacCortex."))
        return lines
    }
}
