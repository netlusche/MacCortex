import Foundation
import Observation

/// Große Vorschau über dem Fenster: welche Einträge, welcher gerade gezeigt wird und woher sie geöffnet wurde.
/// Die Liste dahinter (Suche, Chat, Mappe) gibt beim Öffnen ihre Einträge mit und folgt beim Blättern.
@MainActor
@Observable
final class LargePreviewController {
    enum Origin: Equatable {
        case search, chat, collection
    }

    private(set) var targets: [PreviewTarget] = []
    private(set) var index = 0
    private(set) var origin: Origin = .search
    @ObservationIgnored private var onMove: ((Int) -> Void)?

    var isPresented: Bool { !targets.isEmpty }

    var current: PreviewTarget? {
        targets.indices.contains(index) ? targets[index] : nil
    }

    var canMoveBack: Bool { index > 0 }
    var canMoveForward: Bool { index + 1 < targets.count }

    /// „Zu einer Mappe hinzufügen“ nur aus Suche und Chat – in einer Mappe liegt das Dokument schon.
    var additionOrigin: CollectionsController.AdditionOrigin? {
        switch origin {
        case .search: .search
        case .chat: .chat
        case .collection: nil
        }
    }

    /// `onMove` meldet den neuen Eintrag beim Blättern, damit die Auswahl dahinter mitwandert.
    func present(_ targets: [PreviewTarget], at index: Int, from origin: Origin, onMove: @escaping (Int) -> Void) {
        guard targets.indices.contains(index) else { return }
        self.targets = targets
        self.index = index
        self.origin = origin
        self.onMove = onMove
    }

    func move(by offset: Int) {
        let next = index + offset
        guard targets.indices.contains(next) else { return }
        index = next
        onMove?(next)
    }

    func close() {
        targets = []
        index = 0
        onMove = nil
    }
}
