import Foundation

/// Wie eine Mappe weitergegeben wird.
enum CollectionExportFormat: String, CaseIterable, Identifiable, Sendable {
    /// AES-256-verschlüsseltes Disk-Image – empfohlen.
    case diskImage
    /// ZIP mit AES-256 – stark, braucht beim Empfänger ein Zusatzprogramm.
    case aesZip
    /// ZIP mit klassischer Verschlüsselung (ZipCrypto) – öffnet überall, schwach.
    case classicZip
    /// ZIP ohne Verschlüsselung.
    case plainZip

    var id: String { rawValue }

    var isEncrypted: Bool { self != .plainZip }
    var fileExtension: String { self == .diskImage ? "dmg" : "zip" }
}

/// Was exportiert wird: Übersicht und die Dateien, die es noch gibt.
struct CollectionExportPlan: Sendable {
    struct File: Sendable, Equatable {
        /// Vorhandene Datei (das Dokument selbst oder eine identische Kopie).
        let source: URL
        /// Pfad im Paket, z. B. „Dokumente/Angebot.pdf“.
        let packagePath: String
        let size: Int64
    }

    let overview: CollectionOverview
    let files: [File]
    /// Dateinamen aufgenommener Dokumente, die es nicht mehr gibt – sie werden weggelassen.
    let missing: [String]
    /// Notfallmappe: Notfall-Übersicht mit Einträgen; die Dokumente liegen in Ordnern je Kategorie.
    var emergency: EmergencyOverviewDocument? = nil

    var isEmergency: Bool { emergency != nil }
    var title: String { emergency?.title ?? overview.title }
    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
    /// Vorgeschlagener Dateiname, z. B. „PV Anlage.dmg“.
    func suggestedFileName(for format: CollectionExportFormat) -> String {
        CollectionsController.fileSafeName(title) + "." + format.fileExtension
    }

    /// Notfallmappen werden nur verschlüsselt weitergegeben.
    var formats: [CollectionExportFormat] {
        isEmergency ? CollectionExportFormat.allCases.filter(\.isEncrypted) : CollectionExportFormat.allCases
    }

    func html() -> String { emergency.map(EmergencyOverviewRenderer.html) ?? OverviewRenderer.html(overview) }
    func markdown() -> String { emergency.map(EmergencyOverviewRenderer.markdown) ?? OverviewRenderer.markdown(overview) }
}

/// Baut das Paket (Übersicht als PDF, HTML und Markdown + Ordner „Dokumente“) und verpackt es.
///
/// Das Paket entsteht in einem temporären Ordner und wird danach sofort gelöscht – auch bei Abbruch
/// oder Fehler. Es enthält unverschlüsselte Kopien; Reste früherer Abstürze räumt der App-Start ab.
enum CollectionExporter {
    enum Phase: Equatable, Sendable {
        case copying(done: Int, total: Int)
        case overview
        case packing(CollectionExportFormat)
    }

    static var overviewBaseName: String { String(localized: "Overview") }

    /// Prüft, welche aufgenommenen Dokumente es noch gibt. Fehlt ein Dokument, wird eine identische Kopie genommen.
    static func plan(collection: DocumentCollection, items: [CollectionItem], createdAt: Date = .now) -> CollectionExportPlan {
        let fileManager = FileManager.default
        var available: [(item: CollectionItem, source: URL)] = []
        var missing: [String] = []
        for item in items {
            if let path = ([item.path] + item.copies).first(where: { fileManager.fileExists(atPath: $0) }) {
                available.append((item, URL(fileURLWithPath: path)))
            } else {
                missing.append(item.fileName)
            }
        }
        let overview = CollectionOverview.make(collection: collection, items: available.map(\.item), createdAt: createdAt)
        let files = zip(available, overview.documents).map { entry, document in
            let size = (try? entry.source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return CollectionExportPlan.File(source: entry.source, packagePath: document.packagePath, size: Int64(size))
        }
        return CollectionExportPlan(overview: overview, files: files, missing: missing)
    }

    /// Notfallmappe: wie `plan`, aber mit Notfall-Übersicht und nummerierten Ordnern je Kategorie.
    static func emergencyPlan(
        collection: DocumentCollection, categories: [EmergencyCategory], items: [CollectionItem],
        entries: [EmergencyEntry], createdAt: Date = .now
    ) -> CollectionExportPlan {
        let fileManager = FileManager.default
        var available: [(item: CollectionItem, source: URL)] = []
        var missing: [String] = []
        for item in items {
            if let path = ([item.path] + item.copies).first(where: { fileManager.fileExists(atPath: $0) }) {
                available.append((item, URL(fileURLWithPath: path)))
            } else {
                missing.append(item.fileName)
            }
        }
        let (document, packagePaths) = EmergencyOverviewDocument.make(
            collection: collection, categories: categories, items: available.map(\.item), entries: entries,
            createdAt: createdAt
        )
        let files = available.compactMap { entry -> CollectionExportPlan.File? in
            guard let packagePath = packagePaths[entry.item.path] else { return nil }
            let size = (try? entry.source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return CollectionExportPlan.File(source: entry.source, packagePath: packagePath, size: Int64(size))
        }
        return CollectionExportPlan(
            overview: CollectionOverview.make(collection: collection, items: available.map(\.item), createdAt: createdAt),
            files: files, missing: missing, emergency: document
        )
    }

    /// Erstellt das Paket und legt das Ergebnis unter `destination` ab (eine vorhandene Datei wird ersetzt).
    static func export(
        _ plan: CollectionExportPlan, format: CollectionExportFormat, password: String?, to destination: URL,
        progress: @escaping @MainActor @Sendable (Phase) -> Void
    ) async throws {
        guard !plan.files.isEmpty else { throw CollectionError.emptyOverview }
        if format.isEncrypted, (password ?? "").isEmpty { throw ExportError.missingPassword }

        let fileManager = FileManager.default
        let staging = CollectionsController.temporaryFolder(CollectionsController.exportFolderName)
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fileManager.removeItem(at: staging) }

        let root = staging.appending(path: CollectionsController.fileSafeName(plan.title), directoryHint: .isDirectory)
        try fileManager.createDirectory(
            at: root.appending(path: CollectionOverview.documentsFolder, directoryHint: .isDirectory),
            withIntermediateDirectories: true
        )

        // 1. Dokumente kopieren (auf APFS meist ein Klon, also schnell).
        for (index, file) in plan.files.enumerated() {
            await progress(.copying(done: index, total: plan.files.count))
            try Task.checkCancellation()
            let target = root.appending(path: file.packagePath)
            // Notfallmappe: Ordner je Kategorie („Dokumente/01 Versicherungen/02 Hausrat …“).
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.copyItem(at: file.source, to: target)
        }

        // 2. Übersicht in drei Formaten.
        await progress(.overview)
        let html = plan.html()
        try Data(html.utf8).write(to: root.appending(path: overviewBaseName + ".html"))
        try Data(plan.markdown().utf8).write(to: root.appending(path: overviewBaseName + ".md"))
        try await OverviewPDFRenderer.render(html: html, to: root.appending(path: overviewBaseName + ".pdf"))
        try Task.checkCancellation()

        // 3. Verpacken – erst im temporären Ordner, dann an den Zielort. So bleibt dort nie eine halbe Datei liegen.
        await progress(.packing(format))
        let output = staging.appending(path: "export." + format.fileExtension)
        switch format {
        case .diskImage:
            try await DiskImage.create(from: root, volumeName: plan.title, password: password ?? "", to: output)
        case .aesZip:
            try ZipWriter.write(folder: root, to: output, encryption: .aes256, password: password)
        case .classicZip:
            try ZipWriter.write(folder: root, to: output, encryption: .zipCrypto, password: password)
        case .plainZip:
            try ZipWriter.write(folder: root, to: output, encryption: .none, password: nil)
        }
        try Task.checkCancellation()

        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: output)
        } else {
            try fileManager.moveItem(at: output, to: destination)
        }
    }

    enum ExportError: LocalizedError {
        case missingPassword

        var errorDescription: String? {
            switch self {
            case .missingPassword: String(localized: "Please enter a password.")
            }
        }
    }
}

/// Verschlüsselte Disk-Images über `hdiutil`. Das Passwort geht über die Standardeingabe, nicht über Argumente.
enum DiskImage {
    enum DiskImageError: LocalizedError {
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .failed(let message): String(localized: "The disk image could not be created (\(message)).")
            }
        }
    }

    static func create(from folder: URL, volumeName: String, password: String, to destination: URL) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = [
            "create", "-quiet",
            "-encryption", "AES-256", "-stdinpass",
            "-srcfolder", folder.path,
            "-volname", Self.volumeName(volumeName),
            "-fs", "APFS", "-format", "UDZO", "-ov",
            destination.path,
        ]
        let input = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors

        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                    return
                }
                // Ohne abschließenden Zeilenumbruch – sonst gehört er zum Passwort.
                input.fileHandleForWriting.write(Data(password.utf8))
                try? input.fileHandleForWriting.close()
            }
        } onCancel: {
            process.terminate()
        }
        try Task.checkCancellation()
        guard status == 0 else {
            let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw DiskImageError.failed(message.isEmpty ? String(localized: "Error \(status)") : message)
        }
    }

    /// Name, unter dem das geöffnete Disk-Image im Finder erscheint.
    static func volumeName(_ title: String) -> String {
        let safe = CollectionsController.fileSafeName(title)
        return String(safe.prefix(30)).trimmingCharacters(in: .whitespaces)
    }
}
