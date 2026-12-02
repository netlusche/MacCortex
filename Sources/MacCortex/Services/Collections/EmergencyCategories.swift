import Foundation

/// Eine Kategorie der Notfallmappe, z. B. „Versicherungen“ – mit eigenen Suchbegriffen.
struct EmergencyCategory: Sendable, Identifiable, Equatable, Hashable {
    /// Fester Schlüssel: „insurance“ usw. für die Vorgaben, „custom-…“ für eigene Kategorien.
    var key: String
    var title: String
    /// SF Symbol.
    var symbol: String
    /// Suchbegriffe, durch Komma getrennt – wie das Thema einer Themenmappe.
    var terms: String
    /// „Trifft nicht zu“ (z. B. kein Auto): wird nicht durchsucht, ihre Vorschläge sind ausgeblendet.
    var isApplicable = true

    var id: String { key }
    var isBuiltIn: Bool { EmergencyCategories.defaults.contains { $0.key == key } }
}

enum EmergencyCategories {
    /// Thema einer Notfallmappe – wird für Beschreibungen an das Sprachmodell gegeben.
    static let topic = "Notfallmappe: wichtige persönliche Dokumente und Verträge"
    static let defaultName = "Notfallmappe"
    static let customSymbol = "folder"

    /// Vorgaben in dieser Reihenfolge. Suchbegriffe sind bewusst konkret (Dokumentarten statt Oberbegriffe).
    static let defaults: [EmergencyCategory] = [
        EmergencyCategory(
            key: "insurance", title: "Versicherungen", symbol: "shield.lefthalf.filled",
            terms: "Versicherungsschein, Versicherungspolice, Haftpflichtversicherung, Hausratversicherung, Lebensversicherung, Berufsunfähigkeitsversicherung, Unfallversicherung, Krankenversicherung"
        ),
        EmergencyCategory(
            key: "property", title: "Immobilie, Kredite & Darlehen", symbol: "house",
            terms: "Grundbuchauszug, Kaufvertrag Immobilie, Darlehensvertrag, Baufinanzierung, Hypothek, Kreditvertrag, Tilgungsplan, Mietvertrag"
        ),
        EmergencyCategory(
            key: "taxes", title: "Steuern", symbol: "building.columns",
            terms: "Einkommensteuerbescheid, Steuerbescheid, Einkommensteuererklärung, Finanzamt, Steuernummer, Steuer-Identifikationsnummer"
        ),
        EmergencyCategory(
            key: "bank", title: "Bank & Konten", symbol: "banknote",
            terms: "Kontoauszug, Girokonto, Bankverbindung, Kontoeröffnung, Depot, Sparkonto, Kreditkarte, Bankvollmacht"
        ),
        EmergencyCategory(
            key: "pension", title: "Rente & Altersvorsorge", symbol: "hourglass",
            terms: "Renteninformation, Rentenbescheid, Deutsche Rentenversicherung, Betriebsrente, Riester-Rente, Rürup-Rente, Altersvorsorge, Versorgungswerk"
        ),
        EmergencyCategory(
            key: "certificates", title: "Zeugnisse & Nachweise", symbol: "graduationcap",
            terms: "Arbeitszeugnis, Abschlusszeugnis, Diplom, Zertifikat, Arbeitsvertrag, Berufsabschluss"
        ),
        EmergencyCategory(
            key: "identity", title: "Ausweise & Personenstand", symbol: "person.text.rectangle",
            terms: "Personalausweis, Reisepass, Geburtsurkunde, Heiratsurkunde, Eheurkunde, Meldebescheinigung, Familienstammbuch, Führerschein"
        ),
        EmergencyCategory(
            key: "health", title: "Gesundheit & Vollmachten", symbol: "cross.case",
            terms: "Patientenverfügung, Vorsorgevollmacht, Betreuungsverfügung, Impfpass, Arztbrief, Krankenkasse, Organspendeausweis"
        ),
        EmergencyCategory(
            key: "vehicles", title: "Fahrzeuge", symbol: "car",
            terms: "Fahrzeugschein, Zulassungsbescheinigung, Fahrzeugbrief, Kfz-Versicherung, Kfz-Steuer, Leasingvertrag Fahrzeug"
        ),
        EmergencyCategory(
            key: "contracts", title: "Verträge & Testament", symbol: "signature",
            terms: "Testament, Erbvertrag, Ehevertrag, Vertragsbestätigung, Mobilfunkvertrag, Stromvertrag, Mitgliedschaft, Abonnement"
        ),
    ]

    /// Wörter in Ordner- und Dateinamen, die auf eine Kategorie hinweisen (klein, zusammengesetzte Form).
    /// Mit „=“ muss das ganze Wort passen (ggf. mit Plural-Endung), sonst genügt es, wenn das Wort es enthält –
    /// „versicherung“ passt so auch zu „Hausratversicherung“, „=bank“ aber nicht zu „Datenbank“.
    static let folderKeywords: [String: [String]] = [
        "insurance": ["versicherung", "=police", "=policen"],
        "property": ["immobilie", "grundbuch", "darlehen", "=kredit", "hypothek", "baufinanzierung", "eigentumswohnung"],
        "taxes": ["steuer", "finanzamt", "=elster"],
        "bank": ["=bank", "konto", "konten", "=depot", "sparkasse", "volksbank"],
        "pension": ["=rente", "renten", "betriebsrente", "altersvorsorge", "=pension", "riester", "versorgungswerk"],
        "certificates": ["zeugnis", "zertifikat", "=diplom"],
        "identity": ["ausweis", "reisepass", "urkunde", "personenstand", "stammbuch", "führerschein", "meldebescheinigung"],
        "health": ["gesundheit", "patientenverfügung", "vollmacht", "betreuungsverfügung", "=arzt", "krankenkasse", "=impfpass"],
        "vehicles": ["=auto", "=kfz", "=pkw", "fahrzeug", "=motorrad"],
        "contracts": ["=vertrag", "verträge", "testament", "erbvertrag", "nachlass", "ehevertrag"],
    ]

    /// Stichwörter einer Kategorie. Eigene Kategorien nutzen ihre einzelnen Suchbegriffe (ein Wort, ab 4 Buchstaben);
    /// kurze Wörter müssen ganz passen („Hund“ nicht in „Hundert“).
    static func keywords(for category: EmergencyCategory) -> [String] {
        if let builtIn = folderKeywords[category.key] { return builtIn }
        return category.terms
            .split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
            .map { normalized($0.trimmingCharacters(in: .whitespaces)) }
            .filter { $0.count >= 4 && !$0.contains(" ") }
            .map { $0.count < 6 ? "=" + $0 : $0 }
    }

    /// Neue eigene Kategorie mit eindeutigem Schlüssel.
    static func custom(title: String, terms: String) -> EmergencyCategory {
        EmergencyCategory(
            key: "custom-" + UUID().uuidString.lowercased(), title: title, symbol: customSymbol, terms: terms
        )
    }

    // MARK: Ordner- und Dateinamen

    /// Der Ordner- oder Dateiname (unterhalb von `home`), der ein Stichwort enthält – sonst nil.
    /// Der Ordner, der am nächsten an der Datei liegt, zählt zuerst; der Dateiname zuletzt.
    static func matchingName(in path: String, keywords: [String], home: String = NSHomeDirectory()) -> String? {
        guard !keywords.isEmpty else { return nil }
        let homePrefix = CollectionFolders.normalized(home) + "/"
        guard path.hasPrefix(homePrefix) else { return nil }
        var components = String(path.dropFirst(homePrefix.count)).split(separator: "/").map(String.init)
        guard let fileName = components.popLast() else { return nil }
        let stem = (fileName as NSString).deletingPathExtension
        for name in components.reversed() + [stem] where matches(name, keywords: keywords) {
            return name == stem ? fileName : name
        }
        return nil
    }

    static func matches(_ name: String, keywords: [String]) -> Bool {
        let words = normalized(name).components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        return keywords.contains { keyword in
            if keyword.hasPrefix("=") {
                let word = String(keyword.dropFirst())
                return words.contains { candidate in
                    candidate == word || pluralSuffixes.contains { candidate == word + $0 }
                }
            }
            return words.contains { word in
                word.contains(keyword) && !excludedWords.contains { word.contains($0) }
            }
        }
    }

    private static let pluralSuffixes = ["e", "n", "en", "s", "er"]
    /// Wörter, die ein Stichwort enthalten, aber etwas anderes meinen („Steuerung“ ist keine Steuer).
    private static let excludedWords = ["steuerung"]

    /// Kleinbuchstaben in zusammengesetzter Form – Dateinamen kommen unter macOS oft zerlegt (NFD).
    static func normalized(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased()
    }
}
