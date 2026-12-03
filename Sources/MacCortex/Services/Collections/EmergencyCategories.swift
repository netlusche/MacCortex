import Foundation

/// Eine Kategorie der Notfallmappe, z. B. „Versicherungen“ – mit eigenen Suchbegriffen.
/// Eine Ebene Unterkategorien: `parentKey` verweist auf die Hauptkategorie (z. B. „Haftpflicht“ unter „Versicherungen“).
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
    /// Schlüssel der Hauptkategorie – nil für eine Hauptkategorie.
    var parentKey: String? = nil
    /// Eigener Suchbereich (Ordner samt Unterordnern). Leer = wie übergeordnet (Hauptkategorie bzw. Mappe).
    /// Ein eigener Bereich ersetzt den übergeordneten, er schränkt ihn nicht nur ein.
    var searchFolders: [String] = []

    var id: String { key }
    var isBuiltIn: Bool { EmergencyCategories.defaults.contains { $0.key == key } }
    var isSubcategory: Bool { parentKey != nil }
}

enum EmergencyCategories {
    /// Thema einer Notfallmappe – wird für Beschreibungen an das (deutsche) Prompt gegeben.
    static let topic = "Notfallmappe: wichtige persönliche Dokumente und Verträge"
    static var defaultName: String { String(localized: "Emergency Folder") }
    static let customSymbol = "folder"

    /// Vorgaben in dieser Reihenfolge. Suchbegriffe sind bewusst konkret (Dokumentarten statt Oberbegriffe).
    /// Titel folgen der Sprache der Oberfläche. Suchbegriffe: auf Deutsch nur die deutschen, sonst englische
    /// und deutsche (viele Unterlagen sind deutsch, auch bei englischer Oberfläche). Die Sprache steht beim
    /// Start fest – deshalb genügt eine Berechnung. Gespeicherte Mappen behalten ihre Titel und Begriffe.
    static let defaults: [EmergencyCategory] = templates.map { template in
        EmergencyCategory(
            key: template.key, title: template.title, symbol: template.symbol,
            terms: AppLanguage.running == "de" ? template.german : template.english + ", " + template.german,
            parentKey: template.parentKey
        )
    }

    private struct Template {
        let key: String
        let title: String
        let symbol: String
        let german: String
        let english: String
        var parentKey: String? = nil
    }

    private static let templates: [Template] = [
        Template(
            key: "insurance", title: String(localized: "Insurance"), symbol: "shield.lefthalf.filled",
            german: "Versicherungsschein, Versicherungspolice, Versicherungsbedingungen, Nachtrag zum Versicherungsschein, Beitragsrechnung Versicherung",
            english: "insurance policy, policy schedule, insurance certificate, policy terms, insurance premium"
        ),
        Template(
            key: "insurance-liability", title: String(localized: "Liability"), symbol: "shield.lefthalf.filled",
            german: "Privathaftpflichtversicherung, Haftpflichtversicherung, Hundehalterhaftpflicht, Diensthaftpflicht",
            english: "personal liability insurance, liability insurance, pet liability insurance",
            parentKey: "insurance"
        ),
        Template(
            key: "insurance-home", title: String(localized: "Home Contents & Buildings"), symbol: "shield.lefthalf.filled",
            german: "Hausratversicherung, Wohngebäudeversicherung, Gebäudeversicherung, Elementarschadenversicherung, Glasversicherung",
            english: "home contents insurance, buildings insurance, homeowners insurance, flood insurance",
            parentKey: "insurance"
        ),
        Template(
            key: "insurance-health", title: String(localized: "Health & Long-Term Care"), symbol: "shield.lefthalf.filled",
            german: "Krankenversicherung, Krankenzusatzversicherung, Zahnzusatzversicherung, Pflegeversicherung, Pflegezusatzversicherung, Auslandsreisekrankenversicherung",
            english: "health insurance, supplementary health insurance, dental insurance, long-term care insurance, travel health insurance",
            parentKey: "insurance"
        ),
        Template(
            key: "insurance-life", title: String(localized: "Life & Disability"), symbol: "shield.lefthalf.filled",
            german: "Lebensversicherung, Risikolebensversicherung, Berufsunfähigkeitsversicherung, private Rentenversicherung, Sterbegeldversicherung",
            english: "life insurance, term life insurance, disability insurance, income protection insurance, funeral insurance",
            parentKey: "insurance"
        ),
        Template(
            key: "insurance-accident", title: String(localized: "Accident"), symbol: "shield.lefthalf.filled",
            german: "Unfallversicherung, Kinderunfallversicherung, Unfallpolice",
            english: "accident insurance, personal accident insurance",
            parentKey: "insurance"
        ),
        Template(
            key: "insurance-legal", title: String(localized: "Legal Protection"), symbol: "shield.lefthalf.filled",
            german: "Rechtsschutzversicherung, Verkehrsrechtsschutz, Privatrechtsschutz",
            english: "legal expenses insurance, legal protection insurance",
            parentKey: "insurance"
        ),
        Template(
            key: "property", title: String(localized: "Property, Loans & Mortgages"), symbol: "house",
            german: "Grundbuchauszug, Kaufvertrag Immobilie, Darlehensvertrag, Baufinanzierung, Hypothek, Kreditvertrag, Tilgungsplan, Mietvertrag",
            english: "land register extract, property purchase agreement, loan agreement, mortgage, home loan, repayment schedule, rental agreement"
        ),
        Template(
            key: "taxes", title: String(localized: "Taxes"), symbol: "building.columns",
            german: "Einkommensteuerbescheid, Steuerbescheid, Einkommensteuererklärung, Finanzamt, Steuernummer, Steuer-Identifikationsnummer",
            english: "income tax assessment, tax assessment, tax return, tax office, tax number, tax identification number"
        ),
        Template(
            key: "bank", title: String(localized: "Bank & Accounts"), symbol: "banknote",
            german: "Kontoauszug, Girokonto, Bankverbindung, Kontoeröffnung, Depot, Sparkonto, Kreditkarte, Bankvollmacht",
            english: "bank statement, current account, checking account, bank details, securities account, savings account, credit card"
        ),
        Template(
            key: "pension", title: String(localized: "Pension & Retirement"), symbol: "hourglass",
            german: "Renteninformation, Rentenbescheid, Deutsche Rentenversicherung, Betriebsrente, Riester-Rente, Rürup-Rente, Altersvorsorge, Versorgungswerk",
            english: "pension statement, pension notice, state pension, company pension, retirement savings, pension fund"
        ),
        Template(
            key: "certificates", title: String(localized: "Certificates & Records"), symbol: "graduationcap",
            german: "Arbeitszeugnis, Abschlusszeugnis, Diplom, Zertifikat, Arbeitsvertrag, Berufsabschluss",
            english: "employment reference, degree certificate, diploma, certificate, employment contract, qualification"
        ),
        Template(
            key: "identity", title: String(localized: "IDs & Civil Status"), symbol: "person.text.rectangle",
            german: "Personalausweis, Reisepass, Geburtsurkunde, Heiratsurkunde, Eheurkunde, Meldebescheinigung, Familienstammbuch, Führerschein",
            english: "identity card, passport, birth certificate, marriage certificate, residence registration, driving licence, driver’s license"
        ),
        Template(
            key: "health", title: String(localized: "Health & Powers of Attorney"), symbol: "cross.case",
            german: "Patientenverfügung, Vorsorgevollmacht, Betreuungsverfügung, Impfpass, Arztbrief, Krankenkasse, Organspendeausweis",
            english: "living will, advance directive, power of attorney, health care proxy, vaccination record, medical report, organ donor card"
        ),
        Template(
            key: "vehicles", title: String(localized: "Vehicles"), symbol: "car",
            german: "Fahrzeugschein, Zulassungsbescheinigung, Fahrzeugbrief, Kfz-Versicherung, Kfz-Steuer, Leasingvertrag Fahrzeug",
            english: "vehicle registration, registration certificate, car insurance, vehicle tax, car lease"
        ),
        Template(
            key: "contracts", title: String(localized: "Contracts & Will"), symbol: "signature",
            german: "Testament, Erbvertrag, Ehevertrag, Vertragsbestätigung, Mobilfunkvertrag, Stromvertrag, Mitgliedschaft, Abonnement",
            english: "last will, inheritance contract, prenuptial agreement, contract confirmation, mobile phone contract, electricity contract, membership, subscription"
        ),
    ]

    /// Wörter in Ordner- und Dateinamen, die auf eine Kategorie hinweisen (klein, zusammengesetzte Form).
    /// Mit „=“ muss das ganze Wort passen (ggf. mit Plural-Endung), sonst genügt es, wenn das Wort es enthält –
    /// „versicherung“ passt so auch zu „Hausratversicherung“, „=bank“ aber nicht zu „Datenbank“.
    /// Englische Wörter kommen nur bei englischer Oberfläche dazu – die deutsche bleibt unverändert.
    static let folderKeywords: [String: [String]] = AppLanguage.running == "de"
        ? germanFolderKeywords
        : germanFolderKeywords.merging(englishFolderKeywords) { german, english in german + english }

    private static let germanFolderKeywords: [String: [String]] = [
        "insurance": ["versicherung", "=police", "=policen"],
        "insurance-liability": ["haftpflicht"],
        "insurance-home": ["hausrat", "wohngebäude", "gebäudeversicherung", "elementarschaden"],
        "insurance-health": ["krankenversicherung", "krankenzusatz", "zahnzusatz", "pflegeversicherung", "pflegezusatz", "auslandsreisekranken"],
        "insurance-life": ["lebensversicherung", "risikoleben", "berufsunfähig", "sterbegeld"],
        "insurance-accident": ["unfallversicherung"],
        "insurance-legal": ["rechtsschutz"],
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

    private static let englishFolderKeywords: [String: [String]] = [
        "insurance": ["insurance", "=policy", "=policies"],
        "insurance-liability": ["liability"],
        "insurance-home": ["homeowner", "=household"],
        "insurance-health": ["=dental"],
        "insurance-life": ["=annuity", "=disability"],
        "insurance-accident": ["=accident"],
        "insurance-legal": ["=legal"],
        "property": ["mortgage", "=property", "=loan", "=deed"],
        "taxes": ["=tax", "=taxes"],
        "bank": ["=banking", "=account", "=savings", "brokerage"],
        "pension": ["retirement"],
        "certificates": ["certificate", "diploma"],
        "identity": ["passport", "=identity", "marriage", "=license", "=licence"],
        "health": ["=health", "=medical", "vaccination", "directive"],
        "vehicles": ["=car", "vehicle", "motorcycle"],
        "contracts": ["contract", "=will", "inheritance"],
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

    /// Neue eigene Kategorie mit eindeutigem Schlüssel – mit `parentKey` als Unterkategorie.
    static func custom(title: String, terms: String, parentKey: String? = nil) -> EmergencyCategory {
        EmergencyCategory(
            key: "custom-" + UUID().uuidString.lowercased(), title: title, symbol: customSymbol, terms: terms,
            parentKey: parentKey
        )
    }

    /// Name für Dokumente und Einträge, die direkt in einer Hauptkategorie mit Unterkategorien liegen.
    static var generalTitle: String { String(localized: "General") }

    /// Vorgegebene Unterkategorien einer Hauptkategorie.
    static func defaultSubcategories(of key: String) -> [EmergencyCategory] {
        defaults.filter { $0.parentKey == key }
    }

    /// Suchbegriffe der Vorgabe, bevor es Unterkategorien gab. Stehen sie noch so in einer Mappe,
    /// werden sie beim Übernehmen der Unterkategorien durch die neue, allgemeinere Vorgabe ersetzt.
    static let termsBeforeSubcategories: [String: String] = [
        "insurance": "Versicherungsschein, Versicherungspolice, Haftpflichtversicherung, Hausratversicherung, Lebensversicherung, Berufsunfähigkeitsversicherung, Unfallversicherung, Krankenversicherung",
    ]

    /// Fehlende vorgegebene Unterkategorien einer Hauptkategorie – für bestehende Mappen.
    static func missingSubcategories(of parent: EmergencyCategory, in categories: [EmergencyCategory]) -> [EmergencyCategory] {
        let existing = Set(categories.map(\.key))
        return defaultSubcategories(of: parent.key).filter { !existing.contains($0.key) }
    }

    /// Übernimmt die vorgegebenen Unterkategorien in eine bestehende Mappe (hinter die Hauptkategorie bzw. ihre
    /// vorhandenen Unterkategorien). Unveränderte alte Suchbegriffe der Hauptkategorie werden aktualisiert.
    static func addingDefaultSubcategories(of parentKey: String, to categories: [EmergencyCategory]) -> [EmergencyCategory] {
        guard let parentIndex = categories.firstIndex(where: { $0.key == parentKey }) else { return categories }
        var result = categories
        if let oldTerms = termsBeforeSubcategories[parentKey], result[parentIndex].terms == oldTerms,
           let newTerms = defaults.first(where: { $0.key == parentKey })?.terms {
            result[parentIndex].terms = newTerms
        }
        let missing = missingSubcategories(of: result[parentIndex], in: result)
        let insertAt = (result.lastIndex { $0.parentKey == parentKey } ?? parentIndex) + 1
        result.insert(contentsOf: missing, at: insertAt)
        return result
    }

    /// Bringt die Liste in Baum-Reihenfolge: jede Hauptkategorie, direkt gefolgt von ihren Unterkategorien.
    /// Unterkategorien ohne (gültige) Hauptkategorie werden zu Hauptkategorien – es gibt nur eine Ebene.
    static func ordered(_ categories: [EmergencyCategory]) -> [EmergencyCategory] {
        let topKeys = Set(categories.filter { $0.parentKey == nil }.map(\.key))
        var normalized = categories
        for index in normalized.indices {
            if let parent = normalized[index].parentKey, !topKeys.contains(parent) { normalized[index].parentKey = nil }
        }
        return normalized.filter { $0.parentKey == nil }.flatMap { parent in
            [parent] + normalized.filter { $0.parentKey == parent.key }
        }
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

// MARK: Baum

extension Array where Element == EmergencyCategory {
    /// Hauptkategorien in Reihenfolge.
    var topLevel: [EmergencyCategory] { filter { $0.parentKey == nil } }

    func category(_ key: String?) -> EmergencyCategory? {
        guard let key else { return nil }
        return first { $0.key == key }
    }

    func children(of key: String) -> [EmergencyCategory] {
        filter { $0.parentKey == key }
    }

    /// Die Kategorie und ihre Unterkategorien.
    func family(of key: String) -> Set<String> {
        Set([key] + children(of: key).map(\.key))
    }

    /// Hauptkategorie einer Kategorie (für eine Hauptkategorie: sie selbst).
    func topLevelKey(of key: String?) -> String? {
        guard let category = category(key) else { return nil }
        return category.parentKey ?? category.key
    }

    /// Wird durchsucht und gezählt: selbst zutreffend und – bei einer Unterkategorie – auch die Hauptkategorie.
    func isActive(_ category: EmergencyCategory) -> Bool {
        guard category.isApplicable else { return false }
        guard let parentKey = category.parentKey else { return true }
        return self.category(parentKey)?.isApplicable ?? true
    }

    /// Wirksamer Suchbereich: der eigene, sonst der der Hauptkategorie, sonst der der Mappe (leer = ganzer Index).
    func effectiveSearchFolders(of category: EmergencyCategory, collection: [String]) -> [String] {
        if !category.searchFolders.isEmpty { return category.searchFolders }
        if let parent = self.category(category.parentKey), !parent.searchFolders.isEmpty { return parent.searchFolders }
        return collection
    }

    /// „Versicherungen › Haftpflicht“ bzw. nur „Steuern“.
    func pathTitle(of key: String?) -> String? {
        guard let category = category(key) else { return nil }
        guard let parent = self.category(category.parentKey) else { return category.title }
        return "\(parent.title) › \(category.title)"
    }
}
