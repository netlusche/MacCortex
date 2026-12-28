import Foundation
import Testing
@testable import MacCortex

/// Embedder ohne Ollama – hier nicht gebraucht, nur für den Aufbau von `ChatService`.
private struct UnusedEmbedder: TextEmbedder {
    let modelName = "fake-embed"
    func embed(_ texts: [String]) async throws -> [[Float]] { texts.map { _ in [1, 0, 0, 0] } }
}

@Suite("Chat: Dateien nur über den Namen")
struct ChatNameSourceTests {
    @Test func chatQuestionsDropFillerWords() {
        #expect(FileNameMatch.chatQueryWords("Ich suche etwas zu PSM II - ein Cheat Sheet in meinen Dokumenten")
            == ["psm", "ii", "cheat", "sheet"])
        #expect(FileNameMatch.chatQueryWords("Wo liegt überall das PSM II Cheat Sheet?") == ["psm", "ii", "cheat", "sheet"])
    }

    private func chatScore(_ question: String, _ fileName: String) -> FileNameMatch.Score? {
        FileNameMatch.score(query: FileNameMatch.chatQueryWords(question), fileName: fileName, requiringHalf: false)
    }

    @Test func clearNamesMatchGeneralQuestionsDoNot() throws {
        let psm = try #require(chatScore("Ich suche etwas zu PSM II - ein Cheat Sheet in meinen Dokumenten",
                                         "PSM II Cheat Sheet - 2017er Guide.png"))
        #expect(FileNameMatch.isChatMatch(psm))
        let book = try #require(chatScore("Habe ich das Buch Die drei Fragezeichen und der schwarze Skorpion?",
                                          "[kinder] Sonnleitner, Marco - Die drei Fragezeichen 117 - Der schwarze Skorpion.epub"))
        #expect(FileNameMatch.isChatMatch(book))
        // Nur ein Wort passt: keine Namensquelle.
        let lease = chatScore("Was steht in meinem Mietvertrag zur Kündigung?", "Mietvertrag_komplett_pwbi.zip")
        #expect(lease.map(FileNameMatch.isChatMatch) != true)
    }

    @Test func unreadFilesWithClearNamesBecomeSourcesLocalCopyFirst() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        let home = NSHomeDirectory()
        let local = home + "/Documents/Scrum/PSM II Cheat Sheet - 2017er Guide.png"
        let cloud = home + "/Library/CloudStorage/G/My Drive/PSM II Cheat Sheet - 2017er Guide.png"
        try await store.saveNameOnly([
            NamedFile(path: cloud, size: 10, mtime: 1), NamedFile(path: local, size: 10, mtime: 1),
            NamedFile(path: home + "/Documents/Urlaub/IMG_0001.jpg", size: 10, mtime: 1)
        ], indexedAt: 0)
        // Ein gelesenes Dokument mit passendem Namen findet der Chat ohnehin über seinen Inhalt.
        try await store.save(FileRecord(
            path: home + "/Documents/PSM II Cheat Sheet Notizen.md", size: 1, mtime: 1, hash: "h", status: .indexed,
            chunkCount: 1, indexedAt: 0
        ), chunks: [])
        try await store.save(FileRecord(
            path: home + "/Library/Mobile Documents/x/PSM II Cheat Sheet Druck.pdf", size: 1, mtime: 1, hash: nil,
            status: .cloudOnly, chunkCount: 0, indexedAt: 0
        ), chunks: [])

        let chat = ChatService(store: store, embedder: UnusedEmbedder(), ollama: OllamaService())
        let question = "Ich suche etwas zu PSM II - ein Cheat Sheet in meinen Dokumenten"
        let sources = try await chat.nameSources(question: question, excluding: [])
        // Der Name, den die Frage stärker abdeckt, zuerst; das Bild einmal, mit der lokalen Kopie vorne.
        let druck = home + "/Library/Mobile Documents/x/PSM II Cheat Sheet Druck.pdf"
        #expect(sources.map(\.path) == [druck, local])
        #expect(sources[1].otherLocations == [cloud])
        #expect(sources[1].unsearchedContent == .nameOnly)
        #expect(sources[1].text.contains("Bild ohne erkannten Text"))
        #expect(sources[0].unsearchedContent == .cloudOnly)
        #expect(sources[0].text.contains("nur in der Cloud"))

        // Steht eine Kopie schon unter den Quellen, kommt sie nicht noch einmal.
        let existing = ChatSource(number: 1, path: cloud, location: nil, text: "…", score: 0.6)
        #expect(try await chat.nameSources(question: question, excluding: [existing]).map(\.path) == [druck])
        // Allgemeine Frage: nichts.
        #expect(try await chat.nameSources(question: "Was weißt du über Scrum?", excluding: []).isEmpty)
    }

    @Test func halfMatchingNamesStayOut() throws {
        // Nur „Cheat Sheet“ von vier Inhaltswörtern: kein klarer Treffer.
        let scrum = try #require(chatScore("Ich suche etwas zu PSM II - ein Cheat Sheet in meinen Dokumenten", "Scrum Cheat Sheet.gdoc"))
        #expect(!FileNameMatch.isChatMatch(scrum))
    }

    @Test func aNameOnlyCopyOfAReadSourceBecomesAnotherLocation() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        let home = NSHomeDirectory()
        let cloud = home + "/Library/Mobile Documents/x/Vermoegensbildung-2019-01.pdf"
        try await store.save(
            FileRecord(path: cloud, size: 1, mtime: 1, hash: nil, status: .cloudOnly, chunkCount: 0, indexedAt: 0), chunks: []
        )
        let chat = ChatService(store: store, embedder: UnusedEmbedder(), ollama: OllamaService())
        let read = ChatSource(number: 1, path: home + "/Documents/Finanzen/Vermoegensbildung-2019-01.pdf",
                              location: "Seite 1", text: "PK-FRMA-Chance", score: 0.6)
        let result = try await chat.nameSources(question: "Wo ist meine Vermögensbildung 2019?", existing: [read])
        #expect(result.new.isEmpty)
        #expect(result.existing.first?.otherLocations == [cloud])
    }

    @Test func modelSeesNameOnlyNoteAndCopies() {
        let roots = IndexRoots([.init(path: "/Users/t/Documents", name: "Documents")])
        let source = ChatSource(
            number: 1, path: "/Users/t/Documents/Scrum/Sheet.png", location: nil,
            text: ChatPrompt.nameOnlyNote(for: .nameOnly, path: "/Users/t/Documents/Scrum/Sheet.png"), score: 0,
            otherLocations: ["/Users/t/Documents/A/Sheet.png", "/Users/t/Documents/B/Sheet.png",
                             "/Users/t/Documents/C/Sheet.png", "/Users/t/Documents/D/Sheet.png"],
            unsearchedContent: .nameOnly
        )
        let message = ChatPrompt.contextMessage(question: "Wo?", sources: [source], roots: roots)
        #expect(message.contains("Nur der Dateiname ist bekannt"))
        #expect(message.contains("Auch gespeichert in: "))
        #expect(message.contains(" und 1 weitere"))
        #expect(ChatPrompt.nameOnlyNote(for: .nameOnly, path: "/x/a.EPUB").contains("Format .epub"))

        let prompt = ChatPrompt.systemPrompt()
        #expect(prompt.contains("Nur der Dateiname ist bekannt"))
        #expect(prompt.contains("Auch gespeichert in"))
        #expect(prompt.contains("vermute keine Gründe"))
    }

    @Test func storedChatsKeepTheStatusAndOlderOnesStillLoad() throws {
        let source = ChatSource(number: 1, path: "/a.png", location: nil, text: "…", score: 0, unsearchedContent: .cloudOnly)
        let decoded = try JSONDecoder().decode(ChatSource.self, from: JSONEncoder().encode(source))
        #expect(decoded.unsearchedContent == .cloudOnly)
        let old = #"{"number":1,"path":"/a.pdf","location":null,"text":"T","score":0.5}"#
        #expect(try JSONDecoder().decode(ChatSource.self, from: Data(old.utf8)).unsearchedContent == nil)
        // Neu durchnummeriert bleibt der Vermerk erhalten.
        #expect(ChatPrompt.renumbered([source]).first?.unsearchedContent == .cloudOnly)
    }
}
