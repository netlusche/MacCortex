import Foundation
import Testing
@testable import MacCortex

@Suite("Große Vorschau")
@MainActor
struct LargePreviewTests {
    private func targets(_ count: Int) -> [PreviewTarget] {
        (0..<count).map { PreviewTarget(path: "/doc\($0).pdf", location: nil, passageText: "", terms: []) }
    }

    @Test func movesWithinBoundsAndReportsSelection() {
        let preview = LargePreviewController()
        var reported: [Int] = []
        preview.present(targets(3), at: 1, from: .search) { reported.append($0) }
        #expect(preview.isPresented)
        #expect(preview.current?.path == "/doc1.pdf")
        #expect(preview.canMoveBack && preview.canMoveForward)

        preview.move(by: 1)
        #expect(preview.current?.path == "/doc2.pdf")
        #expect(!preview.canMoveForward)
        preview.move(by: 1) // am Ende: nichts passiert
        #expect(preview.index == 2)
        preview.move(by: -2)
        #expect(preview.index == 0)
        #expect(reported == [2, 0])

        preview.close()
        #expect(!preview.isPresented)
        #expect(preview.current == nil)
    }

    @Test func ignoresInvalidStartAndHidesCollectionButtonInCollections() {
        let preview = LargePreviewController()
        preview.present(targets(2), at: 5, from: .search) { _ in }
        #expect(!preview.isPresented)
        preview.present(targets(2), at: 0, from: .collection) { _ in }
        #expect(preview.additionOrigin == nil)
        preview.present(targets(2), at: 0, from: .chat) { _ in }
        #expect(preview.additionOrigin == .chat)
    }
}
