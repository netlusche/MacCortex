import Foundation

/// Ein Album der Sammlung, wie es Musikfragen im Chat brauchen.
struct MusicAlbum: Sendable, Equatable {
    var itemID: Int64
    var title: String
    var artist: String?
    var year: Int?
    var genre: String?
    /// Pfad des Steckbriefs (Quelle im Chat).
    var path: String
    /// Genre-Begriffe (vereinheitlicht) – bei Alben ohne Genre die ihres Künstlers.
    var terms: Set<String> = []
    /// Cover-Datei (nil = kein Cover).
    var artworkFile: String? = nil

    /// „Saxon – Wheels Of Steel (1980) · Heavy Metal“ – eine Zeile der Liste für das Modell.
    var line: String {
        var text = [artist, title].compactMap { $0 }.joined(separator: " – ")
        if let year { text += " (\(year))" }
        if let genre, !genre.isEmpty { text += " · \(genre)" }
        return text
    }
}

/// Kandidaten für eine Musikfrage und wie viele Alben insgesamt passten.
struct MusicCandidateSet: Sendable, Equatable {
    var matchCount: Int
    var albums: [MusicAlbum]
}

/// Sammelt zu einem Wunsch passende Alben aus der ganzen Sammlung und wählt eine vielfältige Auswahl aus.
enum MusicCandidates {
    static let maxCandidates = 40
    static let maxPerArtist = 3
    /// Bei „die besten“: alle passenden Alben bis zu dieser Zahl (das Modell braucht die Klassiker);
    /// sind es mehr, höchstens `maxPerArtistForBest` je Künstler.
    static let maxCandidatesForBest = 250
    static let maxPerArtistForBest = 8
    /// Songfragen: weniger Alben, dafür mit Titelliste – damit die Nachricht ins Kontextfenster passt.
    static let maxSongAlbums = 20
    static let maxTracksPerAlbum = 25
    static let songCharacterBudget = 14_000
    /// Genre-Begriffe nach Bedeutung: ab hier sicher, darunter nur knapp hinter dem besten (an bge-m3 gemessen).
    static let strongSimilarity: Float = 0.70
    static let minimumSimilarity: Float = 0.60
    static let similarityWindow: Float = 0.04
    static let maxSemanticTerms = 8
    /// Begriffe, die nur genau passen – „classic“ soll nicht „classic rock“ treffen.
    static let exactOnlyTerms: Set<String> = ["classic"]

    // MARK: Aufbereiten

    /// „Synthpop/New Wave“, „Alternative Rock, Indie, Post-Punk“ → einzelne, vereinheitlichte Begriffe.
    static func terms(of genre: String?) -> Set<String> {
        guard let genre else { return [] }
        return Set(genre.split(whereSeparator: { ",/;|".contains($0) })
            .map { MusicQuestion.transliterated(String($0)) }
            .filter { !$0.isEmpty })
    }

    /// Begriffe je Album; Alben ohne Genre übernehmen die ihres Künstlers aus anderen Alben. Sampler
    /// („Various Artists“) nicht – deren „Künstler“ hat alle Genres –, bei ihnen zählen Genres aus dem Titel
    /// („No Thanks! The '70s Punk Rebellion“ → punk).
    static func prepared(_ albums: [MusicAlbum]) -> [MusicAlbum] {
        var byArtist: [String: Set<String>] = [:]
        var allTerms = Set<String>()
        for album in albums {
            let own = terms(of: album.genre)
            allTerms.formUnion(own)
            if let artist = album.artist, !own.isEmpty, !isCompilationArtist(artist) {
                byArtist[artistKey(artist), default: []].formUnion(own)
            }
        }
        return albums.map { album in
            var prepared = album
            prepared.terms = terms(of: album.genre)
            if prepared.terms.isEmpty, let artist = album.artist {
                if isCompilationArtist(artist) {
                    let title = " " + MusicQuestion.transliterated(album.title) + " "
                    prepared.terms = allTerms.filter { !MusicQuestion.meaninglessGenreTerms.contains($0) && title.contains(" \($0) ") }
                } else {
                    prepared.terms = byArtist[artistKey(artist)] ?? []
                }
            }
            return prepared
        }
    }

    static func vocabulary(_ albums: [MusicAlbum]) -> MusicVocabulary {
        var vocabulary = MusicVocabulary()
        for album in albums {
            vocabulary.genreTerms.formUnion(album.terms)
            if let artist = album.artist, !isCompilationArtist(artist) {
                for key in MusicQuestion.keys(artist) {
                    vocabulary.artists[key] = artist
                    // „The Smiths“ → „smiths“, „Die Ärzte“ → „aerzte“ – nicht bei zu kurzen Resten („The Who“, „The The“).
                    for article in ["the ", "die "] where key.hasPrefix(article) {
                        let rest = String(key.dropFirst(article.count))
                        if rest.count >= 4 { vocabulary.artistsWithoutArticle[rest] = artist }
                    }
                }
            }
        }
        return vocabulary
    }

    static func artistKey(_ artist: String) -> String { MusicQuestion.transliterated(artist) }

    static func isCompilationArtist(_ artist: String) -> Bool {
        let key = artistKey(artist)
        return key == "various artists" || key == "compilations" || key == "various" || key == "verschiedene interpreten"
    }

    /// Live-Alben, Best-ofs, Singles und Sammlungen – nur auf Wunsch.
    static func isLive(_ album: MusicAlbum) -> Bool {
        let title = " " + MusicQuestion.transliterated(album.title) + " "
        return [" live ", " unplugged ", " konzert ", " in concert "].contains { title.contains($0) }
    }

    static func isCompilation(_ album: MusicAlbum) -> Bool {
        if let artist = album.artist, isCompilationArtist(artist) { return true }
        let title = " " + MusicQuestion.transliterated(album.title) + " "
        let markers = [" best of ", " greatest ", " hits ", " collection ", " essential ", " anthology ", " single ",
                       " singles ", " remix ", " remixes ", " b sides ", " the very best ", " gold ", " maxi ",
                       " das beste ", " die besten "]
        return markers.contains { title.contains($0) }
    }

    /// Eine einzelne Single oder Maxi („Papillon (Single)“, „Bum Bum (Maxi-Version)“) – keine Singles-Sammlung
    /// („Singles“, „The Singles Collection“).
    static func isSingle(_ album: MusicAlbum) -> Bool {
        let title = " " + MusicQuestion.transliterated(album.title) + " "
        guard title.contains(" single ") || title.contains(" maxi "), !title.contains(" singles ") else { return false }
        return !singleCollectionMarkers.contains { title.contains($0) }
    }

    /// Eine Sammlung von Singles („Singles“, „The Singles 1992-2003“, „The Single Collection 1983-1987“).
    static func isSinglesCollection(_ album: MusicAlbum) -> Bool {
        let title = " " + MusicQuestion.transliterated(album.title) + " "
        if title.contains(" singles ") { return true }
        return title.contains(" single ") && singleCollectionMarkers.contains { title.contains($0) }
    }

    private static let singleCollectionMarkers = [" best of ", " greatest ", " hits ", " collection ", " anthology ", " essential "]

    /// Gehört das Album zu einer der gefragten Arten von Zusammenstellungen?
    static func isCompilation(_ album: MusicAlbum, of kinds: [CompilationKind]) -> Bool {
        guard isCompilation(album) else { return false }
        if let artist = album.artist, isCompilationArtist(artist) { return kinds.contains(.samplers) }
        if kinds.contains(.singles), isSingle(album) || isSinglesCollection(album) { return true }
        // Best-ofs samt Singles-Sammlungen – einzelne Singles und Maxis nicht.
        return kinds.contains(.bestOfs) && !isSingle(album)
    }

    /// Zeile mit Titelliste für Songfragen: „Saxon – Wheels Of Steel (1980) · Heavy Metal“ und darunter
    /// „Titel: Motorcycle Man; Stand Up And Be Counted; …“ – höchstens `maxTracksPerAlbum` Titel.
    static func songLine(_ album: MusicAlbum, tracks: [String]) -> String {
        guard !tracks.isEmpty else { return album.line }
        var list = tracks.prefix(maxTracksPerAlbum).joined(separator: "; ")
        if tracks.count > maxTracksPerAlbum { list += "; … (\(tracks.count) Titel insgesamt)" }
        return album.line + "\n    Titel: " + list
    }

    // MARK: Auswählen

    /// Genre-Begriffe zum Wunsch nach Bedeutung: ab `strongSimilarity` oder knapp hinter dem besten.
    static func semanticTerms(similarities: [String: Float]) -> Set<String> {
        guard let best = similarities.values.max() else { return [] }
        let floor = max(minimumSimilarity, best - similarityWindow)
        let chosen = similarities.filter { $0.value >= strongSimilarity || $0.value >= floor }
            .sorted { $0.value > $1.value }
            .prefix(maxSemanticTerms)
        return Set(chosen.map(\.key))
    }

    /// Alle Alben, die zum Wunsch passen. `genreTerms`: aus der Frage plus nach Bedeutung gefundene.
    static func matching(
        _ albums: [MusicAlbum], request: MusicRequest, genreTerms: Set<String>, excluding excluded: Set<Int64> = []
    ) -> [MusicAlbum] {
        let artistKeys = Set(request.artists.map(artistKey))
        let wanted = genreTerms.filter { !exactOnlyTerms.contains($0) }.map { " \($0) " }
        let exact = genreTerms.intersection(exactOnlyTerms)
        return albums.filter { album in
            if excluded.contains(album.itemID) { return false }
            if !request.includesLive, isLive(album) { return false }
            if !request.includesCompilations, isCompilation(album) { return false }
            if let kinds = request.onlyCompilations, !kinds.isEmpty, !isCompilation(album, of: kinds) { return false }
            if !artistKeys.isEmpty, !artistKeys.contains(album.artist.map(artistKey) ?? "") { return false }
            if let first = request.firstYear, let last = request.lastYear {
                guard let year = album.year, (first...last).contains(year) else { return false }
            }
                if !wanted.isEmpty || !exact.isEmpty {
                // „punk“ passt auch auf „post punk“ und „punk rock“.
                guard album.terms.contains(where: { term in
                    exact.contains(term) || wanted.contains { (" " + term + " ").contains($0) }
                }) else { return false }
            }
            return true
        }
    }

    /// Vielfältige Auswahl: höchstens `maxPerArtist` je Künstler, Künstler gemischt – bei Fragen nach Künstlern
    /// deren Alben chronologisch. `generator` macht die Mischung in Tests vorhersagbar.
    static func diversified<G: RandomNumberGenerator>(
        _ matches: [MusicAlbum], request: MusicRequest, using generator: inout G
    ) -> [MusicAlbum] {
        // Songs: höchstens `maxSongAlbums` Alben, gemischt; bei Künstlern nach Jahr.
        if request.wantsSongs == true {
            let chosen = matches.count <= maxSongAlbums ? matches
                : mixed(matches, perArtist: request.artists.isEmpty ? 2 : maxSongAlbums, limit: maxSongAlbums, using: &generator)
            guard !request.artists.isEmpty else { return chosen }
            return chosen.sorted { ($0.year ?? 9999, $0.title) < ($1.year ?? 9999, $1.title) }
        }
        if !request.artists.isEmpty {
            return Array(matches.sorted { ($0.year ?? 9999, $0.title) < ($1.year ?? 9999, $1.title) }.prefix(maxCandidates))
        }
        // Wenige passende Alben (oder „die besten“/Bestand): alle vorlegen.
        if matches.count <= maxCandidates || request.wantsBest == true || request.wantsOverview == true {
            // Alle (bis zur Grenze) – bei Jahrzehnten nach Jahr, sonst nach Künstler; gemischt nur, wenn es zu viele sind.
            let byYear = request.firstYear != nil
            let sorted = matches.sorted { lhs, rhs in
                let left = (artistKey(lhs.artist ?? ""), lhs.year ?? 9999, lhs.title)
                let right = (artistKey(rhs.artist ?? ""), rhs.year ?? 9999, rhs.title)
                if byYear, lhs.year != rhs.year { return (lhs.year ?? 9999) < (rhs.year ?? 9999) }
                return left < right
            }
            if sorted.count <= maxCandidatesForBest { return sorted }
            let chosen = Set(mixed(matches, perArtist: maxPerArtistForBest, limit: maxCandidatesForBest, using: &generator).map(\.itemID))
            return sorted.filter { chosen.contains($0.itemID) }
        }
        return mixed(matches, perArtist: maxPerArtist, limit: maxCandidates, using: &generator)
    }

    /// Von MacCortex ausgezählt (nicht vom Modell): Alben je Jahr, häufigste Genres und Künstler – damit das Modell
    /// bei einer Auswahl richtige Zahlen nennt.
    static func overview(of matches: [MusicAlbum], request: MusicRequest) -> String {
        var lines: [String] = []
        if request.firstYear != nil {
            let years = Dictionary(grouping: matches.compactMap(\.year), by: { $0 }).mapValues(\.count)
            lines.append("Alben je Jahr: " + years.keys.sorted().map { "\($0): \(years[$0] ?? 0)" }.joined(separator: ", "))
        }
        let genres = Dictionary(grouping: matches.flatMap(\.terms), by: { $0 }).mapValues(\.count)
        let topGenres = genres.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(8)
        if !topGenres.isEmpty {
            lines.append("Häufigste Genres: " + topGenres.map { "\($0.key) (\($0.value))" }.joined(separator: ", "))
        }
        let artists = Dictionary(grouping: matches.compactMap(\.artist), by: { $0 }).mapValues(\.count)
        let topArtists = artists.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(10)
        if !topArtists.isEmpty {
            lines.append("Häufigste Künstler: " + topArtists.map { "\($0.key) (\($0.value))" }.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }

    /// Künstler gemischt, je Runde ein Album je Künstler, höchstens `perArtist` je Künstler.
    private static func mixed<G: RandomNumberGenerator>(
        _ matches: [MusicAlbum], perArtist: Int, limit: Int, using generator: inout G
    ) -> [MusicAlbum] {
        var byArtist: [String: [MusicAlbum]] = [:]
        for album in matches { byArtist[album.artist.map(artistKey) ?? album.path, default: []].append(album) }
        var artists = byArtist.keys.sorted()
        artists.shuffle(using: &generator)
        let pools = artists.map { (byArtist[$0] ?? []).shuffled(using: &generator) }
        var result: [MusicAlbum] = []
        for round in 0..<perArtist {
            for index in pools.indices where round < pools[index].count {
                guard result.count < limit else { return result }
                result.append(pools[index][round])
            }
        }
        return result
    }
}
