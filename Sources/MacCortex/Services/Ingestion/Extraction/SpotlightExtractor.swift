import Foundation
import PDFKit

/// Nutzt die Spotlight-Importer von macOS (`mdimport -t -d3`) und liest `kMDItemTextContent`.
/// Fallback für Formate ohne eigenen Parser, vor allem iWork.
struct SpotlightExtractor: DocumentExtractor {
    var timeout: TimeInterval = 60

    func extract(from url: URL) throws -> ExtractedDocument {
        let output = try Self.runImporter(path: url.path, timeout: timeout)
        let raw = Self.textContent(fromImporterOutput: output) ?? ""
        let text = Self.removingMediaFileNames(raw).normalizedForIndexing
        let sections: [DocumentSection] = text.isEmpty ? [] : [.prose(location: nil, text: text)]
        return ExtractedDocument(sections: sections, method: "Spotlight")
    }

    static func runImporter(path: String, timeout: TimeInterval) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdimport")
        process.arguments = ["-t", "-d3", path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            throw ExtractionError.unreadable("mdimport: \(error.localizedDescription)")
        }

        let pid = process.processIdentifier
        let watchdog = DispatchWorkItem { kill(pid, SIGKILL) }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()

        if process.terminationReason == .uncaughtSignal { throw ExtractionError.timeout }
        return String(decoding: data, as: UTF8.self)
    }

    /// Schneidet den String-Wert von `kMDItemTextContent = "…";` aus der Debug-Ausgabe
    /// und dekodiert die Escapes (`\n`, `\"`, `\U00e4` …).
    static func textContent(fromImporterOutput output: String) -> String? {
        let marker = "kMDItemTextContent = \""
        guard let markerRange = output.range(of: marker) else { return nil }

        var literal = "\""
        var escaped = false
        for character in output[markerRange.upperBound...] {
            literal.append(character)
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                break
            }
        }
        guard literal.count >= 2, literal.last == "\"" else { return nil }

        // Old-Style-Plist-String – Foundation kennt die Escape-Regeln.
        if let value = try? PropertyListSerialization.propertyList(from: Data(literal.utf8), format: nil) as? String {
            return value
        }
        return manualUnescape(String(literal.dropFirst().dropLast()))
    }

    /// iWork-Importer liefern auch die Namen eingebetteter Medien (`Bild-01.jpeg`) – reines Rauschen für die Suche.
    static func removingMediaFileNames(_ text: String) -> String {
        let pattern = #"^\S.{0,150}\.(jpe?g|png|gif|tiff?|heic|bmp|svg|pdf|mov|mp4|m4v|m4a|mp3|wav|aiff?)$"#
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { line in
                line.trimmingCharacters(in: .whitespaces)
                    .range(of: pattern, options: [.regularExpression, .caseInsensitive]) == nil
            }
            .joined(separator: "\n")
    }

    /// Fallback, falls der Plist-Parser scheitert.
    static func manualUnescape(_ text: String) -> String {
        var result = ""
        var utf16Buffer: [UInt16] = []
        var iterator = Array(text).makeIterator()

        func flushUTF16() {
            if !utf16Buffer.isEmpty {
                result += String(decoding: utf16Buffer, as: UTF16.self)
                utf16Buffer.removeAll()
            }
        }

        while let character = iterator.next() {
            guard character == "\\" else {
                flushUTF16()
                result.append(character)
                continue
            }
            guard let next = iterator.next() else { break }
            switch next {
            case "n": flushUTF16(); result.append("\n")
            case "t": flushUTF16(); result.append("\t")
            case "r": flushUTF16(); result.append("\n")
            case "U", "u":
                let hex = String((0..<4).compactMap { _ in iterator.next() })
                if let value = UInt16(hex, radix: 16) { utf16Buffer.append(value) }
            default: flushUTF16(); result.append(next)
            }
        }
        flushUTF16()
        return result
    }
}

/// iWork: Spotlight-Text; Fallback auf eine eingebettete Vorschau-PDF.
struct IWorkExtractor: DocumentExtractor {
    var isPackage = false

    func extract(from url: URL) throws -> ExtractedDocument {
        var spotlightResult: ExtractedDocument?
        var spotlightError: Error?
        do {
            let result = try SpotlightExtractor().extract(from: url)
            if !result.isEmpty { return result }
            spotlightResult = result
        } catch {
            spotlightError = error
        }

        if let pdfData = previewPDF(url), let document = PDFDocument(data: pdfData) {
            let result = try PDFExtractor.extract(document, method: "iWork-Vorschau-PDF")
            if !result.isEmpty { return result }
        }
        if let spotlightResult { return spotlightResult }
        throw spotlightError ?? ExtractionError.unsupported
    }

    private func previewPDF(_ url: URL) -> Data? {
        if isPackage {
            return try? Data(contentsOf: url.appending(path: "QuickLook/Preview.pdf"))
        }
        guard let zip = try? ZipArchive(url: url),
              let name = zip.entryNames.first(where: { $0.lowercased().hasSuffix("preview.pdf") }) else { return nil }
        return try? zip.data(for: name)
    }
}
