import Foundation

struct SyncProgress: Sendable, Equatable {
    enum Phase: Sendable, Equatable {
        case scanning
        case indexing
    }

    var phase: Phase
    var processed = 0
    var total = 0
    var currentFile: String?
}

struct SyncSummary: Sendable, Equatable {
    var added = 0
    var updated = 0
    var unchanged = 0
    var deleted = 0
    var noText = 0
    var failed = 0
    /// Nur in der Cloud oder zu groß.
    var skipped = 0
    /// Nach einem Versionssprung neu extrahiert, Inhalt geändert → neu eingebettet.
    var reprocessed = 0
    /// Nach einem Versionssprung neu extrahiert, Inhalt gleich → nur Versionsstand aktualisiert.
    var refreshed = 0
    /// Verschoben (gleicher Inhalt und Name an neuem Ort) – Ergebnisse übernommen, nichts neu berechnet.
    var moved = 0
    /// Identische Kopie einer vorhandenen Datei – Ergebnisse übernommen.
    var copied = 0
    /// Umbenannt – Text übernommen, nur unter neuem Namen neu eingebettet.
    var renamed = 0
    /// Dateien, die nur über ihren Namen auffindbar sind: neu, geändert oder entfernt.
    var namesChanged = 0
    /// Gelesene Bilder ohne brauchbaren Text – bleiben über ihren Namen auffindbar.
    var imagesWithoutText = 0
    /// Alter → neuer Pfad verschobener und umbenannter Dateien (für Mappen und Chats).
    var moves: [String: String] = [:]
    var duration: TimeInterval = 0

    var changedAnything: Bool {
        added + updated + deleted + noText + failed + skipped + reprocessed + refreshed + moved + copied + renamed
            + namesChanged + imagesWithoutText > 0
    }
}

enum SyncError: LocalizedError, Equatable {
    case embeddingModelMismatch(indexed: String, selected: String)
    case embeddingModelMissing(String)
    case dimensionMismatch(expected: Int, actual: Int)
    case ollamaUnavailable

    var errorDescription: String? {
        switch self {
        case .embeddingModelMismatch(let indexed, let selected):
            String(localized: "The index was built with “\(OllamaModel.normalizedName(indexed))”, but “\(OllamaModel.normalizedName(selected))” is selected.")
        case .embeddingModelMissing(let model):
            String(localized: "The embedding model “\(OllamaModel.normalizedName(model))” is not installed.")
        case .dimensionMismatch(let expected, let actual):
            String(localized: "The embedding model returns \(actual) instead of \(expected) dimensions.")
        case .ollamaUnavailable:
            String(localized: "Ollama is not reachable – the sync was paused.")
        }
    }
}

/// Hält die Pipeline zwischen zwei Dateien an, bis `resume()` aufgerufen wird.
actor PauseGate {
    private var isPaused = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func pause() { isPaused = true }

    func resume() {
        isPaused = false
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume() }
    }

    func waitIfPaused() async {
        guard isPaused else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

/// Inkrementelle Synchronisation: Scan → Abgleich → Extraktion → Chunking → Embedding → Speichern.
/// Jede Datei wird atomar gespeichert; Abbruch oder Ausfall von Ollama hinterlässt keinen halben Zustand.
struct IndexingPipeline: Sendable {
    let store: IndexStore
    let gate: PauseGate
    var scanner = FileScanner()
    var extraction = DocumentExtraction()
    var chunker = Chunker()
    var batchSize = 16
    /// Aktueller Verarbeitungsstand je Format (in Tests überschreibbar).
    var processingVersion: @Sendable (DocumentKind) -> Int = { ProcessingVersion.current(for: $0) }

    func run(
        configuration: ScanConfiguration,
        embedder: TextEmbedder,
        progress: @Sendable (SyncProgress) async -> Void
    ) async throws -> SyncSummary {
        let started = Date()
        var summary = SyncSummary()

        // 1. Passt das gewählte Modell zum bestehenden Index?
        let indexedModel = try await store.meta(.embeddingModel)
        if let indexedModel,
           OllamaModel.normalizedName(indexedModel) != OllamaModel.normalizedName(embedder.modelName),
           try await store.stats().hasEmbeddings {
            throw SyncError.embeddingModelMismatch(indexed: indexedModel, selected: embedder.modelName)
        }
        var expectedDimensions = try await store.meta(.embeddingDimensions).flatMap(Int.init)

        // 2. Scan und Abgleich.
        await progress(SyncProgress(phase: .scanning))
        var scan = try scanner.scan(configuration)
        // Bilder und andere Dateien in Mediatheken (Cover, Filme) gleicht `MediaIndexer` ab.
        let libraryRoots = try await store.mediaLibraries().map(\.rootPath)
        scan.files.removeAll { $0.kind == .image && NameOnlyFiles.isInLibrary($0.path, libraryRoots: libraryRoots) }
        scan.otherFiles.removeAll { NameOnlyFiles.isInLibrary($0.path, libraryRoots: libraryRoots) }

        let allKnown = try await store.allFiles()
        // Einträge nur mit Namen gehören zum Dokument-Abgleich, wenn ihr Pfad jetzt ein Dokument ist
        // (ein Bild, das gelesen wird – auch eines ohne erkannten Text); alle übrigen zum Namens-Abgleich.
        let documentPaths = Set(scan.files.map(\.path))
        let existing = allKnown.filter { $0.value.status != .nameOnly || documentPaths.contains($0.key) }
        let changes = ChangeDetector.diff(scan: scan, existing: existing, currentVersion: processingVersion)
        summary.unchanged = changes.unchangedCount

        // 2b. Namen der übrigen Dateien (z. B. Bilder) – ohne Lesen und Einbetten, deshalb vor den Dokumenten.
        //     War ein Pfad bisher ein Dokument (etwa ein Bild bei ausgeschalteter Texterkennung), wird er ersetzt.
        let names = ChangeDetector.nameDiff(
            otherFiles: scan.otherFiles,
            existing: allKnown.filter { $0.value.status == .nameOnly && !documentPaths.contains($0.key) },
            unreadableRoots: scan.unreadableRoots
        )
        let formerDocuments = names.upserts.map(\.path).filter { allKnown[$0].map { $0.status != .nameOnly } ?? false }
        try await store.delete(paths: formerDocuments)
        try await store.deleteNameOnly(paths: names.deletedPaths)
        try await store.saveNameOnly(names.upserts, indexedAt: Date().timeIntervalSince1970)
        summary.namesChanged = names.upserts.count + names.deletedPaths.count

        // 3. Reine Status-Vermerke. Verschwundene Dateien werden erst am Ende gelöscht –
        //    bis dahin können sie Quelle eines Umzugs sein.
        for file in changes.toMark {
            let status: FileStatus = file.availability == .cloudOnly ? .cloudOnly : .tooLarge
            try await store.save(record(for: file, hash: nil, status: status), chunks: [])
            summary.skipped += 1
        }
        // Schon im Namens-Abgleich ersetzt – nicht noch einmal löschen.
        var pendingDeletes = Set(changes.deletedPaths).subtracting(formerDocuments)
        var renamedSources = Set<String>()

        do {
            // 4. Verschoben, kopiert, umbenannt: gleicher Inhalt (SHA-256) wie eine bekannte Datei.
            let reuse = try await reuseKnownContent(
                changes.toProcess, existing: existing, deletedPaths: pendingDeletes
            )
            summary.moved = reuse.moved
            summary.copied = reuse.copied
            summary.moves = reuse.moves
            pendingDeletes.subtract(reuse.movedSources)
            renamedSources = reuse.renamedSources

            // 5. Neue und geänderte Dateien (Umbenannte ohne erneutes Lesen).
            let total = reuse.remaining.count
            for (index, file) in reuse.remaining.enumerated() {
                await gate.waitIfPaused()
                try Task.checkCancellation()
                await progress(SyncProgress(phase: .indexing, processed: index, total: total, currentFile: file.url.lastPathComponent))
                try await process(
                    file, previous: existing[file.path], knownHash: reuse.hashes[file.path],
                    textSource: reuse.textSources[file.path], embedder: embedder,
                    expectedDimensions: &expectedDimensions, summary: &summary
                )
            }
            await progress(SyncProgress(phase: .indexing, processed: total, total: total))
        } catch {
            // Auch bei Abbruch oder Fehler: verschwundene Dateien nicht in der Suche stehen lassen.
            try? await store.delete(paths: pendingDeletes.sorted())
            throw error
        }

        try await store.delete(paths: pendingDeletes.sorted())
        summary.deleted = pendingDeletes.subtracting(renamedSources).count

        try await store.setMeta(.lastSync, String(Date().timeIntervalSince1970))
        summary.duration = Date().timeIntervalSince(started)
        return summary
    }

    // MARK: Bekannte Inhalte übernehmen

    /// Ergebnis der Übernahme: was erledigt ist und was noch eingelesen werden muss.
    struct ReusePlan {
        /// Noch zu verarbeiten (normal oder – mit `textSources` – nur neu einzubetten).
        var remaining: [ScannedFile] = []
        /// Schon berechnete Prüfsummen je neuem Pfad.
        var hashes: [String: String] = [:]
        /// Neuer Pfad → Datei, deren gespeicherte Texte übernommen werden (`isRename`: Quelle ist verschwunden).
        var textSources: [String: (record: FileRecord, isRename: Bool)] = [:]
        var moves: [String: String] = [:]
        /// Per Pfadänderung umgezogen – gibt es unter dem alten Pfad nicht mehr.
        var movedSources = Set<String>()
        /// Verschwundene Quellen, deren Inhalt unter neuem Namen weiterlebt – am Ende löschen.
        var renamedSources = Set<String>()
        var moved = 0
        var copied = 0
    }

    /// Neue Pfade mit dem Inhalt (SHA-256) einer bekannten Datei übernehmen statt neu zu berechnen:
    /// - verschoben (Quelle verschwunden, gleicher Name): nur Pfad ändern,
    /// - Kopie (Quelle vorhanden, gleicher Name): Chunks samt Embeddings kopieren,
    /// - anderer Name: Texte übernehmen, unter neuem Namen neu einbetten (in `process`).
    /// Übernommen wird nur, was mit dem aktuellen Verarbeitungsstand und als gleiches Format eingelesen wurde.
    func reuseKnownContent(
        _ files: [ScannedFile], existing: [String: FileRecord], deletedPaths: Set<String>
    ) async throws -> ReusePlan {
        var plan = ReusePlan()
        var vanished: [String: [FileRecord]] = [:]
        var present: [String: FileRecord] = [:]
        for record in existing.values {
            guard let hash = record.hash, isReusable(record) else { continue }
            if deletedPaths.contains(record.path) {
                vanished[hash, default: []].append(record)
            } else if present[hash].map({ record.path < $0.path }) ?? true {
                present[hash] = record
            }
        }
        guard !vanished.isEmpty || !present.isEmpty else {
            plan.remaining = files
            return plan
        }
        for hash in vanished.keys { vanished[hash]?.sort { $0.path < $1.path } }
        let now = Date().timeIntervalSince1970

        for file in files {
            // Geänderte Datei am alten Ort → normal verarbeiten.
            guard existing[file.path] == nil else {
                plan.remaining.append(file)
                continue
            }
            try Task.checkCancellation()
            guard let hash = try? FileHasher.sha256(of: file.url, isPackage: file.isPackage) else {
                plan.remaining.append(file)
                continue
            }
            plan.hashes[file.path] = hash

            let name = file.url.lastPathComponent
            func fits(_ record: FileRecord) -> Bool { DocumentKind(url: URL(fileURLWithPath: record.path)) == file.kind }
            func sameName(_ record: FileRecord) -> Bool { (record.path as NSString).lastPathComponent == name }

            var candidates = vanished[hash] ?? []
            let index = candidates.firstIndex { fits($0) && sameName($0) } ?? candidates.firstIndex(where: fits)
            let source = index.map { candidates.remove(at: $0) }
            vanished[hash] = candidates
            let copySource = present[hash].flatMap { fits($0) ? $0 : nil }

            if let source, sameName(source) {
                try await store.move(from: source.path, to: file.path, size: file.size, mtime: file.mtime, indexedAt: now)
                plan.movedSources.insert(source.path)
                plan.moves[source.path] = file.path
                plan.moved += 1
            } else if let copySource, sameName(copySource) {
                let chunks = try await store.storedChunks(path: copySource.path)
                try await store.save(
                    record(for: file, hash: hash, status: copySource.status, contentHash: copySource.contentHash),
                    chunks: chunks
                )
                if let source {
                    // Umbenannt, aber eine gleichnamige Kopie gibt es schon: deren Ergebnisse nehmen.
                    plan.renamedSources.insert(source.path)
                    plan.moves[source.path] = file.path
                    plan.moved += 1
                } else {
                    plan.copied += 1
                }
            } else if let source {
                plan.renamedSources.insert(source.path)
                plan.moves[source.path] = file.path
                plan.textSources[file.path] = (source, true)
                plan.remaining.append(file)
            } else if let copySource {
                plan.textSources[file.path] = (copySource, false)
                plan.remaining.append(file)
            } else {
                plan.remaining.append(file)
            }
        }
        return plan
    }

    private func isReusable(_ record: FileRecord) -> Bool {
        guard record.status == .indexed || record.status == .noText || record.status == .nameOnly,
              let kind = DocumentKind(url: URL(fileURLWithPath: record.path)) else { return false }
        return record.processingVersion >= processingVersion(kind)
    }

    // MARK: Eine Datei verarbeiten

    /// Eine neue oder geänderte Datei lesen, zerlegen, einbetten und atomar speichern.
    /// Mit `textSource` werden deren gespeicherte Texte übernommen und nur neu eingebettet –
    /// ohne erneutes Lesen oder Texterkennung.
    private func process(
        _ file: ScannedFile,
        previous: FileRecord?,
        knownHash: String?,
        textSource: (record: FileRecord, isRename: Bool)?,
        embedder: TextEmbedder,
        expectedDimensions: inout Int?,
        summary: inout SyncSummary
    ) async throws {
        let version = processingVersion(file.kind)
        let hash: String
        if let knownHash {
            hash = knownHash
        } else {
            do {
                hash = try FileHasher.sha256(of: file.url, isPackage: file.isPackage)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try await store.save(record(for: file, hash: nil, status: .failed, version: version, error: error.localizedDescription), chunks: [])
                summary.failed += 1
                return
            }
        }

        // Datei unverändert (gleicher Hash): nur Zeitstempel – es sei denn, die Verarbeitung ist veraltet.
        var isUpgrade = false
        if let previous, previous.hash == hash, previous.status != .cloudOnly, previous.status != .tooLarge {
            if previous.processingVersion >= version {
                try await store.touch(path: file.path, size: file.size, mtime: file.mtime)
                summary.unchanged += 1
                return
            }
            isUpgrade = true
        }
        let wasIndexed = isUpgrade && previous?.status == .indexed

        var stored: [StoredChunk] = []
        if let textSource { stored = try await store.storedChunks(path: textSource.record.path) }

        let chunks: [TextChunk]
        let contentHash: String
        if let textSource, textSource.record.status == .noText || textSource.record.status == .nameOnly || !stored.isEmpty {
            chunks = stored.map { TextChunk(location: $0.location, text: $0.text) }
            contentHash = textSource.record.contentHash ?? ProcessingVersion.contentHash(of: chunks)
        } else {
            let document: ExtractedDocument
            do {
                document = try extraction.extract(file)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if wasIndexed {
                    // Neue Extraktion scheitert, alte Inhalte waren gut → behalten statt verlieren.
                    try await store.markProcessed(path: file.path, version: version, size: file.size, mtime: file.mtime)
                    summary.refreshed += 1
                } else {
                    try await store.save(record(for: file, hash: hash, status: .failed, version: version, error: error.localizedDescription), chunks: [])
                    summary.failed += 1
                }
                return
            }

            chunks = chunker.chunks(for: document)
            contentHash = ProcessingVersion.contentHash(of: chunks)

            // Versionssprung ohne inhaltliche Änderung: keine neuen Embeddings nötig.
            if isUpgrade, let previous, previous.contentHash == contentHash {
                try await store.markProcessed(path: file.path, version: version, size: file.size, mtime: file.mtime)
                summary.refreshed += 1
                return
            }
        }

        guard !chunks.isEmpty else {
            // Ein Bild ohne brauchbaren Text (die meisten Fotos) ist kein Problem: über den Namen auffindbar.
            let status: FileStatus = file.kind == .image ? .nameOnly : .noText
            try await store.save(record(for: file, hash: hash, status: status, version: version, contentHash: contentHash), chunks: [])
            if file.kind == .image { summary.imagesWithoutText += 1 } else { summary.noText += 1 }
            return
        }

        let vectors: [[Float]]
        do {
            vectors = try await embed(chunks, fileName: file.url.lastPathComponent, embedder: embedder)
        } catch let error as SyncError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try await store.save(record(for: file, hash: hash, status: .failed, version: version, error: error.localizedDescription), chunks: [])
            summary.failed += 1
            return
        }

        // Dimension beim ersten Mal festhalten, danach prüfen.
        let dimensions = vectors.first?.count ?? 0
        if let expected = expectedDimensions, expected != dimensions {
            throw SyncError.dimensionMismatch(expected: expected, actual: dimensions)
        }
        if expectedDimensions == nil {
            expectedDimensions = dimensions
            try await store.setMeta(.embeddingModel, embedder.modelName)
            try await store.setMeta(.embeddingDimensions, String(dimensions))
        }

        let storedChunks = zip(chunks, vectors).enumerated().map { ordinal, pair in
            StoredChunk(ordinal: ordinal, location: pair.0.location, text: pair.0.text, embedding: pair.1)
        }
        try await store.save(record(for: file, hash: hash, status: .indexed, version: version, contentHash: contentHash), chunks: storedChunks)
        if let textSource {
            if textSource.isRename { summary.renamed += 1 } else { summary.copied += 1 }
        } else if previous == nil || previous?.status == .nameOnly {
            // Auch ein Bild, das bisher nur über den Namen bekannt war, ist neu im Index.
            summary.added += 1
        } else if isUpgrade {
            summary.reprocessed += 1
        } else {
            summary.updated += 1
        }
    }

    private func embed(_ chunks: [TextChunk], fileName: String, embedder: TextEmbedder) async throws -> [[Float]] {
        let inputs = chunks.map { Chunker.embeddingInput(for: $0, fileName: fileName) }
        var vectors: [[Float]] = []
        vectors.reserveCapacity(inputs.count)
        var start = 0
        while start < inputs.count {
            try Task.checkCancellation()
            let batch = Array(inputs[start..<min(start + batchSize, inputs.count)])
            do {
                vectors += try await embedder.embed(batch)
            } catch OllamaError.notReachable {
                throw SyncError.ollamaUnavailable
            } catch OllamaError.modelNotFound {
                throw SyncError.embeddingModelMissing(embedder.modelName)
            }
            start += batchSize
        }
        guard vectors.count == inputs.count else { throw OllamaError.invalidResponse }
        return vectors
    }

    private func record(
        for file: ScannedFile,
        hash: String?,
        status: FileStatus,
        version: Int? = nil,
        contentHash: String? = nil,
        error: String? = nil
    ) -> FileRecord {
        FileRecord(
            path: file.path, size: file.size, mtime: file.mtime, hash: hash,
            status: status, error: error, chunkCount: 0, indexedAt: Date().timeIntervalSince1970,
            processingVersion: version ?? processingVersion(file.kind), contentHash: contentHash
        )
    }
}
