import Foundation

/// Was der Nutzer hören bzw. empfohlen haben möchte – erkannt aus der Frage, gespeichert mit der Antwort
/// (damit Folgefragen wie „Noch andere?“ den Wunsch erben).
struct MusicRequest: Codable, Sendable, Equatable {
    /// Genre-Begriffe aus der Sammlung, die in der Frage stehen (normalisiert, z. B. „post punk“).
    var genres: [String] = []
    /// Künstler aus der Sammlung, die in der Frage stehen (wie gespeichert).
    var artists: [String] = []
    /// Übrige inhaltliche Wörter („düsteres“, „arbeiten“) – für die Suche nach Bedeutung.
    var wish: String = ""
    /// Erscheinungsjahre („80er“ → 1980…1989).
    var firstYear: Int?
    var lastYear: Int?
    /// Gewünschte Anzahl („die 3 …“).
    var count: Int?
    var includesLive = false
    var includesCompilations = false
    /// Nur bestimmte Zusammenstellungen: „Punk Compilations“ → Sampler, „Greatest Hits“ → Best-ofs,
    /// „Singles“ → Singles, Maxis und Singles-Sammlungen.
    var onlyCompilations: [CompilationKind]?
    /// „die besten“, „empfehlenswert“, „Klassiker“: alle passenden Alben vorlegen, nicht nur eine Auswahl.
    var wantsBest: Bool?
    /// Bestandsfrage („Welche Alben aus den 80ern habe ich?“): alle bzw. eine Übersicht.
    var wantsOverview: Bool?
    /// „Kannst du mir alle auflisten?“: alle passenden Alben, auch schon genannte. Gilt nur für diese Frage
    /// (wird bei Folgefragen nicht geerbt).
    var listsAll: Bool?
    /// „Welche Songs von The Smiths empfiehlst du?“, „Mach mir eine Playlist“: einzelne Songs statt Alben –
    /// das Modell bekommt die Titellisten.
    var wantsSongs: Bool?

    var hasCriteria: Bool { !genres.isEmpty || !artists.isEmpty || firstYear != nil || !wish.isEmpty }
}

/// Arten von Zusammenstellungen, nach denen gefragt werden kann.
enum CompilationKind: String, Codable, Sendable {
    /// Sampler mehrerer Künstler („Various Artists“).
    case samplers
    /// Best-ofs, Greatest Hits und Singles-Sammlungen eines Künstlers.
    case bestOfs
    /// Singles: einzelne Singles und Maxis („Papillon (Single)“) und Singles-Sammlungen („The Singles 1992-2003“).
    case singles
}

/// Mit einer Musik-Antwort gespeichert: der Wunsch und wie viele Alben dazu passten.
struct MusicAnswerInfo: Codable, Sendable, Equatable {
    var request: MusicRequest
    var matchCount: Int
}

/// Genres und Künstler der Sammlung – zum Erkennen in der Frage.
struct MusicVocabulary: Sendable {
    /// Normalisierte Genre-Begriffe.
    var genreTerms: Set<String> = []
    /// Normalisierter Name → Name wie gespeichert.
    var artists: [String: String] = [:]
    /// Name ohne Artikel („smiths“ für „The Smiths“, „aerzte“ für „Die Ärzte“) → Name wie gespeichert.
    var artistsWithoutArticle: [String: String] = [:]
}

/// Erkennt Musikfragen („Schlag mir Heavy-Metal-Alben vor“, „Ich würde gern New Wave hören“) – nach festen
/// Wörtern wie bei den Ordnerfragen, dazu Genres und Künstler aus der Sammlung.
enum MusicQuestion {
    static let musicWords: Set<String> = [
        "musik", "music", "album", "alben", "albums", "platte", "platten", "lp", "lps", "band", "bands", "song",
        "songs", "lied", "lieder", "playlist", "kuenstler", "kunstler", "interpret", "interpreten", "musiksammlung",
        "hoeren", "horen", "anhoeren", "anhoren", "listen", "listening", "scheibe", "scheiben", "musikgeschmack",
        "compilation", "compilations", "kompilation", "kompilationen", "sampler", "samplers", "track", "tracks",
        "tune", "tunes"
    ]
    /// Fragen nach einzelnen Songs. „titel“ und „stueck“ nur in Musikfragen – allein sind sie keine
    /// („Welchen Titel hat meine Diplomarbeit?“).
    static let songWords: Set<String> = [
        "song", "songs", "lied", "lieder", "liedern", "playlist", "playlists", "track", "tracks", "tune", "tunes",
        "titel", "stueck", "stuecke", "stuecken", "stuck", "stucke"
    ]
    /// Fragen nach Alben – schalten in einer Folgefrage den Song-Modus wieder aus.
    static let albumWords: Set<String> = ["album", "alben", "albums", "platte", "platten", "lp", "lps", "scheibe", "scheiben"]
    static let suggestWords: Set<String> = [
        "vorschlagen", "vorschlaege", "vorschlage", "vorschlag", "empfehlen", "empfehlung", "empfehlungen", "empfiehl",
        "recommend", "recommendation", "recommendations", "suggest", "suggestion", "suggestions", "tipp", "tipps",
        "lust", "auflegen", "schlag", "schlage", "nenn", "nenne", "zeig", "zeige", "empfiehlst", "empfiehlt",
        "empfehle", "empfehlt", "schlaegst", "schlagst", "recommended", "show", "zeigen"
    ]
    /// Suchen und Bestand („Welche Punk-Platten findest du?“, „Gibt es …“, „in meiner Sammlung“, „Is there any …“) –
    /// Musik nur zusammen mit einem eindeutigen Genre oder einem Künstler der Sammlung.
    static let lookupWords: Set<String> = [
        "finde", "finden", "findest", "findet", "such", "suche", "suchen", "gibt", "sammlung", "find", "finds",
        "found", "search", "there", "collection"
    ]
    /// Genre-Begriffe, die auch in Dokumentfragen vorkommen („Was findest du zu Meditation?“) – zählen beim Suchen
    /// nicht als Hinweis auf Musik, nur zusammen mit einem Musik- oder Vorschlagswort.
    static let ambiguousGenreTerms: Set<String> = [
        "deutsch", "international", "holiday", "party", "meditation", "traditional", "acoustic", "classic",
        "independent", "singer", "songwriter", "world", "experimental", "garage", "house", "country", "latin",
        "irish", "charts", "mystic", "wave", "swing", "industrial", "alternative", "soul", "dance", "celtic",
        "cuban", "armenian", "kabarett", "christmas", "trance"
    ]
    /// Tags ohne Aussage („Other“) – werden in Fragen nicht als Genre erkannt.
    static let meaninglessGenreTerms: Set<String> = ["other", "others", "unknown", "misc", "miscellaneous", "sonstige", "various"]
    /// Wörter für Sampler – mit ihnen nur Sampler.
    static let samplerWords: Set<String> = [
        "compilation", "compilations", "kompilation", "kompilationen", "sampler", "samplers"
    ]
    /// „Alle zeigen“: „Kannst du mir alle auflisten?“, „Can you list them all?“, „Show me the full list“.
    static let listAllWords: Set<String> = [
        "alle", "alles", "auflisten", "aufzaehlen", "aufzahlen", "liste", "komplett", "komplette", "kompletten",
        "vollstaendig", "vollstaendige", "vollstaendigen", "vollstandig", "vollstandige", "vollstandigen", "all", "list", "complete", "full", "every"
    ]
    /// Artikel vor einem Künstlernamen ohne Artikel („von den Smiths“).
    static let articleWords: Set<String> = ["den", "der", "dem"]
    /// Dokumentfragen, die Musikwörter enthalten können („Rechnung für die Musikanlage“).
    static let documentWords: Set<String> = [
        "rechnung", "rechnungen", "vertrag", "vertraege", "vertrage", "datei", "dateien", "dokument", "dokumente",
        "pdf", "quittung", "garantie", "anleitung", "bedienungsanleitung", "versicherung", "kaufvertrag", "beleg",
        "steuer", "invoice", "contract", "document", "file", "ordner", "folder", "invoices", "contracts",
        "documents", "files", "folders", "receipt", "receipts", "manual", "manuals", "warranty", "insurance", "tax",
        "taxes", "pdfs", "report", "reports", "bericht", "berichte", "statement", "statements"
    ]
    /// Wortanfänge für „die besten“: empfehlenswert(este), beste(n), Klassiker, wichtigste, bedeutendste …
    static let bestWords: [String] = [
        "empfehlenswert", "beste", "besten", "klassiker", "wichtigst", "bedeutendst", "top", "best", "classic",
        "essential", "must"
    ]
    /// Bestandsfragen: „Welche … habe ich?“, „Was besitze ich …?“
    static let inventoryWords: Set<String> = [
        "habe", "hab", "besitze", "have", "own", "finde", "finden", "findest", "findet", "gibt", "find", "found", "got"
    ]
    /// Deutsche Wörter → englische Genre-Begriffe der Tags (nur, wenn es den Begriff in der Sammlung gibt).
    static let genreAliases: [String: [String]] = [
        "klassik": ["classical", "classic"], "klassische": ["classical", "classic"], "klassischer": ["classical", "classic"],
        "elektronisch": ["electronic", "electronica", "electro"], "elektronische": ["electronic", "electronica", "electro"],
        "elektronischen": ["electronic", "electronica", "electro"], "elektro": ["electro", "electronic"],
        "filmmusik": ["soundtrack", "soundtracks"], "tanzmusik": ["dance"], "hiphop": ["hip hop"],
        "weihnachtsmusik": ["christmas", "christmas songs"], "weihnachtslieder": ["christmas", "christmas songs"],
        "liedermacher": ["liedermacher", "singer songwriter"], "chanson": ["chanson"], "chansons": ["chanson"]
    ]
    static let possessionWords: Set<String> = ["habe", "hab", "besitze", "gibt", "von", "have", "own", "by"]
    static let liveWords: Set<String> = ["live", "konzert", "konzerte", "konzertmitschnitt", "concert", "unplugged"]
    static let compilationWords: Set<String> = [
        "hits", "compilation", "compilations", "kompilation", "kompilationen", "sampler",
        "samplers", "singles"
    ]
    static let stopWords: Set<String> = [
        "mach", "mache", "machen", "machst", "make", "ich", "du", "mir", "mich", "mein", "meine", "meiner", "meinen", "meinem", "dir", "dich", "wir", "uns", "man",
        "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer", "und", "oder", "aber",
        "zu", "zum", "zur", "fuer", "fur", "von", "vom", "mit", "aus", "in", "im", "auf", "an", "am", "bei", "nach",
        "kannst", "koenntest", "konntest", "kann", "koennte", "konnte", "wuerde", "wurde", "moechte", "mochte",
        "will", "soll", "sollte", "gerne", "gern", "bitte", "mal", "noch", "auch", "etwas", "was", "welche",
        "welcher", "welches", "wie", "habe", "hab", "hast", "hat", "haben", "ist", "sind", "gibt", "es", "heute",
        "abend", "jetzt", "gerade", "ein", "paar", "einige", "mehr", "davon", "andere", "anderes", "anderen",
        "sammlung", "meiner", "empfehlenswert", "empfehlenswerteste", "empfehlenswertesten", "beste", "besten",
        "gute", "guten", "gutes", "schoene", "schone", "a", "an", "the", "some", "me", "my", "i", "you", "can",
        "could", "would", "like", "want", "to", "of", "for", "from", "with", "please", "any", "what", "which",
        "something", "genre", "genres", "richtung", "stil", "art", "so", "sowas", "aehnliches", "ahnliches",
        "vor", "gib", "such", "suche", "finde", "spiel", "spiele", "fuer", "dafuer", "hier",
        "does", "did", "are", "there", "have", "has", "got", "anything", "good", "great", "nice", "this", "that",
        "these", "those", "and", "but", "about", "tonight", "today", "now", "should", "will", "all", "how", "many",
        "much", "who", "where", "when", "out", "just", "really", "maybe", "them", "they", "their", "your", "our",
        "get", "give", "show", "tell", "let", "lets", "list", "play", "put", "need", "own", "collection",
        "best", "greatest", "ofs"
    ]
    static let numberWords: [String: Int] = [
        "eins": 1, "einen": 1, "zwei": 2, "drei": 3, "vier": 4, "fuenf": 5, "funf": 5, "sechs": 6, "sieben": 7,
        "acht": 8, "neun": 9, "zehn": 10, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
        "seven": 7, "eight": 8, "nine": 9, "ten": 10
    ]
    static let decadeWords: [String: Int] = [
        "fuenfziger": 1950, "funfziger": 1950, "sechziger": 1960, "siebziger": 1970, "achtziger": 1980,
        "neunziger": 1990, "nullerjahre": 2000, "zweitausender": 2000, "fifties": 1950, "sixties": 1960,
        "seventies": 1970, "eighties": 1980, "nineties": 1990
    ]

    /// - Parameters:
    ///   - previous: Wunsch der vorigen Antwort, falls sie eine Musik-Antwort war.
    ///   - isFollowUp: Die Frage bezieht sich auf die vorige („Noch andere?“).
    /// - Returns: der Wunsch – oder `nil`, wenn es keine Musikfrage ist.
    static func analyze(
        _ question: String, vocabulary: MusicVocabulary, previous: MusicRequest? = nil, isFollowUp: Bool = false
    ) -> MusicRequest? {
        let normalized = splittingCompounds(transliterated(question))
        let tokens = normalized.split(separator: " ").map(String.init)
        guard !tokens.isEmpty, tokens.allSatisfy({ !documentWords.contains($0) }) else { return nil }
        let padded = " " + normalized + " "

        var request = MusicRequest()
        // Genres: ganze Wörter („post punk“, auch zusammengeschrieben „postpunk“). Ein Begriff, der in einem
        // längeren gefundenen steckt („punk“ in „post punk“), fällt weg – er würde die Auswahl verwässern.
        var found = vocabulary.genreTerms.filter { term in
            !meaninglessGenreTerms.contains(term) && (padded.contains(" \(term) ") || (term.contains(" ") && tokens.contains(term.replacingOccurrences(of: " ", with: ""))))
        }
        // Deutsche Wörter für Genres, die in den Tags englisch stehen („Klassik“ → „classical“).
        for token in tokens {
            for term in genreAliases[token] ?? [] where vocabulary.genreTerms.contains(term) { found.insert(term) }
        }
        request.genres = found.filter { term in
            !found.contains { other in other != term && (" " + other + " ").contains(" " + term + " ") }
        }.sorted()
        // Künstler: ganzer Name, mindestens 3 Zeichen, kein Genre und kein Füllwort.
        let hasMusicWord = tokens.contains(where: musicWords.contains)
        let hasSuggestWord = tokens.contains(where: suggestWords.contains)
        func isArtistKey(_ key: String) -> Bool {
            key.count >= 3 && !vocabulary.genreTerms.contains(key) && !stopWords.contains(key)
                && !musicWords.contains(key) && padded.contains(" \(key) ")
        }
        var artists = Set(vocabulary.artists.compactMap { key, name in isArtistKey(key) ? name : nil })
        // Ohne Artikel („Smiths-Songs“, „von den Smiths“): nur mit Musik- oder Vorschlagswort oder nach „den/der/dem“ –
        // sonst wäre „Police“ in „find the police report“ ein Künstler.
        for (key, name) in vocabulary.artistsWithoutArticle where !artists.contains(name) && isArtistKey(key) {
            let afterArticle = articleWords.contains { padded.contains(" \($0) \(key) ") }
            if hasMusicWord || hasSuggestWord || afterArticle { artists.insert(name) }
        }
        request.artists = artists.sorted()
        (request.firstYear, request.lastYear) = years(in: tokens)
        request.count = count(in: tokens)
        request.includesLive = tokens.contains(where: liveWords.contains)
        request.includesCompilations = tokens.contains(where: compilationWords.contains) || normalized.contains("best of")
            || normalized.contains("greatest hits")
        let kinds = compilationKinds(normalized: normalized, tokens: tokens)
        if !kinds.isEmpty { request.onlyCompilations = kinds }
        if tokens.contains(where: { token in bestWords.contains { token.hasPrefix($0) } }) { request.wantsBest = true }
        if tokens.contains(where: inventoryWords.contains) { request.wantsOverview = true }
        if tokens.contains(where: listAllWords.contains) {
            request.listsAll = true
            request.wantsOverview = true
        }
        let asksForSongs = tokens.contains(where: songWords.contains)
        if asksForSongs { request.wantsSongs = true }

        // Übrige Wörter: Wunsch für die Suche nach Bedeutung.
        let known = Set(request.genres.flatMap { $0.split(separator: " ").map(String.init) })
            .union(tokens.filter { genreAliases[$0] != nil })
            .union(request.artists.flatMap { MediaNaming.normalized($0).split(separator: " ").map(String.init) })
        request.wish = tokens.filter { token in
            token.count > 2 && !stopWords.contains(token) && !musicWords.contains(token) && !suggestWords.contains(token)
                && !known.contains(token) && numberWords[token] == nil && !isYearToken(token)
                && !liveWords.contains(token) && !compilationWords.contains(token) && !lookupWords.contains(token)
                && !listAllWords.contains(token) && !songWords.contains(token)
        }.joined(separator: " ")

        // „Was habe ich von Depeche Mode?“ – Künstler aus der Sammlung und eine Frage nach dem Bestand.
        let asksForArtist = !request.artists.isEmpty && tokens.contains(where: possessionWords.contains)
        let hasCriteria = !request.genres.isEmpty || !request.artists.isEmpty || request.firstYear != nil
        // „Welche Punk-Platten findest du?“, „Is there any punk in my collection?“ – eindeutiges Genre oder Künstler.
        let looksUp = tokens.contains(where: lookupWords.contains)
            && (!request.artists.isEmpty || request.genres.contains { !ambiguousGenreTerms.contains($0) })
        // „Welche Greatest Hits habe ich?“, „Show me some singles“ – Art der Zusammenstellung samt Frage oder Wunsch.
        let asksForCompilations = request.onlyCompilations != nil
            && (hasSuggestWord || tokens.contains(where: lookupWords.contains) || tokens.contains(where: inventoryWords.contains))
        let isMusic = hasMusicWord || asksForArtist || (hasSuggestWord && hasCriteria) || looksUp || asksForCompilations

        if isMusic, previous == nil || !isFollowUp { return request }
        // Im Musik-Gespräch bleibt es bei Musik, wenn die Frage etwas Musikalisches enthält oder sich auf die
        // vorige bezieht („Lieber ruhiges Pop oder Rock“, „Noch andere?“): Wunsch erben, Neues ersetzt Entsprechendes.
        guard let previous, isMusic || isFollowUp || hasCriteria || hasSuggestWord else { return nil }
        var merged = previous
        if !request.genres.isEmpty || !request.artists.isEmpty {
            merged.genres = request.genres
            merged.artists = request.artists
            merged.wish = request.wish
        } else if !request.wish.isEmpty {
            merged.wish = request.wish
        }
        if request.firstYear != nil { (merged.firstYear, merged.lastYear) = (request.firstYear, request.lastYear) }
        if request.count != nil { merged.count = request.count }
        merged.includesLive = merged.includesLive || request.includesLive
        merged.includesCompilations = merged.includesCompilations || request.includesCompilations
        if let kinds = request.onlyCompilations { merged.onlyCompilations = kinds }
        if request.wantsBest == true { merged.wantsBest = true }
        if request.wantsOverview == true { merged.wantsOverview = true }
        merged.listsAll = request.listsAll
        // „Und welche Alben?“ nach Songs: zurück zu Alben; sonst bleibt es bei Songs.
        if asksForSongs {
            merged.wantsSongs = true
        } else if tokens.contains(where: albumWords.contains) {
            merged.wantsSongs = nil
        }
        return merged
    }

    /// Nach welchen Zusammenstellungen gefragt wird. „Best of“ allein bleibt offen („the best of Saxon“ meint
    /// die besten Alben) – nur „Best-of-Alben“, „Best ofs“ und „Greatest Hits“ meinen Best-ofs.
    static func compilationKinds(normalized: String, tokens: [String]) -> [CompilationKind] {
        var kinds: [CompilationKind] = []
        if tokens.contains(where: samplerWords.contains) { kinds.append(.samplers) }
        let padded = " " + normalized + " "
        let bestOfs = ["best ofs", "greatest hits", "best of alben", "best of album", "best of albums", "best of cds",
                       "best of platten"].contains { padded.contains(" \($0) ") }
        if bestOfs { kinds.append(.bestOfs) }
        if tokens.contains("singles") { kinds.append(.singles) }
        return kinds
    }

    /// Bezieht sich die Frage auf die vorige Musik-Antwort („Noch andere?“, „Etwas Ruhigeres?“)?
    static func isFollowUp(_ question: String) -> Bool {
        if ChatPrompt.dependsOnPrevious(question) { return true }
        let words = Set(splittingCompounds(transliterated(question)).split(separator: " ").map(String.init))
        let markers: Set<String> = [
            "noch", "andere", "anderes", "anderen", "weitere", "weiteres", "mehr", "aehnlich", "aehnliches",
            "stattdessen", "sonst", "other", "another", "more", "similar", "else", "instead"
        ]
        if !words.isDisjoint(with: markers) { return true }
        // „Kannst du mir alle auflisten?“ – nur, wenn sonst nichts Inhaltliches in der Frage steht
        // („alle Notizen zu Scrum auflisten“ ist eine neue Frage).
        guard !words.isDisjoint(with: listAllWords) else { return false }
        return words.allSatisfy { word in
            word.count <= 2 || listAllWords.contains(word) || stopWords.contains(word) || musicWords.contains(word)
                || suggestWords.contains(word) || lookupWords.contains(word) || songWords.contains(word)
                || numberWords[word] != nil
        }
    }

    /// Wortenden, die abgetrennt werden („ordersongs“ → „order songs“, „hintergrundmusik“ → „hintergrund musik“).
    /// Nicht „lied“, „album“, „platte“: „Mitglied“, „Fotoalbum“, „Festplatte“.
    static let compoundEndings = ["songs", "tracks", "musik"]

    /// Zusammengeschriebene Song- und Musikwörter trennen – mindestens 3 Buchstaben davor.
    static func splittingCompounds(_ normalized: String) -> String {
        normalized.split(separator: " ").map { token -> String in
            let word = String(token)
            for ending in compoundEndings where word.hasSuffix(ending) && word.count >= ending.count + 3 {
                return String(word.dropLast(ending.count)) + " " + ending
            }
            return word
        }.joined(separator: " ")
    }

    /// Klein, ohne Akzente, Umlaute als ae/oe/ue, nur Buchstaben und Ziffern.
    static func transliterated(_ text: String) -> String {
        let replaced = text.lowercased()
            .replacingOccurrences(of: "ä", with: "ae").replacingOccurrences(of: "ö", with: "oe")
            .replacingOccurrences(of: "ü", with: "ue").replacingOccurrences(of: "ß", with: "ss")
            // „80's“ → „80s“ (sonst „80 s“).
            .replacing(/(\d)['’`´]s\b/) { "\($0.output.1)s" }
        return MediaNaming.normalized(replaced)
    }

    static func isYearToken(_ token: String) -> Bool {
        let word = token.hasSuffix("ern") ? String(token.dropLast()) : token
        return decadeWords[word] != nil || Int(word) != nil || word.wholeMatch(of: /(\d{2}|\d{4})(?:er|s)/) != nil
    }

    /// Schlüssel für Vergleiche: beide Schreibweisen von Umlauten („motoerhead“ und „motorhead“).
    static func keys(_ text: String) -> Set<String> {
        [transliterated(text), MediaNaming.normalized(text)]
    }

    /// „80er“, „1980er“, „achtziger“, „80s“, „eighties“ → Jahrzehnt; „1983“ → genau dieses Jahr.
    static func years(in tokens: [String]) -> (Int?, Int?) {
        for token in tokens {
            // „achtzigern“, „80ern“ (Dativ) wie „achtziger“, „80er“.
            let word = token.hasSuffix("ern") ? String(token.dropLast()) : token
            if let start = decadeWords[word] { return (start, start + 9) }
            if let match = word.wholeMatch(of: /(\d{2}|\d{4})(?:er|s)/), let number = Int(match.output.1) {
                let start = number < 100 ? (number >= 30 ? 1900 + number : 2000 + number) : number
                return (start, start + 9)
            }
            if token.count == 4, let year = Int(token), (1900...2099).contains(year) { return (year, year) }
        }
        return (nil, nil)
    }

    /// „die 3 besten“, „drei Alben“, „5 Vorschläge“ – nur 1…20.
    static func count(in tokens: [String]) -> Int? {
        for token in tokens {
            if let number = Int(token), (1...20).contains(number) { return number }
            if let number = numberWords[token], token != "einen" { return number }
        }
        return nil
    }
}

/// Was eine Folgefrage von den bisherigen Musik-Antworten eines Chats braucht.
struct MusicContext: Sendable, Equatable {
    /// Wunsch der letzten Antwort, falls sie eine Musik-Antwort war.
    var request: MusicRequest?
    /// Bisher empfohlene (in Antworten zitierte) Alben – Pfade ihrer Steckbriefe.
    var recommendedPaths: [String] = []

    init(request: MusicRequest? = nil, recommendedPaths: [String] = []) {
        self.request = request
        self.recommendedPaths = recommendedPaths
    }

    init(turns: [ChatTurn]) {
        let lastAnswer = turns.last { $0.role == .assistant }
        request = lastAnswer?.music?.request
        recommendedPaths = turns.filter { $0.role == .assistant && $0.music != nil }.flatMap { turn in
            let cited = ChatPrompt.citedNumbers(in: turn.text)
            return turn.sources.filter { cited.contains($0.number) }.map(\.path)
        }
    }
}
