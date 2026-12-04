import CoreServices
import Foundation

/// Meldet Änderungen in den eingelesenen Ordnern über FSEvents (Teil von macOS).
/// Die Meldungen kommen gebündelt auf einer eigenen Queue; die Auswertung übernimmt `AutoSyncPolicy`.
final class FolderWatcher: @unchecked Sendable {
    typealias Handler = @Sendable ([FolderChange]) -> Void

    private let queue = DispatchQueue(label: "MacCortex.FolderWatcher", qos: .utility)
    private var stream: FSEventStreamRef?
    private let handler: Handler

    /// - Parameter latency: So lange sammelt macOS Ereignisse, bevor es sie meldet.
    init?(paths: [String], latency: TimeInterval = 2, handler: @escaping Handler) {
        guard !paths.isEmpty else { return nil }
        self.handler = handler

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot
        )
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            Self.callback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else { return nil }

        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
            return nil
        }
    }

    deinit { stop() }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        // Eine gerade laufende Meldung abwarten – danach greift niemand mehr auf `self` zu.
        queue.sync {}
    }

    private static let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
        guard let info else { return }
        let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
        let pathList = unsafeBitCast(paths, to: NSArray.self)
        var changes: [FolderChange] = []
        changes.reserveCapacity(count)
        for index in 0..<count {
            guard let path = pathList[index] as? String else { continue }
            changes.append(FolderWatcher.change(path: path, flags: flags[index]))
        }
        watcher.handler(changes)
    }

    static func change(path: String, flags: FSEventStreamEventFlags) -> FolderChange {
        func has(_ flag: Int) -> Bool { flags & FSEventStreamEventFlags(flag) != 0 }

        let itemKind: FolderChange.ItemKind = has(kFSEventStreamEventFlagItemIsDir)
            ? .directory
            : has(kFSEventStreamEventFlagItemIsFile) ? .file : .unknown
        let contentFlags = [
            kFSEventStreamEventFlagItemCreated, kFSEventStreamEventFlagItemRemoved,
            kFSEventStreamEventFlagItemRenamed, kFSEventStreamEventFlagItemModified,
            kFSEventStreamEventFlagItemCloned
        ]
        let fullScanFlags = [
            kFSEventStreamEventFlagMustScanSubDirs, kFSEventStreamEventFlagUserDropped,
            kFSEventStreamEventFlagKernelDropped, kFSEventStreamEventFlagRootChanged
        ]
        return FolderChange(
            path: path,
            itemKind: itemKind,
            // Ohne Ereignis-Flags (ältere Meldungsart) lieber als Inhaltsänderung werten.
            isContentChange: flags == 0 || contentFlags.contains(where: has),
            needsFullScan: fullScanFlags.contains(where: has)
        )
    }
}
