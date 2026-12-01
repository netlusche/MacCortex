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
    var duration: TimeInterval = 0

    var changedAnything: Bool { added + updated + deleted + noText + failed + skipped > 0 }
}

enum SyncError: LocalizedError, Equatable {
    case embeddingModelMismatch(indexed: String, selected: String)
    case embeddingModelMissing(String)
    case dimensionMismatch(expected: Int, actual: Int)
    case ollamaUnavailable

    var errorDescription: String? {
        switch self {
        case .embeddingModelMismatch(let indexed, let selected):
            "Der Index wurde mit „\(OllamaModel.normalizedName(indexed))“ erstellt, gewählt ist „\(OllamaModel.normalizedName(selected))“."
        case .embeddingModelMissing(let model):
            "Das Embedding-Modell „\(OllamaModel.normalizedName(model))“ ist nicht installiert."
        case .dimensionMismatch(let expected, let actual):
            "Das Embedding-Modell liefert \(actual) statt \(expected) Dimensionen."
        case .ollamaUnavailable:
            "Ollama ist nicht erreichbar – der Sync wurde angehalten."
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
           try await store.stats().chunkCount > 0 {
            throw SyncError.embeddingModelMismatch(indexed: indexedModel, selected: embedder.modelName)
        }
        var expectedDimensions = try await store.meta(.embeddingDimensions).flatMap(Int.init)

        // 2. Scan und Abgleich.
        await progress(SyncProgress(phase: .scanning))
        let scan = try scanner.scan(configuration)
        let existing = try await store.allFiles()
        let changes = ChangeDetector.diff(scan: scan, existing: existing)
        summary.unchanged = changes.unchangedCount

        // 3. Entfernte Dateien und reine Status-Vermerke.
        try await store.delete(paths: changes.deletedPaths)
        summary.deleted = changes.deletedPaths.count
        for file in changes.toMark {
            let status: FileStatus = file.availability == .cloudOnly ? .cloudOnly : .tooLarge
            try await store.save(record(for: file, hash: nil, status: status), chunks: [])
            summary.skipped += 1
        }

        // 4. Neue und geänderte Dateien.
        let total = changes.toProcess.count
        for (index, file) in changes.toProcess.enumerated() {
            await gate.waitIfPaused()
            try Task.checkCancellation()
            await progress(SyncProgress(phase: .indexing, processed: index, total: total, currentFile: file.url.lastPathComponent))

            let previous = existing[file.path]
            let hash: String
            do {
                hash = try FileHasher.sha256(of: file.url, isPackage: file.isPackage)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try await store.save(record(for: file, hash: nil, status: .failed, error: error.localizedDescription), chunks: [])
                summary.failed += 1
                continue
            }

            // Nur Zeitstempel geändert, Inhalt identisch.
            if let previous, previous.hash == hash, previous.status != .cloudOnly, previous.status != .tooLarge {
                try await store.touch(path: file.path, size: file.size, mtime: file.mtime)
                summary.unchanged += 1
                continue
            }

            let document: ExtractedDocument
            do {
                document = try extraction.extract(file)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try await store.save(record(for: file, hash: hash, status: .failed, error: error.localizedDescription), chunks: [])
                summary.failed += 1
                continue
            }

            let chunks = chunker.chunks(for: document)
            guard !chunks.isEmpty else {
                try await store.save(record(for: file, hash: hash, status: .noText), chunks: [])
                summary.noText += 1
                continue
            }

            let vectors: [[Float]]
            do {
                vectors = try await embed(chunks, fileName: file.url.lastPathComponent, embedder: embedder)
            } catch let error as SyncError {
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try await store.save(record(for: file, hash: hash, status: .failed, error: error.localizedDescription), chunks: [])
                summary.failed += 1
                continue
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

            let stored = zip(chunks, vectors).enumerated().map { ordinal, pair in
                StoredChunk(ordinal: ordinal, location: pair.0.location, text: pair.0.text, embedding: pair.1)
            }
            try await store.save(record(for: file, hash: hash, status: .indexed), chunks: stored)
            if previous == nil { summary.added += 1 } else { summary.updated += 1 }
        }

        await progress(SyncProgress(phase: .indexing, processed: total, total: total))
        try await store.setMeta(.lastSync, String(Date().timeIntervalSince1970))
        summary.duration = Date().timeIntervalSince(started)
        return summary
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

    private func record(for file: ScannedFile, hash: String?, status: FileStatus, error: String? = nil) -> FileRecord {
        FileRecord(
            path: file.path, size: file.size, mtime: file.mtime, hash: hash,
            status: status, error: error, chunkCount: 0, indexedAt: Date().timeIntervalSince1970
        )
    }
}
