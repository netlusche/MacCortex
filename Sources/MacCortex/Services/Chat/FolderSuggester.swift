import Foundation

/// Ein Ordner, der zur Frage passt – wird im Chat zur Quelle [O1], [O2] ….
struct FolderSuggestion: Sendable, Equatable {
    /// Absoluter Pfad, ohne abschließenden Schrägstrich.
    let path: String
    /// Gefundene Dokumente zum Thema in diesem Ordner (samt Unterordnern); Kopien zählen einmal.
    var matchCount: Int
    /// Eingelesene Dateien im Ordner (samt Unterordnern).
    var fileCount: Int
    /// Dateinamen der besten Treffer – ohne Treffer die ersten Dateien im Ordner.
    var examples: [String]
    /// Unterordner mit den meisten Treffern.
    var subfolders: [String]
    /// Wie gut der Name passt: Stichwort vor sinngemäß vor gar nicht.
    var nameMatch: NameMatch
    var nameMatches: Bool { nameMatch != .none }
    var score: Double
    /// Notfallmappe: Kategorien, zu denen der Ordner gehört.
    var categories: [String] = []
    /// Ränge der gefundenen Dokumente in diesem Ordner – für den Abgleich mit Kopien in anderen Ordnern.
    var documents: Set<Int> = []
    /// Die Datei, die am ehesten gemeint ist: der beste Treffer im Ordner, ohne Treffer die einzige Datei
    /// eines kleinen Ordners („Thesis Notts“ mit einer PDF, deren Text das Wort „Thesis“ nicht enthält).
    var leadFile: String? = nil
}

extension FolderSuggestion {
    /// Rangstufe des Ordnernamens – entscheidet vor der Trefferzahl.
    enum NameMatch: Int, Sendable, Comparable {
        case none = 0, semantic = 1, keyword = 2
        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Namensstufe zuerst, dann Wert, dann Pfad.
    static func ranking(_ lhs: FolderSuggestion, _ rhs: FolderSuggestion) -> Bool {
        if lhs.nameMatch != rhs.nameMatch { return lhs.nameMatch > rhs.nameMatch }
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        return lhs.path < rhs.path
    }
}

/// Findet die Ordner zu einem Thema: viele hybride Treffer je Ordner gezählt, dazu der Abgleich der Ordnernamen
/// (Stichwort und sinngemäß), zusammengefasst auf den obersten Ordner, dessen Name das Thema trägt.
struct FolderSuggester: Sendable {
    let store: IndexStore
    let embedder: TextEmbedder
    var roots: IndexRoots
    /// Chat auf Ordner oder eine Mappe beschränkt: nur Ordner und Dateien im Bereich.
    var scope: ResolvedChatScope = .all

    var maxFolders = 15
    var documentsPerTopic = 150
    var documentsPerCategory = 40
    var foldersPerCategory = 2
    /// Ab dieser Ähnlichkeit gilt ein Ordnername als sinngemäß passend (bge-m3: darunter viel Zufälliges
    /// wie „Abgabe“ zu „Steuer“ oder „Bewerbungen“ zu „Versicherungen“).
    var nameSimilarityThreshold: Float = 0.70
    /// Ordner mit weniger als diesem Anteil am Wert des besten ihrer Namensstufe fallen weg.
    var relativeCutoff = 0.2
    /// Ordner, die nur über Treffer (nicht über den Namen) passen, brauchen diesen Anteil am besten Wert insgesamt …
    var hitsOnlyCutoff = 0.25
    /// … und es kommen höchstens so viele dazu.
    var maxHitsOnly = 3
    /// Ein Ordner, dessen Treffer zu diesem Anteil schon in einem gewählten Ordner liegen (Kopien), fällt weg.
    var copyShare = 0.8
    /// Ohne Treffer wird eine Datei nur aus so kleinen Ordnern als „gemeint“ angenommen.
    static let leadFileMaxFolderSize = 3

    /// Ein Suchthema: bei der Notfallmappe je Kategorie eines.
    struct Topic: Sendable, Equatable {
        var title: String?
        var query: String
        /// Stichwörter für Ordnernamen im Format von `EmergencyCategories.matches`.
        var keywords: [String]
    }

    func suggest(for question: FolderQuestion, index: VectorIndex) async throws -> [FolderSuggestion] {
        let topics = Self.topics(for: question)
        guard !topics.isEmpty, !index.isEmpty else { return [] }

        let files = try await store.allFiles().values
            .filter { ($0.status == .indexed || $0.status == .noText) && scope.contains($0.path) }
            .map(\.path)
        let tree = FolderTree(files: files, roots: roots)
        let nameVectors = await nameEmbeddings(for: tree.folders)

        var perTopic: [[FolderSuggestion]] = []
        for topic in topics {
            try Task.checkCancellation()
            var finder = CollectionFinder(store: store, embedder: embedder)
            finder.folders = scope.folders
            finder.files = scope.files
            finder.maxDocuments = question.isEmergency ? documentsPerCategory : documentsPerTopic
            if question.isEmergency { finder.maxPartQueries = 4 }
            let documents = try await finder.find(topic: topic.query, in: index)
            let similarity = await nameSimilarity(topic: topic, vectors: nameVectors)
            var ranked = Self.rank(
                documents: documents.map(\.allPaths), tree: tree, keywords: topic.keywords, similarity: similarity,
                threshold: nameSimilarityThreshold, relativeCutoff: relativeCutoff,
                hitsOnlyCutoff: hitsOnlyCutoff, maxHitsOnly: maxHitsOnly, copyShare: copyShare
            )
            if let title = topic.title {
                // Kategorien der Notfallmappe sind über Ordnernamen gut erkennbar; reine Treffer-Ordner sind dort fast
                // immer Rauschen (Fachbücher, die „Konto“ erwähnen) – nur, wenn kein Name passt.
                if ranked.contains(where: \.nameMatches) { ranked.removeAll { !$0.nameMatches } }
                ranked = Array(ranked.prefix(foldersPerCategory)).map { suggestion in
                    var suggestion = suggestion
                    suggestion.categories = [title]
                    return suggestion
                }
            }
            perTopic.append(ranked)
        }
        return Self.combine(perTopic, maxFolders: maxFolders)
    }

    // MARK: Themen

    static func topics(for question: FolderQuestion) -> [Topic] {
        if question.isEmergency {
            let categories = EmergencyCategories.defaults
            return categories.filter { $0.parentKey == nil }.map { category in
                let children = categories.filter { $0.parentKey == category.key }
                let keywords = ([category] + children).flatMap { EmergencyCategories.keywords(for: $0) }
                return Topic(title: category.title, query: category.terms, keywords: keywords)
            }
        }
        let words = FolderQuestion.words(question.topic)
        guard !words.isEmpty else { return [] }
        return [Topic(title: nil, query: question.topic, keywords: keywords(for: words))]
    }

    /// Stichwörter zum Thema: jedes Wort ab 4 Buchstaben (kurze Stämme als ganzes Wort), dazu die Ordner-Stichwörter
    /// einer Notfall-Kategorie, zu der ein Wort passt („Steuer“ → „finanzamt“, „elster“ …).
    static func keywords(for words: [String]) -> [String] {
        var result: [String] = []
        for word in words where word.count >= 4 && word.allSatisfy(\.isLetter) {
            let stem = stem(word)
            let keyword = stem.count < 6 ? "=" + stem : stem
            if !result.contains(keyword) { result.append(keyword) }
        }
        for category in EmergencyCategories.defaults {
            let categoryKeywords = EmergencyCategories.keywords(for: category)
            guard words.contains(where: { EmergencyCategories.matches($0, keywords: categoryKeywords) }) else { continue }
            for keyword in categoryKeywords where !result.contains(keyword) { result.append(keyword) }
        }
        return result
    }

    /// Plural- und Beugungsendungen ab, solange 4 Buchstaben bleiben („versicherungen“ → „versicherung“).
    static func stem(_ word: String) -> String {
        for suffix in ["en", "er", "es", "n", "e", "s"] where word.hasSuffix(suffix) && word.count - suffix.count >= 4 {
            return String(word.dropLast(suffix.count))
        }
        return word
    }

    // MARK: Ordnernamen sinngemäß

    /// Ordnername für die Bedeutungssuche: ohne Nummerierung („05 - “) und Trennzeichen, klein.
    static func semanticName(_ folderName: String) -> String {
        let spaced = folderName.lowercased().map { "_-+.".contains($0) ? " " : $0 }
        let words = String(spaced).split(separator: " ")
        let trimmed = words.drop { $0.allSatisfy(\.isNumber) }
        return trimmed.joined(separator: " ")
    }

    /// Embeddings aller Ordnernamen – aus dem Cache im Index, fehlende werden berechnet und gespeichert.
    /// Schlägt das fehl, gibt es keine sinngemäße Namenssuche (nur Stichwörter und Treffer).
    private func nameEmbeddings(for folders: [String]) async -> [String: [Float]] {
        let names = Set(folders.map { Self.semanticName(($0 as NSString).lastPathComponent) }.filter { $0.count >= 3 })
        do {
            var vectors = try await store.folderNameEmbeddings(model: embedder.modelName)
            let missing = names.subtracting(vectors.keys).sorted()
            var computed: [String: [Float]] = [:]
            for start in stride(from: 0, to: missing.count, by: 64) {
                try Task.checkCancellation()
                let batch = Array(missing[start..<min(start + 64, missing.count)])
                for (name, vector) in zip(batch, try await embedder.embed(batch)) { computed[name] = vector }
            }
            if !computed.isEmpty {
                try await store.saveFolderNameEmbeddings(computed, model: embedder.modelName)
                vectors.merge(computed) { _, new in new }
            }
            return vectors
        } catch {
            return [:]
        }
    }

    /// Ähnlichkeit jedes Ordnernamens zum Thema.
    private func nameSimilarity(topic: Topic, vectors: [String: [Float]]) async -> [String: Float] {
        guard !vectors.isEmpty, let query = try? await embedder.embed([topic.title ?? topic.query]).first else { return [:] }
        return vectors.mapValues { Self.cosine($0, query) }
    }

    static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0, normA: Float = 0, normB: Float = 0
        for i in a.indices {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        guard normA > 0, normB > 0 else { return 0 }
        return dot / (normA.squareRoot() * normB.squareRoot())
    }

    // MARK: Ordner bewerten

    /// - Parameters:
    ///   - documents: gefundene Dokumente, beste zuerst; je Dokument alle Pfade (Kopien mit gleichem Inhalt).
    ///   - similarity: Ähnlichkeit zum Thema je `semanticName` eines Ordnernamens.
    static func rank(
        documents: [[String]],
        tree: FolderTree,
        keywords: [String],
        similarity: [String: Float],
        threshold: Float,
        relativeCutoff: Double,
        hitsOnlyCutoff: Double = 0.25,
        maxHitsOnly: Int = 3,
        copyShare: Double = 0.8
    ) -> [FolderSuggestion] {
        func keywordMatch(_ folder: String) -> Bool {
            !keywords.isEmpty && EmergencyCategories.matches((folder as NSString).lastPathComponent, keywords: keywords)
        }
        func semantic(_ folder: String) -> Float? {
            let value = similarity[semanticName((folder as NSString).lastPathComponent)] ?? 0
            return value >= threshold ? value : nil
        }

        // 1. Kandidaten: je Dokument der oberste Ordner, dessen Name das Thema trägt – sonst der eigene Ordner.
        var candidates = Set<String>()
        for paths in documents {
            for path in paths {
                let chain = tree.ancestors(ofFile: path)   // nächster zuerst, ohne Wurzel
                if let topmost = chain.last(where: keywordMatch) {
                    candidates.insert(topmost)
                } else if let own = chain.first {
                    candidates.insert(own)
                }
            }
        }
        // Ordner, deren Name passt – auch ohne Treffer (oberster je Zweig).
        for folder in tree.folders where keywordMatch(folder) || semantic(folder) != nil {
            if keywordMatch(folder), tree.ancestors(ofFolder: folder).contains(where: keywordMatch) { continue }
            candidates.insert(folder)
        }

        // 2. Bewerten: Treffer im Ordner (samt Unterordnern) und Namensbonus.
        var suggestions: [FolderSuggestion] = []
        for folder in candidates {
            var hits: [Int] = []
            var hitsPerChild: [String: Int] = [:]
            var examples: [String] = []
            var leadFile: String?
            for (rank, paths) in documents.enumerated() {
                let inside = paths.filter { $0.hasPrefix(folder + "/") }
                guard let first = inside.first else { continue }
                hits.append(rank)
                if leadFile == nil { leadFile = first }
                if examples.count < 3 {
                    let name = (first as NSString).lastPathComponent
                    if !examples.contains(name) { examples.append(name) }
                }
                let children = Set(inside.compactMap { tree.child(of: folder, containing: $0) })
                for child in children { hitsPerChild[child, default: 0] += 1 }
            }
            let isKeyword = keywordMatch(folder)
            let similarity = semantic(folder)
            let nameMatch: FolderSuggestion.NameMatch = isKeyword ? .keyword : (similarity != nil ? .semantic : .none)
            // Einzelne verstreute Treffer ohne passenden Namen sind kein Ordner zum Thema.
            if nameMatch == .none && hits.count < 2 { continue }
            if hits.isEmpty && tree.fileCount(folder) == 0 { continue }
            // Innerhalb einer Namensstufe: Treffer; sinngemäß passende Namen mit etwas Bonus je Ähnlichkeit.
            let bonus = Double(similarity.map { 10 * ($0 - threshold) } ?? 0)
            if hits.isEmpty {
                // Ohne Treffer: die Dateien im Ordner als Beispiele; die einzige(n) eines kleinen Ordners als „gemeint“.
                let contents = tree.files(in: folder)
                examples = contents.prefix(3).map { ($0 as NSString).lastPathComponent }
                if nameMatch != .none, contents.count <= Self.leadFileMaxFolderSize { leadFile = contents.first }
            }
            suggestions.append(FolderSuggestion(
                path: folder,
                matchCount: hits.count,
                fileCount: tree.fileCount(folder),
                examples: examples,
                subfolders: hitsPerChild.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                    .prefix(3).map { ($0.key as NSString).lastPathComponent },
                nameMatch: nameMatch,
                score: Double(hits.count) + bonus,
                documents: Set(hits),
                leadFile: leadFile
            ))
        }

        // 3. Verschachtelte Kandidaten: Es bleibt der mit der besseren Namensstufe, bei gleicher Stufe der mit dem
        //    höheren Wert. So gewinnt „02 - STEUER“ (Stichwort) gegen „01 - FINANZEN“ (nur sinngemäß), obwohl
        //    „Finanzen“ alle Treffer von „Steuer“ mitzählt.
        // 4. Kopien-Strukturen („Steuerjahr 2022/…/Darlehen“ mit Kopien aus „Haus + Grundstück/…/Darlehen“): Liegen
        //    fast alle Treffer eines Ordners schon in einem gewählten, fällt er weg.
        // 5. Je Namensstufe nur, was gegenüber dem besten dieser Stufe zählt; reine Treffer-Ordner nur wenige und
        //    nur mit deutlichem Gewicht.
        suggestions.sort(by: FolderSuggestion.ranking)
        let bestOverall = suggestions.map(\.score).max() ?? 0
        var bestInTier: [FolderSuggestion.NameMatch: Double] = [:]
        var kept: [FolderSuggestion] = []
        var covered = Set<Int>()
        var hitsOnly = 0
        for suggestion in suggestions {
            if kept.contains(where: { suggestion.path.hasPrefix($0.path + "/") || $0.path.hasPrefix(suggestion.path + "/") }) {
                continue
            }
            if !suggestion.documents.isEmpty {
                let share = Double(suggestion.documents.intersection(covered).count) / Double(suggestion.documents.count)
                if share >= copyShare { continue }
            }
            let tierBest = bestInTier[suggestion.nameMatch] ?? suggestion.score
            if suggestion.score < tierBest * relativeCutoff { continue }
            if suggestion.nameMatch == .none {
                guard hitsOnly < maxHitsOnly, suggestion.score >= bestOverall * hitsOnlyCutoff else { continue }
                hitsOnly += 1
            }
            bestInTier[suggestion.nameMatch] = tierBest
            covered.formUnion(suggestion.documents)
            kept.append(suggestion)
        }
        return kept
    }

    /// Mehrere Themen (Kategorien der Notfallmappe) zusammenführen: Reihenfolge der Themen, derselbe Ordner nur einmal
    /// (mit allen Kategorien), höchstens `maxFolders`.
    static func combine(_ perTopic: [[FolderSuggestion]], maxFolders: Int) -> [FolderSuggestion] {
        var result: [FolderSuggestion] = []
        for suggestions in perTopic {
            for suggestion in suggestions {
                if let index = result.firstIndex(where: { $0.path == suggestion.path }) {
                    for category in suggestion.categories where !result[index].categories.contains(category) {
                        result[index].categories.append(category)
                    }
                    result[index].matchCount = max(result[index].matchCount, suggestion.matchCount)
                } else {
                    result.append(suggestion)
                }
            }
        }
        return Array(result.prefix(maxFolders))
    }
}

/// Die Ordner unterhalb der Wurzeln, in denen eingelesene Dateien liegen – samt Dateizahl je Ordner (mit Unterordnern).
struct FolderTree: Sendable {
    private(set) var folders: [String] = []
    private var counts: [String: Int] = [:]
    private let rootPaths: [String]
    private let files: [String]

    init(files: [String], roots: IndexRoots) {
        rootPaths = roots.roots.map(\.path)
        self.files = files.sorted()
        for file in files {
            for folder in ancestors(ofFile: file) {
                if counts[folder] == nil { folders.append(folder) }
                counts[folder, default: 0] += 1
            }
        }
        folders.sort()
    }

    func fileCount(_ folder: String) -> Int { counts[folder] ?? 0 }

    /// Dateien im Ordner (samt Unterordnern), nach Pfad sortiert.
    func files(in folder: String) -> [String] {
        files.filter { $0.hasPrefix(folder + "/") }
    }

    /// Übergeordnete Ordner einer Datei, der nächste zuerst – ohne die Wurzel selbst und nichts außerhalb der Wurzeln.
    func ancestors(ofFile path: String) -> [String] {
        ancestors(ofFolder: path)
    }

    /// Übergeordnete Ordner eines Ordners (bzw. einer Datei), der nächste zuerst, ohne Wurzel.
    func ancestors(ofFolder path: String) -> [String] {
        guard let root = rootPaths.filter({ path.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) else { return [] }
        var result: [String] = []
        var folder = (path as NSString).deletingLastPathComponent
        while folder.count > root.count, folder.hasPrefix(root + "/") {
            result.append(folder)
            folder = (folder as NSString).deletingLastPathComponent
        }
        return result
    }

    /// Der direkte Unterordner von `folder`, in dem `path` liegt – nil, wenn die Datei direkt darin liegt.
    func child(of folder: String, containing path: String) -> String? {
        guard path.hasPrefix(folder + "/") else { return nil }
        let rest = path.dropFirst(folder.count + 1)
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        return folder + "/" + rest[..<slash]
    }
}
