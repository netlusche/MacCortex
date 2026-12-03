import Foundation
import Testing
@testable import MacCortex

/// Prüft den String Catalog (Schlüssel = englische Texte, Übersetzung = Deutsch) und die
/// Info.plist-Texte. Ob jeder Text aus dem Code im Katalog steht, prüft `scripts/l10n.py check`
/// nach einem Build – dafür braucht es die vom Compiler erzeugten .stringsdata.
@Suite("Lokalisierung")
struct LocalizationTests {
    private static let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Resources")

    private struct Catalog: Decodable {
        struct Entry: Decodable {
            struct Localization: Decodable {
                struct Unit: Decodable { let state: String; let value: String }
                let stringUnit: Unit?
            }
            let extractionState: String?
            let shouldTranslate: Bool?
            let localizations: [String: Localization]?
        }
        let sourceLanguage: String
        let strings: [String: Entry]
    }

    private func catalog() throws -> Catalog {
        let data = try Data(contentsOf: Self.resources.appending(path: "Localizable.xcstrings"))
        return try JSONDecoder().decode(Catalog.self, from: data)
    }

    /// Platzhalter-Typen in Argument-Reihenfolge, z. B. „%2$@ … %1$lld“ → ["lld", "@"].
    private func placeholders(_ text: String) -> [String] {
        let pattern = /%(?:(\d+)\$)?(lld|llu|ld|lu|d|u|lf|f|@)/
        let matches = text.replacingOccurrences(of: "%%", with: "").matches(of: pattern)
        return matches.enumerated()
            .map { index, match in (match.output.1.flatMap { Int($0) } ?? index + 1, String(match.output.2)) }
            .sorted { $0.0 < $1.0 }
            .map(\.1)
    }

    @Test func catalogUsesEnglishKeys() throws {
        #expect(try catalog().sourceLanguage == "en")
    }

    @Test func germanValuesKeepPlaceholders() throws {
        for (key, entry) in try catalog().strings {
            guard let unit = entry.localizations?["de"]?.stringUnit else { continue }
            #expect(unit.state == "translated", "\(key)")
            #expect(placeholders(unit.value) == placeholders(key), "\(key) → \(unit.value)")
        }
    }

    @Test func everyTextHasGerman() throws {
        for (key, entry) in try catalog().strings where entry.shouldTranslate != false {
            #expect(entry.localizations?["de"]?.stringUnit != nil, "ohne Deutsch: \(key)")
        }
    }

    /// Tests laufen ohne Katalog, also auf Englisch: Vorgaben mit englischen und deutschen Suchbegriffen.
    @Test func englishDefaultsKeepGermanSearchTerms() throws {
        let insurance = try #require(EmergencyCategories.defaults.first { $0.key == "insurance" })
        #expect(insurance.title == "Insurance")
        #expect(insurance.terms.contains("insurance policy"))
        #expect(insurance.terms.contains("Versicherungsschein"))
        #expect(EmergencyCategories.folderKeywords["insurance"]?.contains("versicherung") == true)
        #expect(EmergencyCategories.folderKeywords["insurance"]?.contains("insurance") == true)
    }

    @Test func noStaleOrHalfMarkedEntries() throws {
        for (key, entry) in try catalog().strings {
            #expect(entry.extractionState != "stale", "nicht mehr im Code: \(key)")
            if entry.shouldTranslate == false {
                #expect(entry.localizations == nil, "nicht übersetzen, hat aber Übersetzung: \(key)")
            }
        }
    }

    @Test func infoPlistTextsExistInBothLanguages() throws {
        let plist = try #require(
            NSDictionary(contentsOf: Self.resources.appending(path: "Info.plist")) as? [String: Any]
        )
        let german = try #require(
            NSDictionary(contentsOf: Self.resources.appending(path: "de.lproj/InfoPlist.strings")) as? [String: String]
        )
        #expect(plist["CFBundleDevelopmentRegion"] as? String == "en")
        #expect(Set(plist["CFBundleLocalizations"] as? [String] ?? []) == ["en", "de"])

        let usageKeys = Set(plist.keys.filter { $0.hasSuffix("UsageDescription") })
        #expect(!usageKeys.isEmpty)
        #expect(Set(german.keys) == usageKeys)
        for key in usageKeys {
            #expect(german[key] != plist[key] as? String, "\(key) ist nicht übersetzt")
        }
    }

    @Test func languageChoicesMapToSupportedLocalizations() {
        #expect(AppLanguage.english.effectiveLocalization == "en")
        #expect(AppLanguage.german.effectiveLocalization == "de")
        #expect(AppLanguage.supported.contains(AppLanguage.system.effectiveLocalization))
    }
}
