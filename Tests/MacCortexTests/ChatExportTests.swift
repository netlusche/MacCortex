import Foundation
import Testing
@testable import MacCortex

@Suite("Chat – Export")
struct ChatExportTests {
    @Test func convertsTypicalModelMarkdown() {
        let markdown = """
            ## Überblick
            Kanban ist **ein Flusssystem** mit *WIP-Limits* [1][O2].

            * Erster Punkt [2]
            * Zweiter Punkt
              * Unterpunkt
            1. Schritt eins
            2. Schritt zwei

            | Methode | Takt |
            |---|---|
            | Scrum | Sprints |

            > Zitat
            Code: `a < b`
            """
        let html = MarkdownHTML.convert(markdown) { reference in reference == "1" ? "#s0-1" : nil }
        #expect(html.contains("<h3>Überblick</h3>"))
        #expect(html.contains("<strong>ein Flusssystem</strong>"))
        #expect(html.contains("<em>WIP-Limits</em>"))
        #expect(html.contains("<a class=\"cite\" href=\"#s0-1\">[1]</a>[O2]"))
        #expect(html.contains("<ul>\n<li>Erster Punkt [2]"))
        #expect(html.contains("<li>Zweiter Punkt\n<ul>\n<li>Unterpunkt\n</li></ul>"))
        #expect(html.contains("<ol>\n<li>Schritt eins\n</li>\n<li>Schritt zwei"))
        #expect(html.contains("<th>Methode</th><th>Takt</th>"))
        #expect(html.contains("<td>Scrum</td><td>Sprints</td>"))
        #expect(html.contains("<blockquote>Zitat</blockquote>"))
        #expect(html.contains("<code>a &lt; b</code>"))
        // Keine offenen Listen am Ende, nichts ungeschützt.
        #expect(html.components(separatedBy: "<ul>").count == html.components(separatedBy: "</ul>").count)
        #expect(!MarkdownHTML.convert("<script>alert(1)</script>").contains("<script>"))
    }

    private func source(_ number: Int, _ path: String, folder: Bool = false) -> ChatSource {
        ChatSource(number: number, path: path, location: folder ? nil : "Seite \(number)", text: "x", score: 0.5,
                   folder: folder ? ChatFolderInfo(matchCount: 1, fileCount: 2, examples: [], subfolders: [],
                                                   categories: [], nameMatches: true) : nil)
    }

    @Test func buildsDocumentWithCitedSourcesStatusAndScopeChanges() {
        let roots = IndexRoots([IndexRoots.Root(path: "/Users/x/Documents", name: "Documents")])
        let turns = [
            ChatTurn(role: .user, text: "Was ist Kanban?"),
            ChatTurn(role: .assistant, text: "Ein Flusssystem [2]. Ordner: [O1].",
                     sources: [source(1, "/Users/x/Documents/Agil/a.pdf"), source(2, "/Users/x/Documents/Agil/b.md"),
                               source(1, "/Users/x/Documents/Agil", folder: true)]),
            ChatTurn(role: .user, text: "Und Scrum?", scope: .folders(["/Users/x/Documents/Agil"])),
            ChatTurn(role: .assistant, text: "Teilweise …", state: .stopped),
            ChatTurn(role: .user, text: "Noch eine Frage", scope: .folders(["/Users/x/Documents/Agil"])),
        ]
        let document = ChatExportDocument.make(title: "Kanban", createdAt: .now, turns: turns, roots: roots)
        #expect(document.exchanges.count == 3)
        let first = document.exchanges[0]
        #expect(first.scopeLine == nil)
        #expect(first.sources.map(\.reference) == ["2", "O1"]) // nur zitierte, Dateien vor Ordnern
        #expect(first.sources[0].name == "b.md")
        #expect(first.sources[0].folder == "Documents/Agil")
        #expect(document.exchanges[1].scopeLine != nil)
        #expect(document.exchanges[1].status == .stopped)
        #expect(document.exchanges[2].scopeLine == nil) // gleicher Bereich
        #expect(document.exchanges[2].status == .failed) // keine Antwort

        let markdown = ChatExportRenderer.markdown(document)
        #expect(markdown.hasPrefix("# Kanban\n"))
        #expect(markdown.contains("## Was ist Kanban?"))
        #expect(markdown.contains("- \\[2\\] b.md · "))
        #expect(!markdown.contains("/Users/x")) // keine vollständigen Pfade

        let html = ChatExportRenderer.html(document)
        #expect(html.contains("<a class=\"cite\" href=\"#s0-2\">[2]</a>"))
        #expect(html.contains("id=\"s0-2\""))
        #expect(!html.contains("/Users/x"))
        #expect(ChatExportRenderer.suggestedFileName(document, format: .pdf) == "Kanban.pdf")
    }

    /// Nur lokal: echten Chat als PDF drucken (MACCORTEX_EXPORT_CHATS=<Kopie der chats.sqlite>,
    /// MACCORTEX_EXPORT_PDF=<Ausgabe.pdf>, optional MACCORTEX_EXPORT_TITLE=<Chat-Titel>).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MACCORTEX_EXPORT_PDF"] != nil))
    @MainActor
    func rendersRealChatAsPDF() async throws {
        let environment = ProcessInfo.processInfo.environment
        let store = try ChatStore(url: URL(fileURLWithPath: environment["MACCORTEX_EXPORT_CHATS"]!))
        let title = environment["MACCORTEX_EXPORT_TITLE"] ?? ""
        let chat = try #require(try await store.chats().first { title.isEmpty || $0.title.hasPrefix(title) })
        let document = ChatExportDocument.make(title: chat.title, createdAt: chat.createdAt,
                                               turns: try await store.turns(in: chat.id), roots: IndexRoots([]))
        try await OverviewPDFRenderer.render(html: ChatExportRenderer.html(document), to: URL(fileURLWithPath: environment["MACCORTEX_EXPORT_PDF"]!))
    }
}
