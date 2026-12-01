import CryptoKit
import Foundation

enum FileHasher {
    /// SHA-256 als Hex-String. Dateien werden blockweise gelesen;
    /// bei Ordner-Paketen fließen relative Pfade, Größen und Änderungsdaten ein.
    static func sha256(of url: URL, isPackage: Bool = false) throws -> String {
        var hasher = SHA256()
        if isPackage {
            let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
            let base = url.path
            var entries: [String] = []
            if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) {
                for case let item as URL in enumerator {
                    guard let values = try? item.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                    let relative = String(item.path.dropFirst(base.count))
                    let mtime = values.contentModificationDate?.timeIntervalSince1970 ?? 0
                    entries.append("\(relative)|\(values.fileSize ?? 0)|\(mtime)")
                }
            }
            for entry in entries.sorted() {
                hasher.update(data: Data(entry.utf8))
            }
        } else {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            while let block = try handle.read(upToCount: 1 << 20), !block.isEmpty {
                try Task.checkCancellation()
                hasher.update(data: block)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
