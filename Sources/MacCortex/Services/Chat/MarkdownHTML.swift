import Foundation

/// Wandelt das Markdown einer Chat-Antwort in HTML – so viel, wie Sprachmodelle üblicherweise schreiben:
/// Überschriften, Aufzählungen und nummerierte Listen (eine Ebene Einrückung), Zitate, Codeblöcke,
/// einfache Tabellen, Trennlinien; im Text fett, kursiv, Code. Was nicht passt, bleibt lesbarer Text.
/// Quellenverweise [1], [O2] werden zu Sprungmarken, wenn `citationLink` ein Ziel liefert.
enum MarkdownHTML {
    static func convert(_ markdown: String, citationLink: (String) -> String? = { _ in nil }) -> String {
        var html: [String] = []
        var paragraph: [String] = []
        /// Offene Listen von außen nach innen: Art und Einrückung.
        var lists: [(tag: String, indent: Int)] = []
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")

        func inline(_ text: String) -> String { inlineHTML(text, citationLink: citationLink) }
        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            html.append("<p>" + paragraph.map(inline).joined(separator: "<br>") + "</p>")
            paragraph = []
        }
        func closeLists(downTo indent: Int = -1) {
            while let last = lists.last, last.indent > indent {
                html.append("</li></\(last.tag)>")
                lists.removeLast()
            }
        }
        func closeAll() {
            flushParagraph()
            closeLists()
        }

        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            index += 1

            if trimmed.isEmpty {
                flushParagraph()
                // Leerzeile innerhalb einer Liste beendet sie nur, wenn danach kein Listenpunkt folgt.
                if !lists.isEmpty, !(index < lines.count && listItem(lines[index]) != nil) { closeLists() }
                continue
            }

            // Codeblock
            if trimmed.hasPrefix("```") {
                closeAll()
                var code: [String] = []
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[index])
                    index += 1
                }
                index += 1
                html.append("<pre><code>" + OverviewRenderer.escapeHTML(code.joined(separator: "\n")) + "</code></pre>")
                continue
            }

            // Überschrift
            let hashes = trimmed.prefix { $0 == "#" }.count
            if (1...6).contains(hashes), trimmed.dropFirst(hashes).first == " " {
                closeAll()
                let tag = hashes <= 2 ? "h3" : "h4"
                html.append("<\(tag)>" + inline(trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces)) + "</\(tag)>")
                continue
            }

            // Trennlinie
            if ["---", "***", "___"].contains(trimmed.replacingOccurrences(of: " ", with: "")) {
                closeAll()
                html.append("<hr>")
                continue
            }

            // Tabelle: Kopfzeile, Trennzeile aus |---|, dann Zeilen mit |
            if trimmed.hasPrefix("|"), index < lines.count, isTableSeparator(lines[index]) {
                closeAll()
                index += 1
                var rows = [cells(trimmed)]
                while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(cells(lines[index]))
                    index += 1
                }
                var table = "<table><thead><tr>" + rows[0].map { "<th>\(inline($0))</th>" }.joined() + "</tr></thead><tbody>"
                for row in rows.dropFirst() {
                    table += "<tr>" + row.map { "<td>\(inline($0))</td>" }.joined() + "</tr>"
                }
                html.append(table + "</tbody></table>")
                continue
            }

            // Zitat
            if trimmed.hasPrefix(">") {
                closeAll()
                var quote = [String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)]
                while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    quote.append(String(lines[index].trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                html.append("<blockquote>" + quote.map(inline).joined(separator: "<br>") + "</blockquote>")
                continue
            }

            // Listenpunkt
            if let item = listItem(line) {
                flushParagraph()
                if let last = lists.last, indent > last.indent {
                    // tiefer eingerückt: neue, verschachtelte Liste im offenen Punkt
                    html.append(item.start.map { "<\(item.tag) start=\"\($0)\">" } ?? "<\(item.tag)>")
                    lists.append((item.tag, indent))
                } else {
                    closeLists(downTo: indent)
                    if let last = lists.last, last.indent == indent, last.tag == item.tag {
                        html.append("</li>")
                    } else {
                        if let last = lists.last, last.indent == indent { closeLists(downTo: indent - 1) }
                        html.append(item.start.map { $0 == 1 ? "<\(item.tag)>" : "<\(item.tag) start=\"\($0)\">" } ?? "<\(item.tag)>")
                        lists.append((item.tag, indent))
                    }
                }
                html.append("<li>" + inline(item.text))
                continue
            }

            // Fortsetzung eines Listenpunkts (eingerückt) oder Absatz
            if !lists.isEmpty, indent > 0, paragraph.isEmpty {
                html.append("<br>" + inline(trimmed))
                continue
            }
            closeLists()
            paragraph.append(trimmed)
        }
        closeAll()
        return html.joined(separator: "\n")
    }

    // MARK: Zeilen

    private static let bulletPattern = try! NSRegularExpression(pattern: #"^\s*[-*•+]\s+(.*)$"#)
    private static let numberPattern = try! NSRegularExpression(pattern: #"^\s*(\d{1,3})[.)]\s+(.*)$"#)

    private static func listItem(_ line: String) -> (tag: String, start: Int?, text: String)? {
        let range = NSRange(line.startIndex..., in: line)
        if let match = bulletPattern.firstMatch(in: line, range: range), let text = Range(match.range(at: 1), in: line) {
            return ("ul", nil, String(line[text]))
        }
        if let match = numberPattern.firstMatch(in: line, range: range),
           let number = Range(match.range(at: 1), in: line), let text = Range(match.range(at: 2), in: line) {
            return ("ol", Int(line[number]), String(line[text]))
        }
        return nil
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("|"), trimmed.contains("-") else { return false }
        return trimmed.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    // MARK: Im Text

    private static let codePattern = try! NSRegularExpression(pattern: "`([^`]+)`")
    private static let boldPattern = try! NSRegularExpression(pattern: #"\*\*(.+?)\*\*|__(.+?)__"#)
    private static let italicPattern = try! NSRegularExpression(pattern: #"(?<![*\w])\*(?![\s*])(.+?)(?<![\s*])\*(?![*\w])"#)
    private static let linkPattern = try! NSRegularExpression(pattern: #"\[([^\]]+)\]\((?:[^)\s]+)\)"#)

    /// Fett, kursiv, Code und Quellenverweise; alles andere wird maskiert.
    static func inlineHTML(_ text: String, citationLink: (String) -> String?) -> String {
        // Code zuerst herausnehmen, damit darin nichts formatiert wird.
        var codes: [String] = []
        var working = replace(codePattern, in: text) { groups in
            codes.append(groups[1] ?? "")
            return "\u{E000}\(codes.count - 1)\u{E001}"
        }
        // Markdown-Links: nur der Text (Ziele aus Modellantworten sind selten sinnvoll).
        working = replace(linkPattern, in: working) { $0[1] ?? "" }
        var result = OverviewRenderer.escapeHTML(working)
        result = replace(ChatPrompt.citationPattern, in: result) { groups in
            let citations = ChatPrompt.citations(inGroup: groups[1] ?? "")
            return citations.map { citation in
                let reference = citation.isFolder ? "O\(citation.number)" : String(citation.number)
                return citationLink(reference).map { "<a class=\"cite\" href=\"\($0)\">[\(reference)]</a>" } ?? "[\(reference)]"
            }.joined()
        }
        result = replace(boldPattern, in: result) { "<strong>" + ($0[1] ?? $0[2] ?? "") + "</strong>" }
        result = replace(italicPattern, in: result) { "<em>" + ($0[1] ?? "") + "</em>" }
        for (index, code) in codes.enumerated() {
            result = result.replacingOccurrences(of: "\u{E000}\(index)\u{E001}", with: "<code>" + OverviewRenderer.escapeHTML(code) + "</code>")
        }
        return result
    }

    /// Ersetzt jeden Treffer; `transform` bekommt die Gruppen (0 = ganzer Treffer, nil = nicht beteiligt).
    private static func replace(_ pattern: NSRegularExpression, in text: String, _ transform: ([String?]) -> String) -> String {
        let nsText = text as NSString
        var result = ""
        var last = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            result += nsText.substring(with: NSRange(location: last, length: match.range.location - last))
            let groups = (0..<match.numberOfRanges).map { index -> String? in
                let range = match.range(at: index)
                return range.location == NSNotFound ? nil : nsText.substring(with: range)
            }
            result += transform(groups)
            last = match.range.location + match.range.length
        }
        return result + nsText.substring(from: last)
    }
}
