import CArchive
import Foundation
import Testing
@testable import MacCortex

@Suite("Mappen – Export", .serialized) // seriell: ein Test prüft, dass der Zwischenordner leer ist
struct CollectionExportTests {
    private let date = Date(timeIntervalSince1970: 1_796_000_000)

    private func item(_ path: String, copies: [String] = []) -> CollectionItem {
        CollectionItem(
            path: path, status: .accepted, score: 0.5, location: nil, passage: "", isKeywordMatch: false,
            isNew: false, addedAt: date, copies: copies, description: "Kurz."
        )
    }

    private func collection(name: String = "Prüfung & Co") -> DocumentCollection {
        DocumentCollection(
            id: 1, name: name, kind: .topic, topic: "Test", createdAt: date, updatedAt: date,
            lastRefresh: nil, summary: nil, includeSummary: true
        )
    }

    /// Liest ein ZIP mit libarchive: Eintragsname → (Inhalt, verschlüsselt).
    private func readZip(_ url: URL, password: String?) throws -> [String: (text: String, encrypted: Bool)] {
        let archive = try #require(archive_read_new())
        defer { archive_read_free(archive) }
        archive_read_support_format_zip(archive)
        if let password { archive_read_add_passphrase(archive, password) }
        guard archive_read_open_filename(archive, url.path, 65_536) == MC_ARCHIVE_OK else {
            throw ZipWriter.ZipError.failed("öffnen")
        }
        var result: [String: (String, Bool)] = [:]
        var entry: OpaquePointer?
        while archive_read_next_header(archive, &entry) == MC_ARCHIVE_OK {
            let name = String(cString: archive_entry_pathname_utf8(entry))
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while true {
                let count = archive_read_data(archive, &buffer, buffer.count)
                if count < 0 { throw ZipWriter.ZipError.failed(String(cString: archive_error_string(archive))) }
                if count == 0 { break }
                data.append(buffer, count: count)
            }
            result[name] = (String(decoding: data, as: UTF8.self), archive_entry_is_encrypted(entry) != 0)
        }
        return result
    }

    /// Erster lokaler Dateikopf: Bit 11 („Name in UTF-8“) und der Name als Bytes.
    /// Bytes statt String, weil Swift „Ü“ und „U + ¨“ als gleich ansieht – Windows aber nicht.
    private func firstEntry(_ url: URL) throws -> (utf8Flag: Bool, name: Data) {
        let data = try Data(contentsOf: url)
        #expect(data.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04]))
        let flags = UInt16(data[6]) | UInt16(data[7]) << 8
        let length = Int(data[26]) | Int(data[27]) << 8
        return (flags & 0x0800 != 0, data.subdata(in: 30..<(30 + length)))
    }

    private func makeFolder(in dir: TemporaryDirectory) throws -> URL {
        let folder = dir.url.appending(path: "Prüfung", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "Dokumente"), withIntermediateDirectories: true)
        try Data("<h1>Übersicht</h1>".utf8).write(to: folder.appending(path: "Übersicht.html"))
        try Data("Grüße".utf8).write(to: folder.appending(path: "Dokumente/Änderung.txt"))
        return folder
    }

    @Test func planSkipsMissingFilesAndFallsBackToCopies() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let present = try dir.write("A", to: "a.txt")
        let copy = try dir.write("B", to: "b-kopie.txt")
        let items = [
            item(present.path),
            item(dir.url.appending(path: "weg.txt").path),
            item(dir.url.appending(path: "b.txt").path, copies: [copy.path]),
        ]

        let plan = CollectionExporter.plan(collection: collection(), items: items, createdAt: date)

        #expect(plan.missing == ["weg.txt"])
        #expect(plan.files.map(\.packagePath) == ["Dokumente/a.txt", "Dokumente/b.txt"])
        #expect(plan.files.map(\.source.lastPathComponent) == ["a.txt", "b-kopie.txt"])
        #expect(plan.overview.documents.map(\.number) == [1, 2])
        #expect(plan.totalBytes == 2)
        #expect(plan.suggestedFileName(for: .diskImage) == "Prüfung & Co.dmg")
    }

    @Test(arguments: [ZipWriter.Encryption.none, .zipCrypto, .aes256])
    func zipRoundTripKeepsUmlautsAndEncrypts(encryption: ZipWriter.Encryption) throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let folder = try makeFolder(in: dir)
        let zip = dir.url.appending(path: "test.zip")
        let password: String? = encryption == .none ? nil : "geheim-123"

        try ZipWriter.write(folder: folder, to: zip, encryption: encryption, password: password)

        let entries = try readZip(zip, password: password)
        #expect(Set(entries.keys) == ["Prüfung/", "Prüfung/Dokumente/", "Prüfung/Übersicht.html", "Prüfung/Dokumente/Änderung.txt"])
        #expect(entries["Prüfung/Dokumente/Änderung.txt"]?.text == "Grüße")
        #expect(entries["Prüfung/Übersicht.html"]?.encrypted == (encryption != .none))
        let first = try firstEntry(zip)
        #expect(first.utf8Flag)
        #expect(first.name == Data("Pr\u{00FC}fung/".utf8)) // zusammengesetztes ü (NFC)
    }

    @Test func encryptedZipNeedsTheRightPassword() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let folder = try makeFolder(in: dir)
        let zip = dir.url.appending(path: "test.zip")
        try ZipWriter.write(folder: folder, to: zip, encryption: .aes256, password: "richtig")

        #expect(throws: (any Error).self) { try readZip(zip, password: "falsch") }
    }

    @Test func encryptedZipRequiresPassword() throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let folder = try makeFolder(in: dir)
        #expect(throws: ZipWriter.ZipError.self) {
            try ZipWriter.write(folder: folder, to: dir.url.appending(path: "x.zip"), encryption: .zipCrypto, password: "")
        }
    }

    @Test func createsEncryptedDiskImage() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let folder = try makeFolder(in: dir)
        let image = dir.url.appending(path: "test.dmg")

        try await DiskImage.create(from: folder, volumeName: "Prüfung", password: "geheim-123", to: image)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["isencrypted", image.path]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(text.contains("encrypted: YES"))
    }

    @Test func volumeNameIsShortAndSafe() {
        #expect(DiskImage.volumeName("Verträge: 2026/2027") == "Verträge- 2026-2027")
        #expect(DiskImage.volumeName(String(repeating: "x", count: 80)).count == 30)
    }

    @Test @MainActor func exportsPackageWithOverviewAndDocuments() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let doc = try dir.write("Inhalt", to: "Angebot.txt")
        let plan = CollectionExporter.plan(collection: collection(), items: [item(doc.path)], createdAt: date)
        let destination = dir.url.appending(path: "Export.zip")
        try Data("alt".utf8).write(to: destination) // wird ersetzt

        var phases: [CollectionExporter.Phase] = []
        try await CollectionExporter.export(plan, format: .plainZip, password: nil, to: destination) { phases.append($0) }

        let entries = try readZip(destination, password: nil)
        let root = "Prüfung & Co/"
        #expect(entries[root + "Dokumente/Angebot.txt"]?.text == "Inhalt")
        #expect(entries[root + "Übersicht.md"]?.text.contains("[Angebot.txt](Dokumente/Angebot.txt)") == true)
        #expect(entries[root + "Übersicht.html"]?.text.contains("Dokumente/Angebot.txt") == true)
        #expect(entries[root + "Übersicht.pdf"]?.text.hasPrefix("%PDF") == true)
        #expect(phases.first == .copying(done: 0, total: 1))
        #expect(phases.last == .packing(.plainZip))
        // Der Zwischenordner mit den unverschlüsselten Kopien ist wieder weg.
        let staging = CollectionsController.temporaryFolder(CollectionsController.exportFolderName)
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? []
        #expect(leftovers.isEmpty)
    }

    @Test @MainActor func exportsEmergencyPackageWithCategoryFolders() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let police = try dir.write("Haftpflicht", to: "Police.pdf")
        let bescheid = try dir.write("Steuer", to: "Bescheid.pdf")
        var first = item(police.path)
        first.category = "insurance-liability"
        var second = item(bescheid.path)
        second.category = "taxes"
        let notfall = DocumentCollection(
            id: 2, name: "Notfall", kind: .emergency, topic: EmergencyCategories.topic, createdAt: date,
            updatedAt: date, lastRefresh: nil
        )
        let plan = CollectionExporter.emergencyPlan(
            collection: notfall, categories: EmergencyCategories.defaults, items: [first, second], entries: [],
            createdAt: date
        )
        let destination = dir.url.appending(path: "Notfall.zip")
        try await CollectionExporter.export(plan, format: .aesZip, password: "geheim-123", to: destination) { _ in }

        let entries = try readZip(destination, password: "geheim-123")
        #expect(entries["Notfall/Dokumente/01 Versicherungen/01 Haftpflicht/Police.pdf"]?.text == "Haftpflicht")
        #expect(entries["Notfall/Dokumente/02 Steuern/Bescheid.pdf"]?.text == "Steuer")
        #expect(entries["Notfall/Dokumente/01 Versicherungen/01 Haftpflicht/Police.pdf"]?.encrypted == true)
        #expect(entries["Notfall/Übersicht.html"]?.text.contains("Notfallmappe") == true)
        #expect(entries["Notfall/Übersicht.pdf"]?.text.hasPrefix("%PDF") == true)
    }
}
