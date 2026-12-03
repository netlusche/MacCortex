import Foundation

/// Ein Eintrag der Notfall-Übersicht: ein Vertrag, Konto, eine Police oder ein Ansprechpartner –
/// mit den Angaben, die Angehörige im Ernstfall brauchen.
struct EmergencyEntry: Sendable, Identifiable, Equatable {
    enum Origin: String, Sendable {
        /// Vom Sprachmodell aus einem Dokument übernommen.
        case automatic
        /// Vom Nutzer angelegt.
        case manual
    }

    /// 0 = noch nicht gespeichert.
    var id: Int64 = 0
    /// Schlüssel der Kategorie; nil = ohne Kategorie.
    var category: String?
    var fields = Fields()
    /// Zugehörige Dokumente (Pfade).
    var documents: [String] = []
    var origin: Origin = .manual
    /// Vom Nutzer geändert – wird nie automatisch überschrieben.
    var isEdited = false
    /// Vom Nutzer geprüft – wird nie automatisch überschrieben.
    var isChecked = false
    var createdAt = Date.now
    var updatedAt = Date.now

    /// Automatisch übernommen und weder bearbeitet noch geprüft: darf ergänzt, ersetzt oder entfernt werden.
    var isUntouched: Bool { origin == .automatic && !isEdited && !isChecked }

    /// Überschrift der Karte, z. B. „Hausratversicherung · Allianz“.
    var displayTitle: String {
        let parts = [fields.title, fields.provider].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var unique: [String] = []
        for part in parts where !unique.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
            unique.append(part)
        }
        return unique.isEmpty ? String(localized: "Untitled entry") : unique.joined(separator: " · ")
    }

    /// Die Angaben eines Eintrags. Leerer Text = keine Angabe. Als JSON gespeichert, damit Felder dazukommen können.
    struct Fields: Codable, Sendable, Equatable, Hashable {
        var provider = ""
        var title = ""
        var number = ""
        var customerNumber = ""
        var phone = ""
        var email = ""
        var address = ""
        var website = ""
        var contribution = ""
        var noticePeriod = ""
        var emergencyAction = ""
        var notes = ""

        init() {}

        // Fehlende Felder (ältere Fassungen) sind leer.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            for field in EmergencyField.allCases {
                if let key = CodingKeys(stringValue: field.storageKey),
                   let value = try container.decodeIfPresent(String.self, forKey: key) {
                    self[keyPath: field.keyPath] = value
                }
            }
        }

        var isEmpty: Bool { EmergencyField.allCases.allSatisfy { self[keyPath: $0.keyPath].isBlank } }

        /// Ohne Leerzeichen am Anfang und Ende.
        var trimmed: Fields {
            var copy = self
            for field in EmergencyField.allCases {
                copy[keyPath: field.keyPath] = copy[keyPath: field.keyPath].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return copy
        }
    }
}

/// Ein Feld eines Eintrags – Beschriftung, Gruppe und wie streng es vor der Übernahme geprüft wird.
enum EmergencyField: String, CaseIterable, Sendable {
    case title, provider, number, customerNumber, contribution, noticePeriod
    case phone, email, address, website
    case emergencyAction, notes

    enum Group: String, CaseIterable {
        case contract = "Vertrag"
        case contact = "Kontakt"
        case emergency = "Für den Notfall"

        var title: String {
            switch self {
            case .contract: String(localized: "Contract")
            case .contact: String(localized: "Contact")
            case .emergency: String(localized: "In an Emergency")
            }
        }
    }

    /// Wie eine automatisch übernommene Angabe geprüft wird.
    enum Check {
        /// Nicht geprüft (Namen, Bezeichnungen).
        case none
        /// Muss als Ganzes wörtlich im Dokument stehen (Leerzeichen, Satzzeichen und Groß-/Kleinschreibung zählen nicht).
        case literal
        /// Telefonnummer: Ziffern wörtlich, „+49“ und „0“ gleichwertig.
        case phone
        /// Internetadresse: ohne „https://“ und „www.“ wörtlich.
        case website
        /// Jede Zahl darin muss wörtlich im Dokument stehen (Beträge, Fristen, Adressen).
        case numbers
        /// Füllt nur der Nutzer.
        case userOnly
    }

    var keyPath: WritableKeyPath<EmergencyEntry.Fields, String> {
        switch self {
        case .title: \.title
        case .provider: \.provider
        case .number: \.number
        case .customerNumber: \.customerNumber
        case .contribution: \.contribution
        case .noticePeriod: \.noticePeriod
        case .phone: \.phone
        case .email: \.email
        case .address: \.address
        case .website: \.website
        case .emergencyAction: \.emergencyAction
        case .notes: \.notes
        }
    }

    var storageKey: String { rawValue }

    var label: String {
        switch self {
        case .title: String(localized: "Title")
        case .provider: String(localized: "Provider")
        case .number: String(localized: "Number")
        case .customerNumber: String(localized: "Customer Number")
        case .contribution: String(localized: "Premium")
        case .noticePeriod: String(localized: "Notice Period")
        case .phone: String(localized: "Phone")
        case .email: String(localized: "Email")
        case .address: String(localized: "Address")
        case .website: String(localized: "Website")
        case .emergencyAction: String(localized: "What to Do in an Emergency")
        case .notes: String(localized: "Notes")
        }
    }

    var placeholder: String {
        switch self {
        case .title: String(localized: "e.g. home contents insurance")
        case .provider: String(localized: "e.g. insurer, bank, authority")
        case .number: String(localized: "Contract, policy, account or tax number")
        case .customerNumber: ""
        case .contribution: String(localized: "e.g. €12.50 per month")
        case .noticePeriod: String(localized: "e.g. 3 months to the end of the year")
        case .phone, .email, .website: ""
        case .address: String(localized: "Street, postcode, town")
        case .emergencyAction: String(localized: "e.g. report the death, cancel the contract")
        case .notes: ""
        }
    }

    var group: Group {
        switch self {
        case .title, .provider, .number, .customerNumber, .contribution, .noticePeriod: .contract
        case .phone, .email, .address, .website: .contact
        case .emergencyAction, .notes: .emergency
        }
    }

    var isMultiline: Bool { self == .address || self == .emergencyAction || self == .notes }

    var check: Check {
        switch self {
        case .title, .provider: .none
        case .number, .customerNumber, .email: .literal
        case .phone: .phone
        case .website: .website
        case .contribution, .noticePeriod, .address: .numbers
        case .emergencyAction, .notes: .userOnly
        }
    }
}

// MARK: - Prüfen und Zusammenführen

enum EmergencyEntries {
    /// Übernimmt nur Angaben, die im Dokumenttext belegt sind – erfundene Nummern bleiben so draußen.
    /// Felder, die nur der Nutzer füllt, werden geleert.
    static func verified(_ fields: EmergencyEntry.Fields, against text: String) -> EmergencyEntry.Fields {
        let document = compact(text)
        var result = fields.trimmed
        for field in EmergencyField.allCases {
            let value = result[keyPath: field.keyPath]
            guard !value.isEmpty else { continue }
            if !isSupported(value, check: field.check, in: document) {
                result[keyPath: field.keyPath] = ""
            }
        }
        return result
    }

    static func isSupported(_ value: String, check: EmergencyField.Check, in document: String) -> Bool {
        switch check {
        case .none:
            return true
        case .userOnly:
            return false
        case .literal:
            let needle = compact(value)
            return needle.count >= 3 && document.contains(needle)
        case .website:
            var address = value.lowercased()
            for prefix in ["https://", "http://", "www."] where address.hasPrefix(prefix) {
                address.removeFirst(prefix.count)
            }
            while address.hasSuffix("/") { address.removeLast() }
            let needle = compact(address)
            return needle.count >= 4 && document.contains(needle)
        case .phone:
            let digits = value.filter(\.isASCIIDigit)
            guard digits.count >= 5 else { return false }
            var variants = [digits]
            if digits.hasPrefix("49") {
                variants += ["0" + digits.dropFirst(2), "490" + digits.dropFirst(2)]
            } else if digits.hasPrefix("0"), !digits.hasPrefix("00") {
                variants += ["49" + digits.dropFirst(), "490" + digits.dropFirst()]
            } else if digits.hasPrefix("0049") {
                variants += ["0" + digits.dropFirst(4), "49" + digits.dropFirst(4)]
            }
            return variants.contains { document.contains($0) }
        case .numbers:
            let numbers = value.split(whereSeparator: \.isWhitespace)
                .map { compact(String($0)) }
                .filter { $0.contains(where: \.isASCIIDigit) }
            return !numbers.isEmpty && numbers.allSatisfy { document.contains($0) }
        }
    }

    /// Kleinbuchstaben, nur Buchstaben und Ziffern – so zählen Leerzeichen, Bindestriche und Schrägstriche nicht.
    static func compact(_ text: String) -> String {
        String(text.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(Character.init))
    }

    /// Lohnt sich ein Eintrag? Ein Anbieter oder eine Nummer muss es mindestens geben.
    static func isUseful(_ fields: EmergencyEntry.Fields) -> Bool {
        !fields.provider.isBlank || !fields.number.isBlank || !fields.customerNumber.isBlank
    }

    /// Wo eine neu ausgelesene Angabe hingehört.
    enum Placement: Equatable {
        /// Zu diesem vorhandenen Eintrag (Index in `entries`).
        case existing(Int)
        case new
    }

    /// Gleiche Kategorie und gleiche Nummer → derselbe Vertrag. Ohne Nummer auf einer Seite: gleicher Anbieter
    /// und keine abweichende Bezeichnung. Verschiedene Nummern sind immer verschiedene Verträge.
    static func placement(of fields: EmergencyEntry.Fields, category: String?, in entries: [EmergencyEntry]) -> Placement {
        let number = compact(fields.number)
        let provider = compact(fields.provider)
        let title = compact(fields.title)

        if !number.isEmpty,
           let index = entries.firstIndex(where: { $0.category == category && compact($0.fields.number) == number }) {
            return .existing(index)
        }
        guard !provider.isEmpty else { return .new }
        let index = entries.firstIndex { entry in
            guard entry.category == category, compact(entry.fields.provider) == provider else { return false }
            let otherNumber = compact(entry.fields.number)
            if !number.isEmpty, !otherNumber.isEmpty { return false }
            let otherTitle = compact(entry.fields.title)
            return title.isEmpty || otherTitle.isEmpty || title == otherTitle
        }
        return index.map(Placement.existing) ?? .new
    }

    /// Ergänzt einen vorhandenen Eintrag um ein weiteres Dokument. Unberührte automatische Einträge bekommen
    /// zusätzlich fehlende Angaben; bearbeitete oder geprüfte bleiben, wie sie sind.
    static func merged(_ entry: EmergencyEntry, with fields: EmergencyEntry.Fields, document: String) -> EmergencyEntry {
        var result = entry
        if !result.documents.contains(document) { result.documents.append(document) }
        guard entry.isUntouched else { return result }
        for field in EmergencyField.allCases where result.fields[keyPath: field.keyPath].isBlank {
            result.fields[keyPath: field.keyPath] = fields[keyPath: field.keyPath]
        }
        return result
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
