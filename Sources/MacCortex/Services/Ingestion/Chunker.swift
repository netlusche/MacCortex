import Foundation
import NaturalLanguage

struct TextChunk: Sendable, Equatable {
    var location: String?
    var text: String
}

/// Zerlegt extrahierte Dokumente strukturbewusst in Chunks:
/// Fließtext an Absatz-/Satzgrenzen mit Überlappung, Folien einzeln,
/// Tabellen in Zeilenblöcken mit wiederholter Kopfzeile. Sehr kleine Chunks werden zusammengelegt.
struct Chunker: Sendable {
    var targetSize = 1_000
    var maxSize = 1_500
    var overlap = 150
    var minSize = 200

    func chunks(for document: ExtractedDocument) -> [TextChunk] {
        var chunks: [TextChunk] = []
        for section in document.sections {
            switch section {
            case .prose(let location, let text):
                chunks += splitProse(text, location: location)
            case .slide(let number, let title, let body, let notes):
                var text = [title, body.nilIfEmpty].compactMap { $0 }.joined(separator: "\n")
                if let notes {
                    text += (text.isEmpty ? "" : "\n\n") + "Notizen: " + notes
                }
                chunks += splitProse(text, location: "Folie \(number)")
            case .table(let sheet, let rows):
                chunks += splitTable(rows, sheet: sheet)
            }
        }
        return mergeSmall(chunks)
    }

    /// Text, der tatsächlich eingebettet wird: Dateiname und Fundstelle als Kontext.
    static func embeddingInput(for chunk: TextChunk, fileName: String) -> String {
        var header = "Datei: \(fileName)\n"
        if let location = chunk.location { header += "Abschnitt: \(location)\n" }
        return header + "\n" + chunk.text
    }

    // MARK: Fließtext

    func splitProse(_ text: String, location: String?) -> [TextChunk] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        guard text.count > maxSize else { return [TextChunk(location: location, text: text)] }

        let units = text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .flatMap { $0.count > maxSize ? splitLongParagraph($0) : [$0] }

        var result: [TextChunk] = []
        var current: [String] = []
        var currentLength = 0

        for unit in units {
            if !current.isEmpty, currentLength + unit.count + 1 > targetSize {
                let emitted = current.joined(separator: "\n")
                result.append(TextChunk(location: location, text: emitted))
                let tail = overlapTail(of: emitted)
                current = (!tail.isEmpty && tail.count + unit.count + 1 <= maxSize) ? [tail] : []
                currentLength = current.first?.count ?? 0
            }
            current.append(unit)
            currentLength += unit.count + 1
        }
        if !current.isEmpty {
            result.append(TextChunk(location: location, text: current.joined(separator: "\n")))
        }
        return result
    }

    /// Lange Absätze an Satzgrenzen teilen; überlange Sätze hart an Wortgrenzen.
    private func splitLongParagraph(_ paragraph: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = paragraph
        var pieces: [String] = []
        tokenizer.enumerateTokens(in: paragraph.startIndex..<paragraph.endIndex) { range, _ in
            let sentence = paragraph[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { pieces += hardSplit(sentence) }
            return true
        }
        return pieces.isEmpty ? hardSplit(paragraph) : pieces
    }

    private func hardSplit(_ text: String) -> [String] {
        var rest = Substring(text)
        var pieces: [String] = []
        while rest.count > maxSize {
            let limit = rest.index(rest.startIndex, offsetBy: targetSize)
            let cut = rest[..<limit].lastIndex(where: \.isWhitespace) ?? limit
            let piece = rest[..<cut].trimmingCharacters(in: .whitespaces)
            if !piece.isEmpty { pieces.append(piece) }
            rest = rest[cut...].drop(while: \.isWhitespace)
        }
        let last = rest.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { pieces.append(last) }
        return pieces
    }

    /// Ende des vorigen Chunks (~`overlap` Zeichen), beginnend an einer Wortgrenze.
    private func overlapTail(of text: String) -> String {
        guard overlap > 0, text.count > overlap * 2 else { return "" }
        let suffix = text.suffix(overlap)
        guard let boundary = suffix.firstIndex(where: \.isWhitespace) else { return "" }
        return suffix[boundary...].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Tabellen

    func splitTable(_ rows: [[String]], sheet: String) -> [TextChunk] {
        guard let headerRow = rows.first else { return [] }
        let header = line(headerRow)
        let dataRows = rows.dropFirst()
        guard !dataRows.isEmpty else { return [TextChunk(location: "Blatt \(sheet)", text: header)] }

        var result: [TextChunk] = []
        var lines: [String] = []
        var length = header.count
        var firstRow = 2

        func emit(lastRow: Int) {
            guard !lines.isEmpty else { return }
            let range = firstRow == lastRow ? "Zeile \(firstRow)" : "Zeilen \(firstRow)–\(lastRow)"
            result.append(TextChunk(location: "Blatt \(sheet), \(range)", text: ([header] + lines).joined(separator: "\n")))
        }

        for (offset, row) in dataRows.enumerated() {
            let rowNumber = offset + 2
            var text = line(row)
            if text.count > maxSize { text = String(text.prefix(maxSize)) + "…" }
            if !lines.isEmpty, length + text.count + 1 > targetSize {
                emit(lastRow: rowNumber - 1)
                lines = []
                length = header.count
                firstRow = rowNumber
            }
            lines.append(text)
            length += text.count + 1
        }
        emit(lastRow: dataRows.count + 1)
        return result
    }

    private func line(_ row: [String]) -> String {
        row.map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | ")
    }

    // MARK: Zusammenlegen

    private func mergeSmall(_ chunks: [TextChunk]) -> [TextChunk] {
        var result: [TextChunk] = []
        for chunk in chunks {
            if let last = result.last,
               last.text.count < minSize || chunk.text.count < minSize,
               last.text.count + chunk.text.count + 2 <= targetSize {
                result[result.count - 1] = TextChunk(
                    location: Self.combine(last.location, chunk.location),
                    text: last.text + "\n\n" + chunk.text
                )
            } else {
                result.append(chunk)
            }
        }
        return result
    }

    /// „Folie 3“ + „Folie 4“ → „Folie 3–4“; sonst „A – B“.
    static func combine(_ first: String?, _ second: String?) -> String? {
        guard let first else { return second }
        guard let second, first != second else { return first }
        if let a = numbered(first), let b = numbered(second), a.label == b.label {
            return "\(a.label) \(a.start)–\(b.end)"
        }
        return "\(first) – \(second)"
    }

    private static func numbered(_ text: String) -> (label: String, start: Int, end: Int)? {
        let parts = text.split(separator: " ")
        guard parts.count == 2 else { return nil }
        let numbers = parts[1].split(separator: "–").compactMap { Int($0) }
        guard let start = numbers.first, let end = numbers.last else { return nil }
        return (String(parts[0]), start, end)
    }
}
