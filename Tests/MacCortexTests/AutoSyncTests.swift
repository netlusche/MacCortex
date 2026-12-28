import CoreServices
import Foundation
import Testing
@testable import MacCortex

@Suite("Automatischer Abgleich")
struct AutoSyncTests {
    private let roots = ["/Users/test/Documents", "/Users/test/Library/Mobile Documents/com~apple~CloudDocs"]
    private let excluded: Set<String> = ["node_modules", "DerivedData"]

    private func relevant(_ change: FolderChange) -> Bool {
        AutoSyncPolicy.isRelevant(change, roots: roots, excludedFolderNames: excluded)
    }

    // MARK: Welche Änderungen zählen

    @Test func supportedDocumentsCount() {
        #expect(relevant(FolderChange(path: "/Users/test/Documents/Verträge/Haftpflicht.pdf", itemKind: .file)))
        #expect(relevant(FolderChange(path: "/Users/test/Documents/Notizen.MD", itemKind: .file)))
        #expect(relevant(FolderChange(path: "/Users/test/Library/Mobile Documents/com~apple~CloudDocs/Plan.docx", itemKind: .file)))
    }

    @Test func otherFilesCountBecauseTheyAreFoundByName() {
        #expect(relevant(FolderChange(path: "/Users/test/Documents/Foto.jpg", itemKind: .file)))
        #expect(relevant(FolderChange(path: "/Users/test/Documents/bild.png", itemKind: .unknown)))
        // Technische Dateien und Inhalte von Paketen nicht.
        #expect(!relevant(FolderChange(path: "/Users/test/Documents/Web/fonts/Inter.woff2", itemKind: .file)))
        #expect(!relevant(FolderChange(path: "/Users/test/Documents/Fotos.photoslibrary/originals/A/IMG_1.jpg", itemKind: .file)))
    }

    @Test func hiddenAndJunkFilesDoNotCount() {
        #expect(!relevant(FolderChange(path: "/Users/test/Documents/.DS_Store", itemKind: .file)))
        #expect(!relevant(FolderChange(path: "/Users/test/Documents/.git/Notiz.md", itemKind: .file)))
        #expect(!relevant(FolderChange(path: "/Users/test/Documents/~$Vertrag.docx", itemKind: .file)))
        #expect(!relevant(FolderChange(path: "/Users/test/Documents/._Vertrag.pdf", itemKind: .file)))
    }

    @Test func excludedFoldersDoNotCountRegardlessOfCase() {
        #expect(!relevant(FolderChange(path: "/Users/test/Documents/App/node_modules/readme.md", itemKind: .file)))
        #expect(!relevant(FolderChange(path: "/Users/test/Documents/App/deriveddata/Build", itemKind: .directory)))
    }

    @Test func foldersCountBecauseTheyMayContainDocuments() {
        // Umbenannter oder gelöschter Ordner: einzelne Dateien meldet macOS dann nicht.
        #expect(relevant(FolderChange(path: "/Users/test/Documents/4 - Themen", itemKind: .directory)))
        #expect(relevant(FolderChange(path: "/Users/test/Documents/Ohne Endung", itemKind: .unknown)))
    }

    @Test func changesInsideIWorkPackagesCount() {
        #expect(relevant(FolderChange(path: "/Users/test/Documents/Bericht.pages/Index.zip", itemKind: .file)))
        #expect(!relevant(FolderChange(path: "/Users/test/Documents/Fotos.photoslibrary/database.db", itemKind: .file)))
    }

    @Test func metadataOnlyChangesDoNotCount() {
        #expect(!relevant(FolderChange(path: "/Users/test/Documents/Vertrag.pdf", itemKind: .file, isContentChange: false)))
    }

    @Test func pathsOutsideTheRootsDoNotCount() {
        #expect(!relevant(FolderChange(path: "/Users/test/Downloads/Vertrag.pdf", itemKind: .file)))
        // Nur gleicher Anfang, aber anderer Ordner.
        #expect(!relevant(FolderChange(path: "/Users/test/Documents-alt/Vertrag.pdf", itemKind: .file)))
    }

    @Test func droppedEventsAlwaysCount() {
        #expect(relevant(FolderChange(path: "/", needsFullScan: true)))
    }

    // MARK: FSEvents-Flags

    @Test func translatesEventFlags() {
        let created = FolderWatcher.change(
            path: "/a/b.pdf",
            flags: FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemIsFile)
        )
        #expect(created == FolderChange(path: "/a/b.pdf", itemKind: .file, isContentChange: true, needsFullScan: false))

        let tagged = FolderWatcher.change(
            path: "/a/b.pdf",
            flags: FSEventStreamEventFlags(kFSEventStreamEventFlagItemXattrMod | kFSEventStreamEventFlagItemIsFile)
        )
        #expect(!tagged.isContentChange)

        let renamedFolder = FolderWatcher.change(
            path: "/a/Ordner",
            flags: FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemIsDir)
        )
        #expect(renamedFolder.itemKind == .directory && renamedFolder.isContentChange)

        let dropped = FolderWatcher.change(path: "/a", flags: FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs))
        #expect(dropped.needsFullScan)
    }

    @Test func watcherReportsNewFile() async throws {
        let dir = try TemporaryDirectory()
        defer { dir.remove() }
        let root = dir.url.resolvingSymlinksInPath().path
        let received = ChangeCollector()
        let watcher = try #require(FolderWatcher(paths: [root], latency: 0.2) { changes in
            Task { await received.add(changes) }
        })
        defer { watcher.stop() }

        try await Task.sleep(for: .milliseconds(500))
        try "Hallo".write(toFile: root + "/Neu.md", atomically: false, encoding: .utf8)

        var found = false
        for _ in 0..<50 where !found {
            try await Task.sleep(for: .milliseconds(200))
            found = await received.changes.contains { $0.path.hasSuffix("/Neu.md") && $0.isContentChange }
        }
        #expect(found)
    }

    // MARK: Wartezeit

    @Test func waitsForQuietPeriodButNotForever() {
        let start = Date(timeIntervalSince1970: 1_000)
        // Einzelne Änderung: 30 s danach.
        #expect(AutoSyncPolicy.deadline(firstChange: start, lastChange: start) == start.addingTimeInterval(30))
        // Weitere Änderung nach 60 s: wieder 30 s Ruhe abwarten.
        #expect(AutoSyncPolicy.deadline(firstChange: start, lastChange: start.addingTimeInterval(60)) == start.addingTimeInterval(90))
        // Dauerfeuer: spätestens 5 min nach der ersten Änderung.
        #expect(AutoSyncPolicy.deadline(firstChange: start, lastChange: start.addingTimeInterval(290)) == start.addingTimeInterval(300))
    }

    // MARK: Restzeit

    @Test func estimatesRemainingTimeOnlyAfterEnoughProgress() {
        let start = Date(timeIntervalSince1970: 0)
        let estimate = SyncTimeEstimate(startedAt: start, startProcessed: 0)
        // Zu früh: zu wenige Dateien oder zu wenig Zeit.
        #expect(estimate.remaining(processed: 3, total: 400, now: start.addingTimeInterval(60)) == nil)
        #expect(estimate.remaining(processed: 10, total: 400, now: start.addingTimeInterval(10)) == nil)
        // 10 Dateien in 40 s → 4 s je Datei, 390 übrig.
        #expect(estimate.remaining(processed: 10, total: 400, now: start.addingTimeInterval(40)) == 1_560)
        // Nach dem Fortsetzen wird ab dem neuen Stand gemessen.
        let resumed = SyncTimeEstimate(startedAt: start, startProcessed: 100)
        #expect(resumed.remaining(processed: 110, total: 200, now: start.addingTimeInterval(20)) == 180)
        #expect(estimate.remaining(processed: 400, total: 400, now: start.addingTimeInterval(500)) == nil)
    }

    @Test func remainingTimeTextRoundsToMinutes() {
        #expect(SyncTimeEstimate.text(for: 20) == "less than a minute left")
        #expect(SyncTimeEstimate.text(for: 6_600).hasPrefix("about "))
        #expect(SyncTimeEstimate.text(for: 6_600).contains("50"))
    }

    // MARK: Einstellung

    @Test @MainActor func autoSyncIsOnByDefaultAndPersists() throws {
        let testDefaults = TestDefaults("AutoSync")
        defer { testDefaults.remove() }
        let defaults = testDefaults.defaults

        let settings = AppSettings(defaults: defaults)
        #expect(settings.autoSync)
        settings.autoSync = false
        #expect(AppSettings(defaults: defaults).autoSync == false)
    }
}

private actor ChangeCollector {
    var changes: [FolderChange] = []
    func add(_ new: [FolderChange]) { changes += new }
}
