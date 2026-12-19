import Foundation

/// Was der Nutzer sehen bzw. empfohlen haben möchte – erkannt aus der Frage, gespeichert mit der Antwort
/// (damit Folgefragen wie „Noch andere?“ den Wunsch erben).
struct FilmRequest: Codable, Sendable, Equatable {
    /// Genres, wie TMDb sie speichert („Science Fiction“, „Komödie“).
    var genres: [String] = []
    /// „Komödien oder Dramen“: eines der Genres genügt; sonst müssen alle passen („Action-Komödie“).
    var anyGenre = false
    /// Regie oder Besetzung („Filme von Kubrick“, „mit Tom Hanks“) – Namen wie gespeichert.
    var people: [String] = []
    /// Übrige inhaltliche Wörter („spannend“, „Zeitreise“) – für die Suche nach Bedeutung.
    var wish: String = ""
    var firstYear: Int?
    var lastYear: Int?
    /// Gewünschte Anzahl („3 Filme“).
    var count: Int?
    /// „die besten“: nach Bewertung.
    var wantsBest: Bool?
    /// Bestandsfrage („Welche Western habe ich?“): alle bzw. eine Übersicht.
    var wantsOverview: Bool?
    /// „Kannst du alle auflisten?“ – gilt nur für diese Frage.
    var listsAll: Bool?

    /// Braucht TMDb-Angaben – Filme ohne sie fallen dann weg.
    var needsDetails: Bool { !genres.isEmpty || !people.isEmpty }
}

/// Mit einer Film-Antwort gespeichert: der Wunsch und wie viele Filme dazu passten.
struct FilmAnswerInfo: Codable, Sendable, Equatable {
    var request: FilmRequest
    var matchCount: Int
}

/// Genres und Personen der Filmsammlung – zum Erkennen in der Frage.
struct FilmVocabulary: Sendable, Equatable {
    /// Genres wie gespeichert.
    var genres: Set<String> = []
    /// Normalisierter voller Name → Name wie gespeichert (Regie und Besetzung).
    var people: [String: String] = [:]
    /// Nachname → Name, nur wenn er in der Sammlung genau einer Person gehört („kubrick“ → „Stanley Kubrick“).
    var surnames: [String: String] = [:]
}

/// Erkennt Filmfragen („Welche Science-Fiction-Filme habe ich?“, „Recommend a comedy movie“).
/// Nötig ist ein Filmwort – oder ein Schau-Wort mit eindeutigem Film-Genre bzw. einer Stimmung
/// („Ich möchte eine Komödie schauen“, „something scary to watch“) – oder eine Folgefrage im Film-Gespräch.
enum FilmQuestion {
    static let filmWords: Set<String> = [
        "film", "filme", "filmen", "films", "movie", "movies", "spielfilm", "spielfilme", "kinofilm", "kinofilme",
        "kino", "regie", "regisseur", "regisseurin", "regisseure", "director", "directors", "directed", "filmabend"
    ]
    /// Gucken, ansehen – zusammen mit einem Filmwort eindeutig ein Wunsch.
    static let watchWords: Set<String> = strongWatchWords.union(["sehen", "see"])
    /// Schau-Wörter, die auch ohne Filmwort zählen – zusammen mit Genre oder Stimmung. Nicht „sehen“
    /// („Ich möchte sehen, welche Notizen …“).
    static let strongWatchWords: Set<String> = [
        "schauen", "schaue", "schaun", "anschauen", "ansehen", "gucken", "gucke", "angucken", "watch", "watching",
        "streamen", "stream"
    ]
    /// Film-Genres, die mit einem Schau-Wort eindeutig einen Film meinen. Nicht Familie, Musik, Historie, Drama,
    /// Abenteuer („Ich möchte mir die Notizen zur Familie ansehen“).
    static let unambiguousGenres: Set<String> = [
        "Komödie", "Thriller", "Horror", "Western", "Science Fiction", "Krimi", "Liebesfilm", "Kriegsfilm",
        "Dokumentarfilm", "Animation", "Fantasy", "Mystery", "Action"
    ]
    /// Dokumente, die man sich ansieht – nie eine Filmfrage.
    static let viewedDocumentWords: Set<String> = [
        "belege", "unterlagen", "notizen", "notiz", "praesentation", "praesentationen", "folien", "tabelle",
        "tabellen", "mail", "mails", "email", "emails", "fotos", "bilder", "slides", "notes", "spreadsheet", "photos",
        "item", "items", "aufgabe", "aufgaben", "task", "tasks", "todo", "todos", "punkte"
    ]
    /// Genre-Wörter, die in Dokumentfragen häufig sind („Was habe ich zum Thema Krieg?“, „Action Items“) –
    /// für „In deinen Filmen suchen“ kein Hinweis auf Filme.
    static let commonTopicWords: Set<String> = [
        "krieg", "action", "dokumentation", "dokumentationen", "doku", "dokus", "crime", "sf"
    ]
    /// Stimmungen → Genres (Wortanfänge, deutsch). Gilt nur, wenn die Frage kein Genre nennt.
    static let moodPrefixes: [(prefix: String, genres: [String])] = [
        ("schmunzel", ["Komödie"]), ("lustig", ["Komödie"]), ("witzig", ["Komödie"]), ("heiter", ["Komödie"]),
        ("spannend", suspense), ("packend", suspense), ("gruselig", ["Horror"]),
        ("unheimlich", ["Horror"]), ("romantisch", ["Liebesfilm"]), ("traurig", ["Drama"]), ("bewegend", ["Drama"]),
        ("beruehrend", ["Drama"]), ("beruhrend", ["Drama"]), ("duester", dark), ("duster", dark), ("finster", dark),
        ("nachdenklich", ["Drama"]), ("anspruchsvoll", ["Drama"]), ("gemuetlich", cozy), ("gemutlich", cozy),
        ("entspannt", cozy)
    ]
    /// Stimmungen → Genres (ganze Wörter, vor allem englisch).
    static let moodWords: [String: [String]] = [
        "lachen": ["Komödie"], "leicht": ["Komödie"], "leichte": ["Komödie"], "leichtes": ["Komödie"],
        "leichten": ["Komödie"], "funny": ["Komödie"], "laugh": ["Komödie"], "light": ["Komödie"],
        "lighthearted": ["Komödie"], "hilarious": ["Komödie"], "thrilling": suspense, "exciting": suspense,
        "suspenseful": suspense, "gripping": suspense, "scary": ["Horror"], "creepy": ["Horror"], "spooky": ["Horror"],
        "romantic": ["Liebesfilm"], "moving": ["Drama"], "sad": ["Drama"], "touching": ["Drama"],
        "dark": dark, "bleak": dark, "grim": dark, "gloomy": dark, "thoughtful": ["Drama"], "feelgood": cozy,
        "cozy": cozy, "cosy": cozy, "relaxing": cozy, "relaxed": cozy
    ]
    /// Stimmungen aus mehreren Wörtern.
    static let moodPhrases: [String: [String]] = [
        "thought provoking": ["Drama"], "feel good": cozy
    ]
    static let suspense = ["Thriller", "Krimi", "Mystery", "Action"]
    static let dark = ["Thriller", "Horror", "Mystery", "Krimi"]
    static let cozy = ["Komödie", "Familie", "Liebesfilm"]
    /// „was Düsteres schauen“, „something weird to watch“: etwas Unbestimmtes – ein Film.
    static let indefiniteWords: Set<String> = ["was", "etwas", "irgendwas", "irgendetwas", "something", "anything"]
    /// Lesen statt schauen – Bücher sind Dokumente, nie Filme.
    static let readWords: Set<String> = [
        "lesen", "lese", "liest", "buch", "buecher", "buechern", "bucher", "buchern", "roman", "romane", "romanen",
        "ebook", "ebooks", "hoerbuch", "hoerbuecher", "read", "reading", "book", "books", "novel", "novels"
    ]

    /// Genres zu einem Stimmungswort – leer, wenn es keines ist.
    static func moodGenres(of token: String) -> [String] {
        if let genres = moodWords[token] { return genres }
        return moodPrefixes.first { token.hasPrefix($0.prefix) }?.genres ?? []
    }
    /// Wortenden, die abgetrennt werden („horrorfilme“ → „horror filme“) – mindestens 3 Buchstaben davor.
    static let compoundEndings = ["filmen", "filme", "films", "film", "movies", "movie"]
    /// Musikfragen mit Filmwort („Filmmusik“, „Soundtracks“) bleiben Musik.
    static let musicMarkers: Set<String> = ["filmmusik", "soundtrack", "soundtracks", "score", "ost"]
    /// „Komödien oder Dramen“.
    static let alternativeWords: Set<String> = ["oder", "or", "bzw", "beziehungsweise"]
    /// Wörter, die keine Namen sind, auch wenn ein Nachname so lautet („Will“, „Love“).
    static let nonNameWords: Set<String> = ["will", "love", "king", "young", "bell", "rock", "best", "star"]

    /// Wörter → Genre wie bei TMDb (deutsch). Nur Genres, die es in der Sammlung gibt, zählen.
    static let genreAliases: [String: String] = [
        "scifi": "Science Fiction", "sf": "Science Fiction",
        "komoedie": "Komödie", "komoedien": "Komödie", "komodie": "Komödie", "komodien": "Komödie",
        "comedy": "Komödie", "comedies": "Komödie", "thriller": "Thriller", "thrillers": "Thriller", "action": "Action",
        "abenteuer": "Abenteuer", "adventure": "Abenteuer", "adventures": "Abenteuer",
        "liebesfilm": "Liebesfilm", "liebes": "Liebesfilm", "romanze": "Liebesfilm", "romanzen": "Liebesfilm",
        "romance": "Liebesfilm", "romcom": "Liebesfilm", "romcoms": "Liebesfilm",
        "krimi": "Krimi", "krimis": "Krimi", "kriminal": "Krimi", "crime": "Krimi", "mystery": "Mystery",
        "fantasy": "Fantasy", "horror": "Horror", "grusel": "Horror", "historie": "Historie", "historisch": "Historie",
        "historische": "Historie", "historischen": "Historie", "history": "Historie", "historical": "Historie",
        "kriegsfilm": "Kriegsfilm", "kriegs": "Kriegsfilm", "krieg": "Kriegsfilm", "musik": "Musik",
        "musical": "Musik", "musicals": "Musik", "familie": "Familie", "familien": "Familie", "family": "Familie",
        "kinder": "Familie", "kids": "Familie", "western": "Western", "animation": "Animation",
        "animations": "Animation", "animiert": "Animation", "animated": "Animation", "zeichentrick": "Animation",
        "cartoon": "Animation", "cartoons": "Animation", "dokumentar": "Dokumentarfilm", "doku": "Dokumentarfilm",
        "dokus": "Dokumentarfilm", "dokumentation": "Dokumentarfilm", "dokumentationen": "Dokumentarfilm",
        "documentary": "Dokumentarfilm", "documentaries": "Dokumentarfilm", "drama": "Drama", "dramen": "Drama",
        "dramas": "Drama", "fernseh": "TV-Film"
    ]
    /// Mehrwortige Genres und Wendungen („science fiction“, „war movie“ – „war“ allein ist deutsch).
    static let genrePhrases: [String: String] = [
        "science fiction": "Science Fiction", "sci fi": "Science Fiction", "war movie": "Kriegsfilm",
        "war movies": "Kriegsfilm", "war film": "Kriegsfilm", "war films": "Kriegsfilm", "tv film": "TV-Film",
        "tv movie": "TV-Film"
    ]

    /// - Parameters:
    ///   - previous: Wunsch der vorigen Antwort, falls sie eine Film-Antwort war.
    ///   - isFollowUp: Die Frage bezieht sich auf die vorige („Noch andere?“).
    /// - Returns: der Wunsch – oder `nil`, wenn es keine Filmfrage ist.
    /// - Parameter forced: „In deinen Filmen suchen“ – die Frage gilt in jedem Fall als Filmfrage.
    static func analyze(
        _ question: String, vocabulary: FilmVocabulary, previous: FilmRequest? = nil, isFollowUp: Bool = false,
        forced: Bool = false
    ) -> FilmRequest? {
        let plain = MusicQuestion.transliterated(question)
        let plainTokens = plain.split(separator: " ").map(String.init)
        guard !plainTokens.isEmpty else { return nil }
        let normalized = splittingCompounds(plain)
        let tokens = normalized.split(separator: " ").map(String.init)
        // Lesen ohne Filmwort („Welche Krimis soll ich lesen?“) – Bücher; „Filme nach Romanen“ bleibt Film.
        let reads = plainTokens.contains(where: readWords.contains) && !tokens.contains(where: filmWords.contains)
        guard forced || (
            plainTokens.allSatisfy({ !MusicQuestion.documentWords.contains($0) && !viewedDocumentWords.contains($0) })
                && plainTokens.allSatisfy({ !musicMarkers.contains($0) }) && !reads
        ) else { return nil }
        let padded = " " + normalized + " "

        var request = FilmRequest()
        var genres = Set<String>()
        var genreWords = Set<String>()
        for (phrase, genre) in genrePhrases where padded.contains(" \(phrase) ") && vocabulary.genres.contains(genre) {
            genres.insert(genre)
            genreWords.formUnion(phrase.split(separator: " ").map(String.init))
        }
        for token in tokens {
            if let genre = genreAliases[token], vocabulary.genres.contains(genre) {
                genres.insert(genre)
                genreWords.insert(token)
            }
            // Genre unter seinem eigenen Namen („Western“, „Mystery“).
            for genre in vocabulary.genres where MusicQuestion.transliterated(genre) == token {
                genres.insert(genre)
                genreWords.insert(token)
            }
        }
        let namesGenre = !genres.isEmpty
        let isUnambiguous = !genres.isDisjoint(with: unambiguousGenres)
        request.anyGenre = genres.count > 1 && tokens.contains(where: alternativeWords.contains)
        // Stimmung („was zum Schmunzeln“, „etwas Spannendes“) – nur, wenn kein Genre genannt ist.
        var moodTokens = Set<String>()
        for (phrase, moods) in moodPhrases where padded.contains(" \(phrase) ") {
            moodTokens.formUnion(phrase.split(separator: " ").map(String.init))
            if !namesGenre { genres.formUnion(moods.filter(vocabulary.genres.contains)) }
        }
        for token in tokens {
            let moods = moodGenres(of: token).filter(vocabulary.genres.contains)
            guard !moods.isEmpty else { continue }
            moodTokens.insert(token)
            if !namesGenre { genres.formUnion(moods) }
        }
        if !namesGenre, genres.count > 1 { request.anyGenre = true }
        request.genres = genres.sorted()

        // Personen: voller Name, sonst ein Nachname, der genau einer Person gehört.
        var people = Set<String>()
        var nameWords = Set<String>()
        for (key, name) in vocabulary.people where key.contains(" ") && padded.contains(" \(key) ") {
            people.insert(name)
            nameWords.formUnion(key.split(separator: " ").map(String.init))
        }
        for token in tokens where !nameWords.contains(token) && token.count >= 4 && !isReserved(token)
            && genreAliases[token] == nil && !genreWords.contains(token) {
            if let name = vocabulary.surnames[token] {
                people.insert(name)
                nameWords.insert(token)
            }
        }
        request.people = people.sorted()

        (request.firstYear, request.lastYear) = MusicQuestion.years(in: tokens)
        request.count = MusicQuestion.count(in: tokens)
        if tokens.contains(where: isBestWord) {
            request.wantsBest = true
        }
        if tokens.contains(where: MusicQuestion.inventoryWords.contains) { request.wantsOverview = true }
        let listsAll = tokens.contains(where: MusicQuestion.listAllWords.contains)
        if listsAll {
            request.listsAll = true
            request.wantsOverview = true
        }
        request.wish = tokens.filter { token in
            token.count > 2 && !isReserved(token) && !genreWords.contains(token) && !nameWords.contains(token)
                && !moodTokens.contains(token) && !isBestWord(token) && MusicQuestion.numberWords[token] == nil && !MusicQuestion.isYearToken(token)
                && !alternativeWords.contains(token)
        }.joined(separator: " ")

        let hasFilmWord = tokens.contains(where: filmWords.contains)
        let hasCriteria = !request.genres.isEmpty || !request.people.isEmpty || request.firstYear != nil
        let asks = tokens.contains(where: MusicQuestion.suggestWords.contains) || tokens.contains(where: watchWords.contains)
            || request.wantsBest == true || request.wantsOverview == true
            || tokens.contains(where: MusicQuestion.lookupWords.contains)
        // Ohne Filmwort: schauen/gucken/watch mit eindeutigem Film-Genre oder einer Stimmung.
        let watches = tokens.contains(where: strongWatchWords.contains)
        let isFilm = forced || (hasFilmWord && (hasCriteria || asks))
            || (watches && (isUnambiguous || (!namesGenre && !moodTokens.isEmpty && !request.genres.isEmpty)
                || asksForSomething(tokens)))

        if isFilm, previous == nil || !isFollowUp { return request }
        // Im Film-Gespräch bleibt es bei Filmen, wenn die Frage etwas dazu enthält oder sich auf die vorige bezieht.
        guard let previous, isFilm || isFollowUp || hasCriteria else { return nil }
        var merged = previous
        if !request.genres.isEmpty || !request.people.isEmpty {
            merged.genres = request.genres
            merged.anyGenre = request.anyGenre
            merged.people = request.people
            merged.wish = request.wish
        } else if !request.wish.isEmpty {
            merged.wish = request.wish
        }
        if request.firstYear != nil { (merged.firstYear, merged.lastYear) = (request.firstYear, request.lastYear) }
        if request.count != nil { merged.count = request.count }
        if request.wantsBest == true { merged.wantsBest = true }
        if request.wantsOverview == true { merged.wantsOverview = true }
        merged.listsAll = request.listsAll
        return merged
    }

    /// „was Düsteres schauen“, „etwas Schönes gucken“, „was schauen“, „something weird to watch“ – nicht aber
    /// „was zu Scrum anschauen“ (ein Thema, kein Wunsch).
    static func asksForSomething(_ tokens: [String]) -> Bool {
        for (index, token) in tokens.enumerated() where indefiniteWords.contains(token) {
            guard index + 1 < tokens.count else { continue }
            let next = tokens[index + 1]
            if strongWatchWords.contains(next) { return true }
            // Deutsch: ein Adjektiv als Hauptwort („Düsteres“, „Lustiges“).
            if next.count >= 5, next.hasSuffix("es"), !isReserved(next) { return true }
            // Englisch: „something weird to watch“.
            if index + 2 < tokens.count, tokens[index + 2] == "to", ["something", "anything"].contains(token) { return true }
        }
        return false
    }

    /// Mehrdeutige Genre-Frage ohne Film-, Schau- oder Lese-Wort („Welche Krimis habe ich?“): Sie geht an die
    /// Dokumente, unter der Antwort steht „In deinen Filmen suchen“.
    static func couldMeanFilms(_ question: String) -> Bool {
        let plain = MusicQuestion.transliterated(question)
        let plainTokens = plain.split(separator: " ").map(String.init)
        guard plainTokens.allSatisfy({ !MusicQuestion.documentWords.contains($0) && !viewedDocumentWords.contains($0)
            && !readWords.contains($0) && !musicMarkers.contains($0) }) else { return false }
        let normalized = splittingCompounds(plain)
        let tokens = normalized.split(separator: " ").map(String.init)
        guard !tokens.contains(where: { filmWords.contains($0) || strongWatchWords.contains($0) }) else { return false }
        let padded = " " + normalized + " "
        let names = tokens.filter { !commonTopicWords.contains($0) }.compactMap { genreAliases[$0] }
            + genrePhrases.filter { padded.contains(" \($0.key) ") }.map(\.value)
        guard names.contains(where: unambiguousGenres.contains) else { return false }
        return tokens.contains(where: MusicQuestion.inventoryWords.contains)
            || tokens.contains(where: MusicQuestion.suggestWords.contains)
            || tokens.contains(where: MusicQuestion.lookupWords.contains)
    }

    /// „die besten“, „Klassiker“ – und „klassische Science-Fiction-Filme“: Das gilt nur bei Filmen, bei Musik ist
    /// „klassisch“ ein Genre.
    static func isBestWord(_ token: String) -> Bool {
        MusicQuestion.bestWords.contains { token.hasPrefix($0) } || token.hasPrefix("klassisch")
    }

    /// Schneller Vorab-Test ohne Index: Nur dann lohnt es, die Filme zu laden.
    static func mightBeFilmQuestion(_ question: String, inFilmConversation: Bool) -> Bool {
        if inFilmConversation { return true }
        return splittingCompounds(MusicQuestion.transliterated(question)).split(separator: " ")
            .contains { filmWords.contains(String($0)) || strongWatchWords.contains(String($0)) }
    }

    /// Füllwörter, Fragewörter und Filmwörter – weder Name noch Wunsch.
    static func isReserved(_ token: String) -> Bool {
        MusicQuestion.stopWords.contains(token) || filmWords.contains(token) || watchWords.contains(token)
            || MusicQuestion.suggestWords.contains(token) || MusicQuestion.lookupWords.contains(token)
            || MusicQuestion.listAllWords.contains(token) || MusicQuestion.inventoryWords.contains(token)
            || nonNameWords.contains(token) || followUpWords.contains(token) || extraStopWords.contains(token)
    }

    /// „Noch andere?“, „Etwas Ähnliches?“ – kein Wunsch.
    static let followUpWords: Set<String> = [
        "noch", "andere", "anderes", "anderen", "weitere", "weiteres", "weiteren", "mehr", "aehnlich", "aehnliches",
        "aehnliche", "stattdessen", "sonst", "other", "another", "more", "similar", "else", "instead"
    ]
    /// Füllwörter, die in Filmfragen dazukommen.
    static let extraStopWords: Set<String> = [
        "mal", "einen", "einem", "einer", "eines", "welchen", "dieser", "diese", "dieses", "jemand", "fuer",
        "nacht", "wochenende", "abends", "evening", "night", "weekend", "tonight", "sollte", "soll", "sollen",
        "lohnt", "lohnen", "worth", "kennst", "know", "spielt", "spielen", "gespielt", "starring", "featuring",
        "regie", "gedreht", "made", "von", "by", "mit", "with", "sowie", "gibt", "es", "habe", "ich"
    ]

    /// Bezieht sich die Frage auf die vorige Film-Antwort („Noch andere?“, „Kannst du alle auflisten?“)?
    static func isFollowUp(_ question: String) -> Bool {
        if ChatPrompt.dependsOnPrevious(question) { return true }
        let words = Set(splittingCompounds(MusicQuestion.transliterated(question)).split(separator: " ").map(String.init))
        if !words.isDisjoint(with: followUpWords) { return true }
        guard !words.isDisjoint(with: MusicQuestion.listAllWords) else { return false }
        return words.allSatisfy { word in
            word.count <= 2 || isReserved(word) || MusicQuestion.numberWords[word] != nil
        }
    }

    /// Zusammengeschriebene Filmwörter trennen („horrorfilme“ → „horror filme“, „scifi“ bleibt).
    static func splittingCompounds(_ normalized: String) -> String {
        normalized.split(separator: " ").map { token -> String in
            let word = String(token)
            guard !filmWords.contains(word) else { return word }
            for ending in compoundEndings where word.hasSuffix(ending) && word.count >= ending.count + 3 {
                return String(word.dropLast(ending.count)) + " " + ending
            }
            return word
        }.joined(separator: " ")
    }
}

/// Was eine Folgefrage von den bisherigen Film-Antworten eines Chats braucht.
struct FilmContext: Sendable, Equatable {
    /// Wunsch der letzten Antwort, falls sie eine Film-Antwort war.
    var request: FilmRequest?
    /// Bisher empfohlene (in Antworten zitierte) Filme – Pfade ihrer Steckbriefe.
    var recommendedPaths: [String] = []

    init(request: FilmRequest? = nil, recommendedPaths: [String] = []) {
        self.request = request
        self.recommendedPaths = recommendedPaths
    }

    init(turns: [ChatTurn]) {
        let lastAnswer = turns.last { $0.role == .assistant }
        request = lastAnswer?.film?.request
        recommendedPaths = turns.filter { $0.role == .assistant && $0.film != nil }.flatMap { turn in
            let cited = ChatPrompt.citedNumbers(in: turn.text)
            return turn.sources.filter { cited.contains($0.number) }.map(\.path)
        }
    }
}
