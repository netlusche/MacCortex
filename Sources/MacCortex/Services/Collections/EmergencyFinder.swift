import Foundation

/// Findet Dokumente für eine Notfallmappe: je Kategorie mit der Themen-Suche (`CollectionFinder`),
/// dazu – begrenzt – Dateien, deren Ordner- oder Dateiname zur Kategorie passt (z. B. „…/Versicherungen/…“).
///
/// Jedes Dokument kommt in genau eine Kategorie: in die mit der höchsten Bedeutungs-Ähnlichkeit.
/// Nur über den Namen gefundene Dateien kommen in die Kategorie des Namens.
/// Unterkategorien werden einzeln durchsucht (mit weniger Dokumenten); ihre Hauptkategorie fängt mit
/// allgemeinen Begriffen auf, was zu keiner Unterkategorie passt.
struct EmergencyFinder: Sendable {
    let store: IndexStore
    let embedder: TextEmbedder

    var documentsPerCategory = 40
    var documentsPerSubcategory = 20
    /// Suchbereich der Mappe (leer = ganzer Index) – gilt auch für Treffer über Ordner- und Dateinamen.
    /// Kategorien mit eigenem Suchbereich suchen stattdessen dort (`EmergencyCategory.searchFolders`).
    var folders: [String] = []
    var nameMatchesPerCategory = 25
    var home = NSHomeDirectory()

    /// Ein Fund über den Ordner- oder Dateinamen.
    struct NameMatch: Sendable, Equatable {
        let category: String
        let path: String
        /// Der passende Ordner- oder Dateiname.
        let name: String
        let mtime: Double
    }

    func find(
        categories: [EmergencyCategory],
        in index: VectorIndex,
        progress: (@Sendable (_ done: Int, _ total: Int) async -> Void)? = nil
    ) async throws -> [CollectionCandidate] {
        let applicable = categories.filter { categories.isActive($0) }
        guard !applicable.isEmpty else { return [] }

        // Wirksamer Suchbereich je Kategorie; gleiche Bereiche teilen sich den eingeschränkten Index.
        let scopes = Dictionary(
            applicable.map { ($0.key, categories.effectiveSearchFolders(of: $0, collection: folders)) },
            uniquingKeysWith: { first, _ in first }
        )
        var scopedIndexes: [[String]: VectorIndex] = [:]

        var finder = CollectionFinder(store: store, embedder: embedder)
        var results: [(category: String, candidates: [CollectionCandidate])] = []
        for (offset, category) in applicable.enumerated() {
            try Task.checkCancellation()
            await progress?(offset, applicable.count)
            let scope = scopes[category.key] ?? folders
            finder.folders = scope
            let categoryIndex: VectorIndex
            if let cached = scopedIndexes[scope] {
                categoryIndex = cached
            } else {
                categoryIndex = try await finder.scoped(index)
                scopedIndexes[scope] = categoryIndex
            }
            finder.maxDocuments = category.isSubcategory ? documentsPerSubcategory : documentsPerCategory
            let found = categoryIndex.isEmpty ? [] : try await finder.find(topic: category.terms, in: categoryIndex)
            results.append((category.key, found))
        }
        await progress?(applicable.count, applicable.count)

        // Nur Dokumente – Dateien, die nur über ihren Namen auffindbar sind (z. B. Bilder), gehören nicht dazu.
        let files = try await store.allFiles().values.filter {
            $0.status != .failed && $0.status != .cloudOnly && $0.status != .nameOnly
        }
        let nameMatches = Self.nameMatches(
            files: files.map { ($0.path, $0.mtime) }, categories: applicable, home: home, scopes: scopes
        )
        let allPaths = Set(results.flatMap { $0.candidates.flatMap(\.allPaths) } + nameMatches.map(\.path))
        let hashes = try await store.fileHashes(paths: Array(allPaths))

        let parents = Dictionary(
            applicable.compactMap { category in category.parentKey.map { (category.key, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        var merged = Self.assign(
            results: results, nameMatches: nameMatches, hashes: hashes, nameMatchesPerCategory: nameMatchesPerCategory,
            parents: parents
        )
        // Nur über den Namen gefunden: Anfang des Dokuments als Fundstelle (bei Scans ohne Text leer).
        for index in merged.indices where merged[index].folderMatch != nil && merged[index].passage.isEmpty {
            try Task.checkCancellation()
            let text = (try? await store.leadingText(path: merged[index].path, maxCharacters: 400)) ?? ""
            merged[index] = merged[index].withPassage(text)
        }
        return merged
    }

    /// Dateien, deren Ordner- oder Dateiname zu einer Kategorie passt – je Kategorie die neuesten zuerst.
    /// Passt ein Name zu mehreren Kategorien, zählt die erste – Unterkategorien vor ihrer Hauptkategorie
    /// („Hausratversicherung“ gehört zu „Hausrat & Wohngebäude“, nicht allgemein zu „Versicherungen“).
    /// `scopes`: wirksamer Suchbereich je Kategorie – eine Datei außerhalb zählt für diese Kategorie nicht.
    static func nameMatches(
        files: [(path: String, mtime: Double)], categories: [EmergencyCategory], home: String,
        scopes: [String: [String]] = [:]
    ) -> [NameMatch] {
        let specificFirst = categories.filter { $0.parentKey == nil }.flatMap { parent in
            categories.filter { $0.parentKey == parent.key } + [parent]
        } + categories.filter { category in
            category.parentKey.map { parent in !categories.contains { $0.key == parent } } ?? false
        }
        let keywords = specificFirst.map { ($0.key, EmergencyCategories.keywords(for: $0)) }
        var matches: [NameMatch] = []
        for file in files {
            for (key, words) in keywords {
                if let scope = scopes[key], !scope.isEmpty, !CollectionFolders.isInside(file.path, scope) { continue }
                if let name = EmergencyCategories.matchingName(in: file.path, keywords: words, home: home) {
                    matches.append(NameMatch(category: key, path: file.path, name: name, mtime: file.mtime))
                    break
                }
            }
        }
        return matches.sorted { $0.mtime != $1.mtime ? $0.mtime > $1.mtime : $0.path < $1.path }
    }

    /// Führt die Ergebnisse aller Kategorien zusammen: eine Kategorie je Dokument, identische Dateien
    /// (gleicher Hash) als ein Eintrag. Inhaltliche Treffer zuerst (nach Ähnlichkeit), danach Namens-Treffer
    /// bis `nameMatchesPerCategory` je Kategorie.
    ///
    /// Unterkategorie vor Hauptkategorie: Findet eine Unterkategorie (`parents`: Unter- → Hauptkategorie) dasselbe
    /// Dokument fast so gut wie ihre Hauptkategorie (bis `subcategoryMargin` schlechter), gewinnt die Unterkategorie –
    /// die allgemeinen Begriffe der Hauptkategorie („Versicherungsschein“) treffen sonst zu viel.
    static func assign(
        results: [(category: String, candidates: [CollectionCandidate])],
        nameMatches: [NameMatch],
        hashes: [String: String],
        nameMatchesPerCategory: Int,
        parents: [String: String] = [:],
        subcategoryMargin: Float = 0.05
    ) -> [CollectionCandidate] {
        func key(_ path: String) -> String { hashes[path].map { "hash:" + $0 } ?? "path:" + path }

        // Beste Ähnlichkeit je Dokument und Hauptkategorie, gefunden über eine ihrer Unterkategorien.
        var bestInSubcategory: [String: Float] = [:]
        for result in results {
            guard let parent = parents[result.category] else { continue }
            for candidate in result.candidates {
                for path in candidate.allPaths {
                    let slot = parent + "|" + key(path)
                    bestInSubcategory[slot] = max(bestInSubcategory[slot] ?? -.infinity, candidate.score)
                }
            }
        }
        let results = results.map { result in
            (category: result.category, candidates: result.candidates.filter { candidate in
                !candidate.allPaths.contains { path in
                    guard let sub = bestInSubcategory[result.category + "|" + key(path)] else { return false }
                    return sub >= candidate.score - subcategoryMargin
                }
            })
        }

        let order = Dictionary(results.enumerated().map { ($1.category, $0) }, uniquingKeysWith: { first, _ in first })
        let semantic = results.flatMap { result in result.candidates.map { (category: result.category, candidate: $0) } }
            .sorted { lhs, rhs in
                if lhs.candidate.score != rhs.candidate.score { return lhs.candidate.score > rhs.candidate.score }
                return (order[lhs.category] ?? 0) < (order[rhs.category] ?? 0)
            }

        var merged: [CollectionCandidate] = []
        var owner: [String: Int] = [:]

        /// Gehört eine der Dateien schon zu einem Eintrag, werden die übrigen dort als Kopien ergänzt.
        func claim(_ paths: [String], _ makeCandidate: () -> CollectionCandidate) -> Bool {
            if let index = paths.lazy.compactMap({ owner[key($0)] }).first {
                for path in paths where path != merged[index].path && !merged[index].copies.contains(path) {
                    merged[index].copies.append(path)
                }
                for path in paths { owner[key(path)] = index }
                return false
            }
            var candidate = makeCandidate()
            // Kopien, die nur über den Hash zusammengehören (nicht bereits in `copies`).
            candidate.copies = Array(paths.dropFirst())
            merged.append(candidate)
            for path in paths { owner[key(path)] = merged.count - 1 }
            return true
        }

        for (category, candidate) in semantic {
            _ = claim(candidate.allPaths) {
                var assigned = candidate
                assigned.category = category
                return assigned
            }
        }

        var addedByName: [String: Int] = [:]
        for match in nameMatches {
            let alreadyFound = owner[key(match.path)] != nil
            if !alreadyFound, addedByName[match.category, default: 0] >= nameMatchesPerCategory { continue }
            let added = claim([match.path]) {
                CollectionCandidate(
                    path: match.path, score: 0, location: nil, passage: "", isKeywordMatch: false,
                    category: match.category, folderMatch: match.name
                )
            }
            if added { addedByName[match.category, default: 0] += 1 }
        }
        return merged.map { $0.preferringLocalCopy() }
    }
}

extension CollectionCandidate {
    /// Die bevorzugte Kopie (lokal, kürzerer Pfad) als Vorschlag, die übrigen als Kopien (siehe `CopyPreference`).
    func preferringLocalCopy() -> CollectionCandidate {
        guard !copies.isEmpty else { return self }
        let order = CopyPreference.ordered(allPaths)
        guard order[0] != path else { return self }
        return CollectionCandidate(
            path: order[0], score: score, location: location, passage: passage, isKeywordMatch: isKeywordMatch,
            copies: Array(order.dropFirst()), category: category, folderMatch: folderMatch
        )
    }

    func withPassage(_ passage: String) -> CollectionCandidate {
        CollectionCandidate(
            path: path, score: score, location: location, passage: passage, isKeywordMatch: isKeywordMatch,
            copies: copies, category: category, folderMatch: folderMatch
        )
    }
}
