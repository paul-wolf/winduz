import CoreServices
import Foundation

/// Watches the home folder with FSEvents and records files that look saved
/// (see `SaveFilter`) to `SaveLog`. macOS has no "file saved" event, so this
/// infers one from file-level create/modify/rename events.
public final class SaveWatcher {
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "winduz.savewatcher")
    private let filter: SaveFilter
    private let log: SaveLog
    private var lastRecorded: [String: Date] = [:]

    public init(filter: SaveFilter = SaveFilter(), log: SaveLog = .shared) {
        self.filter = filter
        self.log = log
    }

    public func start() {
        guard stream == nil else { return }
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<SaveWatcher>.fromOpaque(info).takeUnretainedValue()
            let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            watcher.handle(paths: paths, flags: Array(UnsafeBufferPointer(start: flags, count: count)))
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
        )
        guard let s = FSEventStreamCreate(
            nil, callback, &context,
            [filter.home] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            1.0, flags
        ) else {
            NSLog("winduz: could not create FSEvents stream for \(filter.home)")
            return
        }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    public func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    deinit { stop() }

    private static let wanted = FSEventStreamEventFlags(
        kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagItemRenamed
    )

    private func handle(paths: [String], flags: [FSEventStreamEventFlags]) {
        let now = Date()
        for (path, flag) in zip(paths, flags) {
            // Flags accumulate over the latency window, so a delete-then-rewrite
            // carries Removed too; `savedPath` checks the file exists instead.
            guard flag & Self.wanted != 0,
                  let saved = filter.savedPath(for: path) else { continue }
            // An app writes a file in several bursts; one entry per save is enough.
            if let last = lastRecorded[saved], now.timeIntervalSince(last) < 10 { continue }
            lastRecorded[saved] = now
            log.append(path: saved, at: now)
        }
        if lastRecorded.count > 500 {
            lastRecorded = lastRecorded.filter { now.timeIntervalSince($0.value) < 10 }
        }
    }
}
