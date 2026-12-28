import Foundation
import Testing
@testable import MacCortex

@Suite("Suchfilter")
struct SearchFilterTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    // MARK: Zeitraum

    @Test func presetsCountWholeDaysFromToday() {
        let now = date(2026, 12, 5, 15)
        #expect(SearchPeriod.last7Days.range(now: now, calendar: calendar).from == date(2026, 11, 29))
        #expect(SearchPeriod.last30Days.range(now: now, calendar: calendar).from == date(2026, 11, 6))
        #expect(SearchPeriod.last12Months.range(now: now, calendar: calendar).from == date(2025, 12, 5))
        #expect(SearchPeriod.last7Days.range(now: now, calendar: calendar).to == nil)
    }

    @Test func yearsStartAtNewYear() {
        let now = date(2026, 1, 1, 0)
        let thisYear = SearchPeriod.thisYear.range(now: now, calendar: calendar)
        #expect(thisYear.from == date(2026, 1, 1))
        #expect(thisYear.to == nil)
        let lastYear = SearchPeriod.lastYear.range(now: now, calendar: calendar)
        #expect(lastYear.from == date(2025, 1, 1))
        #expect(lastYear.to == date(2026, 1, 1))
    }

    @Test func customRangeIncludesBothDaysInAnyOrder() {
        let range = SearchPeriod.custom(from: date(2024, 3, 12, 18), to: date(2024, 3, 10, 9)).range(calendar: calendar)
        #expect(range.from == date(2024, 3, 10))
        #expect(range.to == date(2024, 3, 13))
    }

    // MARK: Typ und Abgleich

    @Test func groupsFileTypes() {
        #expect(SearchKindGroup(path: "/a/Rechnung.PDF") == .pdf)
        #expect(SearchKindGroup(path: "/a/Brief.pages") == .documents)
        #expect(SearchKindGroup(path: "/a/notiz.md") == .notes)
        #expect(SearchKindGroup(path: "/a/Vortrag.key") == .presentations)
        #expect(SearchKindGroup(path: "/a/Budget.numbers") == .spreadsheets)
        #expect(SearchKindGroup(path: "/a/foto.png") == .images)
        #expect(SearchKindGroup(path: "/a/archiv.zip") == nil)
        // Jeder unterstützte Typ gehört zu genau einer Gruppe.
        for kind in DocumentKind.allCases {
            #expect(SearchKindGroup.allCases.filter { $0.kinds.contains(kind) }.count == 1)
            for ext in kind.fileExtensions { #expect(DocumentKind(fileExtension: ext) == kind) }
        }
    }

    @Test func resolvedFilterMatchesFiles() {
        let now = date(2026, 12, 5, 12)
        let filter = SearchFilter(kind: .pdf, folders: ["/Users/t/Finanzen/"], period: .thisYear).resolved(now: now, calendar: calendar)
        let inYear = date(2026, 6, 1).timeIntervalSince1970
        #expect(filter.matches(path: "/Users/t/Finanzen/Steuer/bescheid.PDF", mtime: inYear))
        #expect(!filter.matches(path: "/Users/t/Finanzen/notiz.md", mtime: inYear))
        #expect(!filter.matches(path: "/Users/t/FinanzenAlt/bescheid.pdf", mtime: inYear))
        #expect(!filter.matches(path: "/Users/t/Finanzen/bescheid.pdf", mtime: date(2025, 12, 31, 23).timeIntervalSince1970))
        #expect(SearchFilter().resolved().isEmpty)
        #expect(SearchFilter().isEmpty)
    }

    // MARK: Index

    private func makeStore(_ dir: TemporaryDirectory) async throws -> IndexStore {
        let store = try IndexStore(url: dir.url.appending(path: "index.sqlite"))
        try await store.prepareKeywordIndex()
        func save(_ path: String, mtime: Double, _ text: String) async throws {
            try await store.save(
                FileRecord(path: path, size: 1, mtime: mtime, hash: path, status: .indexed, error: nil, chunkCount: 0, indexedAt: 0),
                chunks: [StoredChunk(ordinal: 0, location: nil, text: text, embedding: [1, 0])]
            )
        }
        try await save("/r/Finanzen/rechnung-alt.pdf", mtime: 100, "Rechnung Handwerker Rechnung Rechnung")
        try await save("/r/Finanzen/Rechnung-neu.PDF", mtime: 500, "Rechnung Dachdecker")
        try await save("/r/Notizen/rechnung.md", mtime: 500, "Rechnung notiert")
        return store
    }

    @Test func storeFiltersByFolderTypeAndDate() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try await makeStore(dir)

        let pdf = ResolvedSearchFilter(extensions: ["pdf"])
        #expect(try await store.chunkIDs(matching: pdf).count == 2)  // auch „.PDF“
        #expect(try await store.chunkIDs(matching: ResolvedSearchFilter(folders: ["/r/Notizen"])).count == 1)
        #expect(try await store.chunkIDs(matching: ResolvedSearchFilter(from: 200)).count == 2)
        #expect(try await store.chunkIDs(matching: ResolvedSearchFilter(extensions: ["pdf"], from: 200, to: 600)).count == 1)
        #expect(try await store.chunkIDs(matching: .none).isEmpty)

        // Das Limit greift erst nach dem Filter: der beste Treffer insgesamt (alte Rechnung) zählt nicht mit.
        let recent = ResolvedSearchFilter(extensions: ["pdf"], from: 200)
        let found = try await store.keywordSearch(#""rechnung"*"#, limit: 1, filter: recent)
        let details = try await store.chunkDetails(ids: found)
        #expect(details.values.map(\.path) == ["/r/Finanzen/Rechnung-neu.PDF"])
        // Bereich (Ordner) UND Filter.
        #expect(try await store.keywordSearch(#""rechnung"*"#, limit: 10, folders: ["/r/Notizen"], filter: pdf).isEmpty)
    }

    @Test func storeCountsKindsAndDates() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let store = try await makeStore(dir)
        #expect(try await store.fileCountsByKindGroup() == [.pdf: 2, .notes: 1])
        #expect(try await store.modificationDates(paths: ["/r/Notizen/rechnung.md", "/x"]) == ["/r/Notizen/rechnung.md": 500])
    }
}
