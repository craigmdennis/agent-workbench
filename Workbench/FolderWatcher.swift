import CoreServices
import Foundation

/// Reports changes to the files in one folder through an FSEvents stream with
/// file-level events. Watching the folder catches an editor that saves by renaming
/// a new file over the old one, which a watch on the old file misses. Calls
/// `onChange` on its own queue with the changed paths, each `canonical`. Changes in
/// subfolders are not reported.
final class FolderWatcher: @unchecked Sendable {
    /// The stream's reference to the watcher. The stream retains the box, so a callback
    /// still running after `stop` finds a nil watcher and never a freed one.
    private final class Box {
        weak var watcher: FolderWatcher?
        init(_ watcher: FolderWatcher) { self.watcher = watcher }
    }

    private let folder: String
    private let onChange: @Sendable (Set<String>) -> Void
    private let queue = DispatchQueue(label: "Workbench.FolderWatcher")
    private let lock = NSLock()
    // Guarded by `lock`.
    private var stream: FSEventStreamRef?

    init(folder: URL, onChange: @escaping @Sendable (Set<String>) -> Void) {
        self.onChange = onChange
        self.folder = folder.resolvingSymlinksInPath().path
        let box = Unmanaged.passRetained(Box(self))
        defer { box.release() }
        var context = FSEventStreamContext(
            version: 0,
            info: box.toOpaque(),
            retain: { info in
                guard let info else { return nil }
                return UnsafeRawPointer(Unmanaged<Box>.fromOpaque(info).retain().toOpaque())
            },
            release: { info in
                guard let info else { return }
                Unmanaged<Box>.fromOpaque(info).release()
            },
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info, let watcher = Unmanaged<Box>.fromOpaque(info).takeUnretainedValue().watcher
            else { return }
            let changed = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
            watcher.report(Set(changed.map(FolderWatcher.canonical)))
        }
        let flags =
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagNoDefer
        guard
            let stream = FSEventStreamCreate(
                nil,
                callback,
                &context,
                [folder.path] as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.2,
                FSEventStreamCreateFlags(flags)
            )
        else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        lock.lock()
        self.stream = stream
        FSEventStreamStart(stream)
        lock.unlock()
    }

    /// Ends the stream. No report follows.
    func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit { stop() }

    private func report(_ paths: Set<String>) {
        let inFolder = paths.filter { ($0 as NSString).deletingLastPathComponent == folder }
        lock.lock()
        let running = stream != nil
        lock.unlock()
        if running, !inFolder.isEmpty { onChange(inFolder) }
    }

    /// The path with its folder's symlinks resolved. A deleted file's path still
    /// resolves, since its folder exists.
    static func canonical(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        return url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent)
            .path
    }
}
