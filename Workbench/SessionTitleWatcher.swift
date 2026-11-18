import Foundation

/// Watches one Claude session file for `/rename` (decision 85). When it
/// starts, it reports the file's latest `custom-title`; afterwards it reads
/// only the bytes appended since, and reports each new `custom-title` line.
/// Until Claude writes the file, it watches the nearest folder above it that
/// exists, and starts on the file when it appears. A file-system watch, no
/// polling. Calls `onTitle` on its own queue.
final class SessionTitleWatcher: @unchecked Sendable {
    private let file: URL
    private let onTitle: @Sendable (String) -> Void
    private let queue = DispatchQueue(label: "Workbench.SessionTitleWatcher")
    // Confined to `queue`.
    private var source: DispatchSourceFileSystemObject?
    private var watchingFile = false
    private var offset: UInt64 = 0
    private var partialLine = Data()

    init(file: URL, onTitle: @escaping @Sendable (String) -> Void) {
        self.file = file
        self.onTitle = onTitle
        queue.async { self.watch() }
    }

    func stop() {
        queue.async {
            self.source?.cancel()
            self.source = nil
        }
    }

    deinit { source?.cancel() }

    /// Watches the file if it exists, or else the nearest existing folder above it.
    private func watch() {
        source?.cancel()
        source = nil
        let manager = FileManager.default
        var target = file
        while !manager.fileExists(atPath: target.path), target.path != "/" {
            target = target.deletingLastPathComponent()
        }
        let descriptor = open(target.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        watchingFile = target == file
        if watchingFile {
            offset = (try? manager.attributesOfItem(atPath: file.path)[.size] as? UInt64) ?? 0
            partialLine = Data()
            if let title = ClaudeSessions.latestCustomTitle(in: file) { onTitle(title) }
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename], queue: queue)
        source.setEventHandler { [weak self] in self?.changed() }
        source.setCancelHandler { close(descriptor) }
        self.source = source
        source.resume()
        // The file may have appeared between the check and the watch.
        if !watchingFile, manager.fileExists(atPath: file.path) { watch() }
    }

    private func changed() {
        guard let source else { return }
        let events = source.data
        guard watchingFile else {
            // A folder changed: the file, or a folder on the way to it, may exist now.
            watch()
            return
        }
        if !events.isDisjoint(with: [.delete, .rename]) {
            watch()
            return
        }
        readAppended()
    }

    /// Reads the bytes after `offset` and reports each whole `custom-title` line.
    private func readAppended() {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? offset
        if size < offset {   // the file was replaced by a shorter one
            offset = 0
            partialLine = Data()
        }
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return }
        offset += UInt64(data.count)
        var buffer = partialLine + data
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if let title = ClaudeSessions.customTitle(inLine: Data(line)) { onTitle(title) }
        }
        partialLine = buffer
    }
}
