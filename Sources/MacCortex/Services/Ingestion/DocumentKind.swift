import Foundation

/// Unterstützte Dokumenttypen, erkannt über die Dateiendung.
enum DocumentKind: String, Sendable, CaseIterable {
    case plainText, markdown, pdf
    case docx, doc, rtf, odt
    case pptx, xlsx, ods
    case pages, keynote, numbers
    /// Bilddatei – ihr Text wird per Texterkennung gelesen (abschaltbar, siehe `ScanConfiguration`).
    case image

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "txt", "text": self = .plainText
        case "md", "markdown": self = .markdown
        case "pdf": self = .pdf
        case "docx": self = .docx
        case "doc": self = .doc
        case "rtf": self = .rtf
        case "odt": self = .odt
        case "pptx": self = .pptx
        case "xlsx": self = .xlsx
        case "ods": self = .ods
        case "pages": self = .pages
        case "key": self = .keynote
        case "numbers": self = .numbers
        case "jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "webp", "gif", "bmp": self = .image
        default: return nil
        }
    }

    init?(url: URL) {
        self.init(fileExtension: url.pathExtension)
    }

    var isIWork: Bool { [.pages, .keynote, .numbers].contains(self) }

    /// Alle Endungen dieses Typs, kleingeschrieben (Gegenstück zu `init(fileExtension:)`).
    var fileExtensions: [String] {
        switch self {
        case .plainText: ["txt", "text"]
        case .markdown: ["md", "markdown"]
        case .pdf: ["pdf"]
        case .docx: ["docx"]
        case .doc: ["doc"]
        case .rtf: ["rtf"]
        case .odt: ["odt"]
        case .pptx: ["pptx"]
        case .xlsx: ["xlsx"]
        case .ods: ["ods"]
        case .pages: ["pages"]
        case .keynote: ["key"]
        case .numbers: ["numbers"]
        case .image: ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "webp", "gif", "bmp"]
        }
    }

    var displayName: String {
        switch self {
        case .plainText: "Text"
        case .markdown: "Markdown"
        case .pdf: "PDF"
        case .docx: "Word"
        case .doc: String(localized: "Word (legacy)")
        case .rtf: "RTF"
        case .odt: "OpenDocument Text"
        case .pptx: "PowerPoint"
        case .xlsx: "Excel"
        case .ods: String(localized: "OpenDocument Spreadsheet")
        case .pages: "Pages"
        case .keynote: "Keynote"
        case .numbers: "Numbers"
        case .image: String(localized: "Image")
        }
    }
}
