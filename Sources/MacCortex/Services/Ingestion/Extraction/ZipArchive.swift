import Compression
import Foundation

/// Minimaler ZIP-Leser für Office-/OpenDocument-/iWork-Container.
/// Unterstützt „stored“ und „deflate“, kein ZIP64 und keine Verschlüsselung.
struct ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let flags: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    /// Schutz vor „ZIP-Bomben“: einzelne Einträge über dieser Größe werden abgelehnt.
    static let maxEntrySize = 256 * 1024 * 1024

    private let data: Data
    private(set) var entries: [String: Entry] = [:]

    var entryNames: [String] { entries.keys.sorted() }

    init(url: URL) throws {
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw ExtractionError.unreadable(error.localizedDescription)
        }
        try readCentralDirectory()
    }

    init(data: Data) throws {
        self.data = data
        try readCentralDirectory()
    }

    func contains(_ name: String) -> Bool { entries[name] != nil }

    func data(for name: String) throws -> Data {
        guard let entry = entries[name] else { throw ExtractionError.corrupt(String(localized: "Entry “\(name)” missing")) }
        if entry.flags & 0x1 != 0 { throw ExtractionError.passwordProtected }
        guard entry.uncompressedSize <= Self.maxEntrySize else { throw ExtractionError.corrupt(String(localized: "Entry too large")) }

        let header = entry.localHeaderOffset
        guard readUInt32(header) == 0x0403_4B50 else { throw ExtractionError.corrupt(String(localized: "Local header missing")) }
        let start = header + 30 + Int(readUInt16(header + 26)) + Int(readUInt16(header + 28))
        guard start + entry.compressedSize <= data.count else { throw ExtractionError.corrupt(String(localized: "Entry truncated")) }
        let compressed = data.subdata(in: data.startIndex + start ..< data.startIndex + start + entry.compressedSize)

        switch entry.method {
        case 0:
            return compressed
        case 8:
            return try Self.inflate(compressed, expectedSize: entry.uncompressedSize)
        default:
            throw ExtractionError.corrupt(String(localized: "Compression method \(entry.method) not supported"))
        }
    }

    func string(for name: String) throws -> String {
        String(decoding: try data(for: name), as: UTF8.self)
    }

    // MARK: Central Directory

    private mutating func readCentralDirectory() throws {
        guard data.count >= 22 else { throw ExtractionError.corrupt(String(localized: "Not a ZIP file")) }

        // End-of-Central-Directory-Record rückwärts suchen (max. 64 KB Kommentar).
        let lowerBound = max(0, data.count - 22 - 65_535)
        var eocd: Int?
        var position = data.count - 22
        while position >= lowerBound {
            if readUInt32(position) == 0x0605_4B50 { eocd = position; break }
            position -= 1
        }
        guard let eocd else { throw ExtractionError.corrupt(String(localized: "Not a ZIP file")) }

        let count = Int(readUInt16(eocd + 10))
        let directoryOffset = Int(readUInt32(eocd + 16))
        guard count != 0xFFFF, directoryOffset != 0xFFFF_FFFF else { throw ExtractionError.corrupt(String(localized: "ZIP64 is not supported")) }

        var offset = directoryOffset
        for _ in 0..<count {
            guard offset + 46 <= data.count, readUInt32(offset) == 0x0201_4B50 else {
                throw ExtractionError.corrupt(String(localized: "Directory damaged"))
            }
            let nameLength = Int(readUInt16(offset + 28))
            let extraLength = Int(readUInt16(offset + 30))
            let commentLength = Int(readUInt16(offset + 32))
            guard offset + 46 + nameLength <= data.count else { throw ExtractionError.corrupt(String(localized: "Directory damaged")) }

            let nameData = data.subdata(in: data.startIndex + offset + 46 ..< data.startIndex + offset + 46 + nameLength)
            let name = String(decoding: nameData, as: UTF8.self)
            entries[name] = Entry(
                name: name,
                method: readUInt16(offset + 10),
                flags: readUInt16(offset + 8),
                compressedSize: Int(readUInt32(offset + 20)),
                uncompressedSize: Int(readUInt32(offset + 24)),
                localHeaderOffset: Int(readUInt32(offset + 42))
            )
            offset += 46 + nameLength + extraLength + commentLength
        }
    }

    private func readUInt16(_ offset: Int) -> UInt16 {
        guard offset + 2 <= data.count else { return 0 }
        let index = data.startIndex + offset
        return UInt16(data[index]) | UInt16(data[index + 1]) << 8
    }

    private func readUInt32(_ offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        let index = data.startIndex + offset
        return UInt32(data[index]) | UInt32(data[index + 1]) << 8 | UInt32(data[index + 2]) << 16 | UInt32(data[index + 3]) << 24
    }

    /// Raw-Deflate (ohne zlib-Header) – genau das, was `COMPRESSION_ZLIB` erwartet.
    private static func inflate(_ compressed: Data, expectedSize: Int) throws -> Data {
        guard expectedSize > 0 else { return Data() }
        guard !compressed.isEmpty else { throw ExtractionError.corrupt(String(localized: "Empty entry")) }
        var output = Data(count: expectedSize)
        let written = output.withUnsafeMutableBytes { destination in
            compressed.withUnsafeBytes { source in
                compression_decode_buffer(
                    destination.bindMemory(to: UInt8.self).baseAddress!, expectedSize,
                    source.bindMemory(to: UInt8.self).baseAddress!, compressed.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written == expectedSize else { throw ExtractionError.corrupt(String(localized: "Decompression failed")) }
        return output
    }
}
