import CArchive
import Foundation

/// Schreibt ZIP-Archive mit der libarchive von macOS – ohne oder mit Verschlüsselung.
///
/// Das Passwort geht direkt an die Bibliothek, nie über Prozessargumente (die wären für andere Programme sichtbar).
/// Dateinamen werden als UTF-8 gekennzeichnet, damit Umlaute auch unter Windows richtig ankommen.
enum ZipWriter {
    enum Encryption: Sendable {
        case none
        /// Klassische ZIP-Verschlüsselung („ZipCrypto“) – öffnet fast jedes Programm, aber schwach.
        case zipCrypto
        /// AES-256 (WinZip-Format) – stark, braucht beim Empfänger z. B. 7-Zip oder Keka.
        case aes256

        fileprivate var option: String? {
            switch self {
            case .none: nil
            case .zipCrypto: "zipcrypt"
            case .aes256: "aes256"
            }
        }
    }

    enum ZipError: LocalizedError {
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .failed(let message): String(localized: "The ZIP archive could not be written (\(message)).")
            }
        }
    }

    /// Packt den Ordner `folder` samt Inhalt nach `destination`. Im Archiv liegt alles unter dem Ordnernamen.
    /// `onFile` meldet jede fertig geschriebene Datei (für einen Fortschritt).
    static func write(
        folder: URL, to destination: URL, encryption: Encryption, password: String?,
        onFile: @Sendable () -> Void = {}
    ) throws {
        guard let archive = archive_write_new() else { throw ZipError.failed(String(localized: "libarchive not available")) }
        defer { archive_write_free(archive) }

        try check(archive_write_set_format_zip(archive), archive)
        var options = "zip:hdrcharset=UTF-8"
        if let method = encryption.option {
            guard let password, !password.isEmpty else { throw ZipError.failed(String(localized: "Password missing")) }
            options += ",zip:encryption=\(method)"
            try check(archive_write_set_options(archive, options), archive)
            try check(archive_write_set_passphrase(archive, password), archive)
        } else {
            try check(archive_write_set_options(archive, options), archive)
        }
        try check(archive_write_open_filename(archive, destination.path), archive)

        let root = folder.standardizedFileURL
        let rootName = root.lastPathComponent.precomposedStringWithCanonicalMapping
        try addDirectory(rootName, modified: modificationDate(of: root), to: archive)

        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else {
            throw ZipError.failed(String(localized: "Folder not readable"))
        }
        // Feste Reihenfolge – gleiche Mappe, gleiches Archiv.
        let urls = enumerator.compactMap { $0 as? URL }.sorted { $0.path < $1.path }
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        for url in urls {
            try Task.checkCancellation()
            let relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count))
            let entryName = (rootName + "/" + relative).precomposedStringWithCanonicalMapping
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isDirectory == true {
                try addDirectory(entryName, modified: values.contentModificationDate, to: archive)
            } else {
                try addFile(url, name: entryName, size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate, to: archive)
                onFile()
            }
        }
        try check(archive_write_close(archive), archive)
    }

    private static func addDirectory(_ name: String, modified: Date?, to archive: OpaquePointer) throws {
        let entry = archive_entry_new()
        defer { archive_entry_free(entry) }
        archive_entry_set_pathname(entry, name + "/")
        archive_entry_set_filetype(entry, UInt32(MC_AE_IFDIR))
        archive_entry_set_perm(entry, 0o755)
        archive_entry_set_mtime(entry, time_t((modified ?? .now).timeIntervalSince1970), 0)
        try check(archive_write_header(archive, entry), archive)
        try check(archive_write_finish_entry(archive), archive)
    }

    private static func addFile(_ url: URL, name: String, size: Int64, modified: Date?, to archive: OpaquePointer) throws {
        let entry = archive_entry_new()
        defer { archive_entry_free(entry) }
        archive_entry_set_pathname(entry, name)
        archive_entry_set_filetype(entry, UInt32(MC_AE_IFREG))
        archive_entry_set_perm(entry, 0o644)
        archive_entry_set_size(entry, size)
        archive_entry_set_mtime(entry, time_t((modified ?? .now).timeIntervalSince1970), 0)
        try check(archive_write_header(archive, entry), archive)

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            let written = chunk.withUnsafeBytes { archive_write_data(archive, $0.baseAddress, $0.count) }
            if written < 0 { throw ZipError.failed(errorString(archive)) }
        }
        try check(archive_write_finish_entry(archive), archive)
    }

    private static func modificationDate(of url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private static func check(_ status: Int32, _ archive: OpaquePointer) throws {
        // Warnungen (z. B. Zeichensatz) sind kein Abbruchgrund.
        if status < MC_ARCHIVE_WARN { throw ZipError.failed(errorString(archive)) }
    }

    private static func errorString(_ archive: OpaquePointer) -> String {
        archive_error_string(archive).map { String(cString: $0) } ?? String(localized: "unknown error")
    }
}
