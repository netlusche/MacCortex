import Accelerate
import Foundation

/// Exakte Cosine-Suche im Arbeitsspeicher.
/// Alle Vektoren werden beim Aufbau normiert; eine Suche ist dann eine einzige
/// Matrix-Vektor-Multiplikation (Accelerate) plus Top-k-Auswahl.
struct VectorIndex: Sendable {
    struct Match: Sendable, Equatable {
        let chunkID: Int64
        let score: Float
    }

    static let empty = VectorIndex(EmbeddingMatrix(chunkIDs: [], dimensions: 0, values: []))

    let chunkIDs: [Int64]
    let dimensions: Int
    private let matrix: [Float]
    private let rowByChunkID: [Int64: Int]
    /// Nur diese Zeilen kommen als Treffer in Frage (Suchbereich einer Mappe); nil = alle.
    private var allowedRows: [Bool]?
    private var allowedCount: Int?

    var count: Int { chunkIDs.count }
    var isEmpty: Bool { (allowedCount ?? chunkIDs.count) == 0 }
    var isRestricted: Bool { allowedRows != nil }

    init(_ embeddings: EmbeddingMatrix) {
        chunkIDs = embeddings.chunkIDs
        dimensions = embeddings.dimensions
        var matrix = embeddings.values
        let dimensions = embeddings.dimensions
        if dimensions > 0 {
            matrix.withUnsafeMutableBufferPointer { buffer in
                for row in 0..<(buffer.count / dimensions) {
                    Self.normalize(buffer.baseAddress! + row * dimensions, count: dimensions)
                }
            }
        }
        self.matrix = matrix
        rowByChunkID = Dictionary(embeddings.chunkIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Derselbe Index, aber nur `chunkIDs` kommen als Treffer in Frage. Die Vektoren werden nicht kopiert.
    func restricted(to allowed: Set<Int64>) -> VectorIndex {
        var copy = self
        var rows = [Bool](repeating: false, count: chunkIDs.count)
        var count = 0
        for id in allowed {
            guard let row = rowByChunkID[id], !rows[row] else { continue }
            rows[row] = allowedRows?[row] ?? true
            if rows[row] { count += 1 }
        }
        copy.allowedRows = rows
        copy.allowedCount = count
        return copy
    }

    /// Kommt der Chunk als Treffer in Frage (im Index und im Suchbereich)?
    func allows(_ chunkID: Int64) -> Bool {
        guard let row = rowByChunkID[chunkID] else { return false }
        return allowedRows?[row] ?? true
    }

    /// Normierter Vektor eines Abschnitts – unabhängig vom Suchbereich (für „Ähnliche Dokumente“).
    func vector(of chunkID: Int64) -> [Float]? {
        guard let row = rowByChunkID[chunkID], dimensions > 0 else { return nil }
        return Array(matrix[(row * dimensions)..<((row + 1) * dimensions)])
    }

    /// Normierter Mittelwert mehrerer Vektoren; nil bei leerer Liste.
    static func mean(_ vectors: [[Float]]) -> [Float]? {
        guard let first = vectors.first else { return nil }
        var sum = [Float](repeating: 0, count: first.count)
        for vector in vectors where vector.count == sum.count {
            vDSP_vadd(sum, 1, vector, 1, &sum, 1, vDSP_Length(sum.count))
        }
        sum.withUnsafeMutableBufferPointer { normalize($0.baseAddress!, count: $0.count) }
        return sum
    }

    /// Cosine-Ähnlichkeit einzelner Chunks zur Anfrage (z. B. für reine Stichworttreffer).
    func similarity(of ids: [Int64], to query: [Float]) -> [Int64: Float] {
        guard !isEmpty, query.count == dimensions else { return [:] }
        var normalizedQuery = query
        normalizedQuery.withUnsafeMutableBufferPointer { Self.normalize($0.baseAddress!, count: dimensions) }
        var result: [Int64: Float] = [:]
        matrix.withUnsafeBufferPointer { matrixBuffer in
            for id in ids {
                guard let row = rowByChunkID[id], allowedRows?[row] ?? true else { continue }
                var dot: Float = 0
                vDSP_dotpr(matrixBuffer.baseAddress! + row * dimensions, 1, normalizedQuery, 1, &dot, vDSP_Length(dimensions))
                result[id] = dot
            }
        }
        return result
    }

    /// Die `limit` ähnlichsten Chunks, absteigend nach Score (Cosine, −1…1).
    func search(_ query: [Float], limit: Int) -> [Match] {
        guard !isEmpty, limit > 0, query.count == dimensions else { return [] }

        var normalizedQuery = query
        normalizedQuery.withUnsafeMutableBufferPointer { Self.normalize($0.baseAddress!, count: dimensions) }

        var scores = [Float](repeating: 0, count: count)
        matrix.withUnsafeBufferPointer { matrixBuffer in
            normalizedQuery.withUnsafeBufferPointer { queryBuffer in
                scores.withUnsafeMutableBufferPointer { scoreBuffer in
                    // (count × dimensions) · (dimensions × 1) = (count × 1)
                    vDSP_mmul(
                        matrixBuffer.baseAddress!, 1,
                        queryBuffer.baseAddress!, 1,
                        scoreBuffer.baseAddress!, 1,
                        vDSP_Length(count), 1, vDSP_Length(dimensions)
                    )
                }
            }
        }
        if let allowedRows {
            for row in scores.indices where !allowedRows[row] { scores[row] = -.infinity }
        }
        return Self.topMatches(scores: scores, ids: chunkIDs, limit: limit)
    }

    /// Top-k ohne vollständiges Sortieren: kleine, sortierte Bestenliste.
    static func topMatches(scores: [Float], ids: [Int64], limit: Int) -> [Match] {
        var best: [Match] = []
        best.reserveCapacity(limit + 1)
        for (index, score) in scores.enumerated() {
            guard score.isFinite else { continue }
            if best.count == limit, let last = best.last, score <= last.score { continue }
            let match = Match(chunkID: ids[index], score: score)
            let position = best.firstIndex { $0.score < score } ?? best.count
            best.insert(match, at: position)
            if best.count > limit { best.removeLast() }
        }
        return best
    }

    private static func normalize(_ pointer: UnsafeMutablePointer<Float>, count: Int) {
        var sumOfSquares: Float = 0
        vDSP_svesq(pointer, 1, &sumOfSquares, vDSP_Length(count))
        guard sumOfSquares > 0 else { return }
        var scale = 1 / sqrt(sumOfSquares)
        vDSP_vsmul(pointer, 1, &scale, pointer, 1, vDSP_Length(count))
    }
}
