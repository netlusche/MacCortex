import Foundation
import Testing
@testable import MacCortex

@Suite("Chat-Verlauf – Speicher")
struct ChatStoreTests {
    private func source(_ number: Int, _ path: String = "/Dokumente/Vertrag.pdf") -> ChatSource {
        ChatSource(number: number, path: path, location: "Seite \(number)", text: "Passage \(number)", score: 0.61)
    }

    private func makeStore(_ dir: TemporaryDirectory) throws -> ChatStore {
        try ChatStore(url: dir.url.appending(path: "chats.sqlite"))
    }

    @Test func savesAndLoadsTurnsWithStableIDsAndSources() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try makeStore(dir)
        let chatID = UUID()
        let question = ChatTurn(role: .user, text: "Wann endet der Vertrag?")
        let answer = ChatTurn(role: .assistant, text: "Am 31. 12. [1]", sources: [source(1), source(2)], state: .done)

        try await store.createChat(id: chatID, title: "Wann endet der Vertrag?")
        try await store.saveTurn(question, in: chatID, position: 0)
        try await store.saveTurn(answer, in: chatID, position: 1, model: "qwen3:8b")

        // Neu öffnen wie nach einem App-Neustart.
        let reopened = try makeStore(dir)
        let turns = try await reopened.turns(in: chatID)
        #expect(turns == [question, answer])
        #expect(turns[1].sources[1].text == "Passage 2")
        #expect(turns[1].sources[0].location == "Seite 1")

        // Verweise aus der gespeicherten Antwort finden ihre Nachricht wieder.
        let markdown = ChatPrompt.linkifiedMarkdown("[1]", validNumbers: [1], turnID: turns[1].id)
        let link = try #require(markdown.firstMatch(of: /\((maccortex-source:[^)]+)\)/)?.1)
        #expect(ChatPrompt.sourceLink(from: try #require(URL(string: String(link))))?.turnID == answer.id)
    }

    @Test func persistsFollowUpMark() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try makeStore(dir)
        let chatID = UUID()
        try await store.createChat(id: chatID, title: "T")
        try await store.saveTurn(ChatTurn(role: .assistant, text: "a", isFollowUp: false), in: chatID, position: 0)
        var followUp = ChatTurn(role: .assistant, text: "b", isFollowUp: true)
        try await store.saveTurn(followUp, in: chatID, position: 1)
        #expect(try await store.turns(in: chatID).map(\.isFollowUp) == [false, true])
        followUp.isFollowUp = false
        try await store.saveTurn(followUp, in: chatID, position: 1)
        #expect(try await store.turns(in: chatID).map(\.isFollowUp) == [false, false])
    }

    @Test func updatesTurnInPlaceAndKeepsOrder() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try makeStore(dir)
        let chatID = UUID()
        try await store.createChat(id: chatID, title: "T")

        var answer = ChatTurn(role: .assistant, text: "", state: .retrieving)
        try await store.saveTurn(ChatTurn(role: .user, text: "Frage"), in: chatID, position: 0)
        try await store.saveTurn(answer, in: chatID, position: 1)
        answer.text = "Teil"
        answer.state = .generating
        try await store.saveTurn(answer, in: chatID, position: 1)
        answer.text = "Fertige Antwort"
        answer.state = .done
        try await store.saveTurn(answer, in: chatID, position: 1)

        let turns = try await store.turns(in: chatID)
        #expect(turns.map(\.text) == ["Frage", "Fertige Antwort"])
        #expect(turns[1].state == .done)
    }

    @Test func persistsStatesAndTreatsRunningAnswersAsStopped() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try makeStore(dir)
        let chatID = UUID()
        try await store.createChat(id: chatID, title: "T")

        let states: [ChatTurn.State] = [.retrieving, .generating, .stopped, .done, .noSources, .failed("Ollama antwortet nicht")]
        for (position, state) in states.enumerated() {
            try await store.saveTurn(ChatTurn(role: .assistant, text: "x", state: state), in: chatID, position: position)
        }
        let loaded = try await store.turns(in: chatID).map(\.state)
        #expect(loaded == [.stopped, .stopped, .stopped, .done, .noSources, .failed("Ollama antwortet nicht")])
    }

    @Test func listsChatsByLastUseAndRenamesWithoutReordering() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try makeStore(dir)
        let older = UUID(), newer = UUID()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

        try await store.createChat(id: older, title: "Älter", now: start)
        try await store.createChat(id: newer, title: "Neuer", now: start.addingTimeInterval(60))
        #expect(try await store.chats().map(\.id) == [newer, older])

        // Weiterfragen im älteren Chat holt ihn nach oben.
        try await store.saveTurn(ChatTurn(role: .user, text: "Noch was"), in: older, position: 0, now: start.addingTimeInterval(120))
        #expect(try await store.chats().map(\.id) == [older, newer])

        try await store.rename(id: newer, title: "Umbenannt")
        let chats = try await store.chats()
        #expect(chats.map(\.id) == [older, newer])
        #expect(chats[1].title == "Umbenannt")
    }

    @Test func deletingChatRemovesItsTurns() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try makeStore(dir)
        let keep = UUID(), drop = UUID()
        try await store.createChat(id: keep, title: "Bleibt")
        try await store.createChat(id: drop, title: "Weg")
        try await store.saveTurn(ChatTurn(role: .user, text: "a"), in: keep, position: 0)
        try await store.saveTurn(ChatTurn(role: .user, text: "b"), in: drop, position: 0)

        try await store.delete(ids: [drop])

        #expect(try await store.chats().map(\.id) == [keep])
        #expect(try await store.turns(in: drop).isEmpty)
        #expect(try await store.turns(in: keep).map(\.text) == ["a"])
    }

    @Test func pinnedChatsComeFirstNewestPinOnTop() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try makeStore(dir)
        let a = UUID(), b = UUID(), c = UUID()
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        try await store.createChat(id: a, title: "A", now: start)
        try await store.createChat(id: b, title: "B", now: start.addingTimeInterval(10))
        try await store.createChat(id: c, title: "C", now: start.addingTimeInterval(20))

        try await store.setPinned(true, ids: [a], now: start.addingTimeInterval(100))
        try await store.setPinned(true, ids: [b], now: start.addingTimeInterval(200))
        #expect(try await store.chats().map(\.id) == [b, a, c])

        // Erneutes Anpinnen behält die Position; Weiterchatten verschiebt angepinnte nicht.
        try await store.setPinned(true, ids: [a, b], now: start.addingTimeInterval(300))
        try await store.saveTurn(ChatTurn(role: .user, text: "x"), in: a, position: 0, now: start.addingTimeInterval(400))
        let chats = try await store.chats()
        #expect(chats.map(\.id) == [b, a, c])
        #expect(chats[1].pinnedAt == start.addingTimeInterval(100))
        #expect(chats.sorted(by: ChatSummary.listOrder).map(\.id) == [b, a, c])

        try await store.setPinned(false, ids: [b])
        #expect(try await store.chats().map(\.id) == [a, c, b])
        #expect(try await store.chats().map(\.isPinned) == [true, false, false])
    }

    @Test func deletesSeveralChatsAtOnce() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try makeStore(dir)
        let ids = (0..<4).map { _ in UUID() }
        for (offset, id) in ids.enumerated() {
            try await store.createChat(id: id, title: "\(offset)")
            try await store.saveTurn(ChatTurn(role: .user, text: "\(offset)"), in: id, position: 0)
        }
        try await store.delete(ids: [ids[0], ids[2], ids[3]])
        #expect(try await store.chats().map(\.id) == [ids[1]])
        #expect(try await store.turns(in: ids[2]).isEmpty)
    }

    @Test func upgradesSchemaOneDatabase() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let url = dir.url.appending(path: "chats.sqlite")
        let id = UUID()
        do {
            let old = try SQLiteDatabase(path: url.path)
            try old.execute("""
                CREATE TABLE chats (id TEXT PRIMARY KEY, title TEXT NOT NULL, title_edited INTEGER NOT NULL DEFAULT 0,
                                    created_at REAL NOT NULL, updated_at REAL NOT NULL);
                INSERT INTO chats VALUES ('\(id.uuidString)', 'Alt', 0, 1, 1);
                """)
        }
        let store = try ChatStore(url: url)
        let chats = try await store.chats()
        #expect(chats.map(\.title) == ["Alt"])
        #expect(chats[0].pinnedAt == nil)
        try await store.setPinned(true, ids: [id])
        #expect(try await store.chats()[0].isPinned)
    }

    @Test func searchFindsAllTermsInTitleOrMessagesIgnoringCaseAndUmlauts() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try makeStore(dir)
        let insurance = UUID(), scrum = UUID()
        try await store.createChat(id: insurance, title: "Hausrat")
        try await store.saveTurn(ChatTurn(role: .user, text: "Wann ist die Kündigungsfrist?"), in: insurance, position: 0)
        try await store.saveTurn(ChatTurn(role: .assistant, text: "Drei Monate zum Jahresende [1]."), in: insurance, position: 1)
        try await store.createChat(id: scrum, title: "Scrum im Überblick")
        try await store.saveTurn(ChatTurn(role: .user, text: "Was macht der Product Owner?"), in: scrum, position: 0)

        #expect(try await store.chatIDs(matching: "kündigungsfrist") == [insurance])
        #expect(try await store.chatIDs(matching: "KUENDIGUNG") == []) // Umschreibung ist kein Umlaut
        #expect(try await store.chatIDs(matching: "uberblick") == [scrum]) // Akzente/Umlaute egal
        #expect(try await store.chatIDs(matching: "hausrat jahresende") == [insurance]) // Titel + Antwort
        #expect(try await store.chatIDs(matching: "hausrat owner") == [])
        #expect(try await store.chatIDs(matching: "  ") == [])
    }

    @Test func groupsChatsByDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 9)))
        func day(_ offset: Int, hour: Int = 12) throws -> Date {
            let start = calendar.startOfDay(for: now)
            return try #require(calendar.date(byAdding: DateComponents(day: offset, hour: hour), to: start))
        }
        #expect(ChatDateGroup.of(try day(0, hour: 0), now: now, calendar: calendar) == .today)
        #expect(ChatDateGroup.of(try day(-1, hour: 23), now: now, calendar: calendar) == .yesterday)
        #expect(ChatDateGroup.of(try day(-1, hour: 0), now: now, calendar: calendar) == .yesterday)
        #expect(ChatDateGroup.of(try day(-2), now: now, calendar: calendar) == .lastWeek)
        #expect(ChatDateGroup.of(try day(-7, hour: 0), now: now, calendar: calendar) == .lastWeek)
        #expect(ChatDateGroup.of(try day(-8), now: now, calendar: calendar) == .older)
        #expect(ChatDateGroup.allCases.sorted() == [.today, .yesterday, .lastWeek, .older])
    }

    @Test func titleIsFirstQuestionOnOneLineShortenedAtWordBoundary() {
        #expect(ChatStore.title(from: "  Wann endet\nmein Handyvertrag?  ") == "Wann endet mein Handyvertrag?")
        let long = "Welche Versicherungen habe ich abgeschlossen und wann sind die jeweiligen Kündigungsfristen?"
        let title = ChatStore.title(from: long)
        #expect(title == "Welche Versicherungen habe ich abgeschlossen und wann sind …")
        #expect(title.count <= 62)
    }
}
