import Foundation
import Testing
@testable import MacCortex

@Suite("Ordnerfragen – Absicht und Thema")
struct FolderQuestionTests {
    @Test func recognizesFixedCases() {
        // Eindeutig: „alles zu“.
        let tax = FolderQuestion.analyze("Wo finde ich alles zu meiner Steuer?")
        #expect(tax.intent == .folders)
        #expect(tax.topic == "steuer")
        // Ortsfrage zu etwas Eigenem.
        let thesis = FolderQuestion.analyze("Wo liegt meine Diplomarbeit?")
        #expect(thesis.intent == .location)
        #expect(thesis.topic == "diplomarbeit")
        #expect(FolderQuestion.analyze("Wo finde ich meine Versicherungsnummer?").intent == .location)
        // Keine Ordnerfrage: ein Ort in der Welt, ein Unterschied.
        #expect(FolderQuestion.analyze("Wo liegt die Sparrenburg?").intent == .none)
        #expect(FolderQuestion.analyze("Wo liegt der Unterschied zwischen Hausrat und Wohngebäude?").intent == .none)
    }

    @Test func folderWordsAndStorageWordsAreClear() {
        #expect(FolderQuestion.analyze("Welche Ordner gehören zu meinen Versicherungen?").intent == .folders)
        #expect(FolderQuestion.analyze("In welchem Verzeichnis liegen die Rechnungen?").intent == .folders)
        #expect(FolderQuestion.analyze("Wo habe ich die Kfz-Unterlagen abgelegt?").intent == .folders)
        #expect(FolderQuestion.analyze("Which folders contain my tax documents?").intent == .folders)
        #expect(FolderQuestion.analyze("Where is my thesis?").intent == .location)
        // „Inhaltsverzeichnis“ ist kein Ordner.
        #expect(FolderQuestion.analyze("Was steht im Inhaltsverzeichnis des Handbuchs?").intent == .none)
    }

    @Test func howToQuestionsAreNotFolderQuestions() {
        #expect(FolderQuestion.analyze("Wie richte ich einen Freigabeordner ein?").intent == .none)
        #expect(FolderQuestion.analyze("How do I share a folder on the TV?").intent == .none)
        // Notfallmappe „erstellen“ ohne „wie“ bleibt eine Ordnerfrage.
        let emergency = FolderQuestion.analyze(
            "Welche Ordner würdest du heranziehen, um eine Notfallmappe für meine Familie zu erstellen?"
        )
        #expect(emergency.intent == .folders)
        #expect(emergency.isEmergency)
    }

    @Test func followUpWithoutTopicInheritsIt() {
        let previous = [
            "Welche Ordner würdest du heranziehen, um eine Notfallmappe für meine Familie zu erstellen? Enthalten sollen wichtige Infos zu Versicherungen und Banken.",
            "In der Wissensbases gibt es relevante Ordner."
        ]
        let followUp = FolderQuestion.analyze("Ich möchte nur die relevanten Ordner hier lokal wissen...", previousQuestions: previous)
        #expect(followUp.intent == .folders)
        #expect(followUp.isEmergency)
        #expect(followUp.isTopicInherited)
        #expect(followUp.topic.contains("versicherungen"))
        #expect(followUp.retrievalQuestion(for: "Welche Ordner?").hasPrefix(followUp.topic))
        // Mit eigenem Thema bleibt die Frage, wie sie ist.
        let own = FolderQuestion.analyze("Wo liegt meine Diplomarbeit?", previousQuestions: previous)
        #expect(!own.isTopicInherited)
        #expect(own.retrievalQuestion(for: "Wo liegt meine Diplomarbeit?") == "Wo liegt meine Diplomarbeit?")
    }

    @Test func keywordsUseStemsAndCategoryKeywords() {
        #expect(FolderSuggester.stem("versicherungen") == "versicherung")
        #expect(FolderSuggester.stem("banken") == "bank")
        #expect(FolderSuggester.stem("sam") == "sam")
        let keywords = FolderSuggester.keywords(for: ["steuer", "banken"])
        #expect(keywords.contains("steuer"))
        #expect(keywords.contains("=bank"))
        // „Steuer“ passt zur Notfall-Kategorie Steuern → deren Stichwörter kommen dazu.
        #expect(keywords.contains("finanzamt"))
        // Kurze Namen nur als ganzes Wort: „=sam“ passt nicht zu „Sammlung“.
        #expect(!EmergencyCategories.matches("Sammlung", keywords: FolderSuggester.keywords(for: ["sams"])))
    }

    @Test func semanticNameDropsNumbering() {
        #expect(FolderSuggester.semanticName("05 - VERSICHERUNGEN") == "versicherungen")
        #expect(FolderSuggester.semanticName("06 - BANK + SPAREN + KREDIT") == "bank sparen kredit")
        #expect(FolderSuggester.semanticName("Diplomarbeit_PB") == "diplomarbeit pb")
    }
}

@Suite("Ordnerfragen – Ordner bewerten")
struct FolderRankingTests {
    private let roots = IndexRoots([.init(path: "/r", name: "Documents")])

    private func tree(_ files: [String]) -> FolderTree {
        FolderTree(files: files.map { "/r/" + $0 }, roots: roots)
    }

    @Test func treeCountsFilesBelowRootOnly() {
        let tree = tree(["Finanzen/Steuer/2020/a.pdf", "Finanzen/Steuer/b.pdf", "c.txt"])
        #expect(tree.fileCount("/r/Finanzen") == 2)
        #expect(tree.fileCount("/r/Finanzen/Steuer/2020") == 1)
        #expect(tree.fileCount("/r") == 0)
        #expect(tree.ancestors(ofFile: "/r/Finanzen/Steuer/2020/a.pdf") == ["/r/Finanzen/Steuer/2020", "/r/Finanzen/Steuer", "/r/Finanzen"])
        #expect(tree.ancestors(ofFile: "/elsewhere/x.pdf").isEmpty)
    }

    @Test func rollsUpToTopmostKeywordFolderAndBeatsSemanticParent() {
        let files = ["Finanzen/Steuer/2020/a.pdf", "Finanzen/Steuer/2021/b.pdf", "Finanzen/Steuer/2021/c.pdf",
                     "Finanzen/Gehalt/d.pdf"]
        let documents = files.prefix(3).map { ["/r/" + $0] }
        let ranked = FolderSuggester.rank(
            documents: Array(documents), tree: tree(files), keywords: ["steuer"],
            similarity: ["finanzen": 0.75], threshold: 0.70, relativeCutoff: 0.2
        )
        #expect(ranked.first?.path == "/r/Finanzen/Steuer")
        #expect(ranked.first?.matchCount == 3)
        #expect(ranked.first?.subfolders == ["2021", "2020"])
        // „Finanzen“ passt nur sinngemäß und enthält „Steuer“ – er fällt weg.
        #expect(!ranked.contains { $0.path == "/r/Finanzen" })
    }

    @Test func dropsCopyStructures() {
        let files = ["Haus/Darlehen/v1.pdf", "Haus/Darlehen/v2.pdf",
                     "Steuer/2022/Darlehen/v1.pdf", "Steuer/2022/Darlehen/v2.pdf"]
        // Gleicher Inhalt an zwei Orten: je Dokument beide Pfade.
        let documents = [["/r/Haus/Darlehen/v1.pdf", "/r/Steuer/2022/Darlehen/v1.pdf"],
                         ["/r/Haus/Darlehen/v2.pdf", "/r/Steuer/2022/Darlehen/v2.pdf"]]
        let ranked = FolderSuggester.rank(
            documents: documents, tree: tree(files), keywords: ["darlehen"], similarity: [:],
            threshold: 0.70, relativeCutoff: 0.2
        )
        #expect(ranked.count == 1)
    }

    @Test func limitsHitsOnlyFoldersAndScatteredHits() {
        let files = ["Versicherungen/a.pdf", "Versicherungen/b.pdf", "Versicherungen/c.pdf", "Versicherungen/d.pdf",
                     "Bücher/e.pdf", "Bücher/f.pdf", "Zufall/g.pdf"]
        let documents = files.map { ["/r/" + $0] }
        let ranked = FolderSuggester.rank(
            documents: documents, tree: tree(files), keywords: ["versicherung"], similarity: [:],
            threshold: 0.70, relativeCutoff: 0.2, hitsOnlyCutoff: 0.25, maxHitsOnly: 3
        )
        #expect(ranked.map(\.path) == ["/r/Versicherungen", "/r/Bücher"])
        #expect(ranked[0].nameMatch == .keyword)
        #expect(ranked[1].nameMatch == .none)
    }

    @Test func keepsNameMatchedFolderWithoutTextHits() {
        // Eingescannte Vollmachten ohne Text: Der Name allein genügt.
        let files = ["Familie/Vollmachten/scan1.pdf", "Familie/Vollmachten/scan2.pdf"]
        let ranked = FolderSuggester.rank(
            documents: [], tree: tree(files), keywords: ["vollmacht"], similarity: [:],
            threshold: 0.70, relativeCutoff: 0.2
        )
        #expect(ranked.map(\.path) == ["/r/Familie/Vollmachten"])
        #expect(ranked[0].fileCount == 2)
        #expect(ranked[0].matchCount == 0)
    }

    @Test func leadFileIsBestHitOrTheOnlyFileOfASmallNamedFolder() {
        let files = ["Uni/Thesis Notts/strategic_pricing.pdf", "Uni/Diplomarbeit/arbeit.pdf",
                     "Steuer/a.pdf", "Steuer/b.pdf", "Steuer/c.pdf", "Steuer/d.pdf"]
        // Kleiner Ordner, Name passt sinngemäß, kein Treffer im Text: seine einzige Datei ist gemeint.
        let thesis = FolderSuggester.rank(
            documents: [], tree: tree(files), keywords: [], similarity: ["thesis notts": 0.8],
            threshold: 0.70, relativeCutoff: 0.2
        )
        #expect(thesis.first?.leadFile == "/r/Uni/Thesis Notts/strategic_pricing.pdf")
        #expect(thesis.first?.examples == ["strategic_pricing.pdf"])
        // Mit Treffern: der beste Treffer im Ordner.
        let thesisHit = FolderSuggester.rank(
            documents: [["/r/Uni/Diplomarbeit/arbeit.pdf"]], tree: tree(files), keywords: ["diplomarbeit"],
            similarity: [:], threshold: 0.70, relativeCutoff: 0.2
        )
        #expect(thesisHit.first?.leadFile == "/r/Uni/Diplomarbeit/arbeit.pdf")
        // Großer Ordner ohne Treffer: keine zufällige Datei.
        let tax = FolderSuggester.rank(
            documents: [], tree: tree(files), keywords: ["steuer"], similarity: [:], threshold: 0.70, relativeCutoff: 0.2
        )
        #expect(tax.first?.path == "/r/Steuer")
        #expect(tax.first?.leadFile == nil)
        #expect(tax.first?.examples.count == 3)
    }

    @Test func combinesCategoriesForTheSameFolder() {
        func suggestion(_ path: String, _ category: String) -> FolderSuggestion {
            FolderSuggestion(path: path, matchCount: 1, fileCount: 1, examples: [], subfolders: [],
                             nameMatch: .keyword, score: 1, categories: [category])
        }
        let combined = FolderSuggester.combine(
            [[suggestion("/r/A", "Versicherungen")], [suggestion("/r/A", "Rente"), suggestion("/r/B", "Rente")]],
            maxFolders: 15
        )
        #expect(combined.map(\.path) == ["/r/A", "/r/B"])
        #expect(combined[0].categories == ["Versicherungen", "Rente"])
    }
}

@Suite("Ordnerfragen – Quellen und Verweise")
struct FolderSourceTests {
    private let roots = IndexRoots([.init(path: "/r", name: "Documents")])

    private var folder: ChatSource {
        ChatSource(
            number: 1, path: "/r/Finanzen/Steuer", location: nil, text: "", score: 5,
            folder: ChatFolderInfo(matchCount: 34, fileCount: 1143, examples: ["Bescheid 2023.pdf"], subfolders: ["2023"],
                                   categories: ["Steuern"])
        )
    }

    @Test func contextListsFoldersSeparately() {
        let context = ChatPrompt.contextMessage(question: "Wo finde ich alles zur Steuer?", sources: [folder], roots: roots)
        #expect(!context.contains("Quellen:"))
        #expect(context.contains("[O1] Ordner: Documents/Finanzen/Steuer\nKategorie: Steuern\nDateien im Index: 1143 · davon zum Thema gefunden: 34"))
        #expect(context.contains("Beispiele: Bescheid 2023.pdf"))
        #expect(context.hasSuffix("Frage: Wo finde ich alles zur Steuer?"))
    }

    @Test func folderWithoutHitsIsNotPresentedAsEvidenceAgainstIt() {
        let source = ChatSource(
            number: 1, path: "/r/Uni/Thesis Notts", location: nil, text: "", score: 2,
            folder: ChatFolderInfo(matchCount: 0, fileCount: 1, examples: ["strategic_pricing.pdf"], subfolders: [],
                                   nameMatches: true)
        )
        let block = ChatPrompt.folderBlock(source, source.folder!, roots: roots)
        #expect(!block.contains("gefunden: 0"))
        #expect(block.contains("Dateien im Index: 1 · Ordnername passt zur Frage"))
        #expect(block.contains("Beispiele: strategic_pricing.pdf"))
    }

    @Test func leadFilesComeFirstAndAreRenumbered() {
        let lead = ChatSource(number: 0, path: "/r/Uni/Thesis Notts/a.pdf", location: nil, text: "Titel", score: 0)
        let found = ChatSource(number: 1, path: "/r/b.pdf", location: "Seite 2", text: "x", score: 0.6)
        let sources = ChatPrompt.renumbered([lead, found])
        #expect(sources.map(\.number) == [1, 2])
        #expect(sources.map(\.path) == ["/r/Uni/Thesis Notts/a.pdf", "/r/b.pdf"])
        #expect(sources[1].location == "Seite 2")
    }

    @Test func parsesFolderCitationsInManyForms() {
        let text = "Steuer [O1], Versicherungen [O 2], beides [1, O3] und klein [o4]."
        #expect(ChatPrompt.citedFolders(in: text) == [1, 2, 3, 4])
        #expect(ChatPrompt.citedNumbers(in: text) == [1])
    }

    @Test func linkifiesOnlyKnownFolders() {
        let turn = UUID()
        let linked = ChatPrompt.linkifiedMarkdown("Hier [O1], nicht [O16].", validNumbers: [], validFolders: [1], turnID: turn)
        #expect(linked == "Hier [[O1]](maccortex-source://o1?turn=\(turn.uuidString)), nicht [O16].")
        let link = ChatPrompt.sourceLink(from: URL(string: "maccortex-source://o1?turn=\(turn.uuidString)")!)
        #expect(link?.number == 1)
        #expect(link?.isFolder == true)
        #expect(ChatPrompt.sourceLink(from: URL(string: "maccortex-source://3")!)?.isFolder == false)
    }

    @Test func olderSavedSourcesStillDecode() throws {
        let json = #"[{"number":1,"path":"/r/a.pdf","location":"Seite 1","text":"x","score":0.5}]"#
        let sources = try JSONDecoder().decode([ChatSource].self, from: Data(json.utf8))
        #expect(sources.first?.isFolder == false)
        // Ordnerquellen überstehen Speichern und Laden.
        let data = try JSONEncoder().encode([folder])
        #expect(try JSONDecoder().decode([ChatSource].self, from: data) == [folder])
    }

    @Test func folderSourcesFollowMovedFolders() {
        let remap = PathRemap(files: [:], folders: ["/r/Finanzen": "/r/Geld"])
        let moved = [folder].remapped(remap)
        #expect(moved?.first?.path == "/r/Geld/Steuer")
        #expect(moved?.first?.folder == folder.folder)
    }
}
