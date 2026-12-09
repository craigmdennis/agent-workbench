import Foundation

/// Watches a tab's Claude session folder for `/rename` (decisions 85, 88).
///
/// It follows one session file: the tab's own session, or, when `adoptSince`
/// is set, the newest session started in the folder since then, such as a
/// `claude` the user typed by hand or the new session after `/clear`. Of
/// those, the file written last wins. When it starts following a file it
/// reports the file's latest `custom-title`; afterwards it reads only the
/// bytes appended since, and reports each new `custom-title` line. Until the
/// folder exists it watches the nearest folder above it. A file-system watch,
/// no polling. It also reports the user's prompts: the first few in the file
/// it starts following, then each new one. Calls `onSession`, `onPrompt` and
/// `onTitle` on its own queue.
final class SessionTitleWatcher: @unchecked Sendable {
    let directory: URL
    private let adoptSince: Date?
    private let onSession: @Sendable (String) -> Void
    private let onPrompt: @Sendable (String) -> Void
    private let onTitle: @Sendable (String) -> Void
    private let queue = DispatchQueue(label: "Workbench.SessionTitleWatcher")
    // Confined to `queue`.
    private var preferredID: String?
    private var folderSource: DispatchSourceFileSystemObject?
    private var watchedFolder: String?
    private var fileSource: DispatchSourceFileSystemObject?
    private var target: String?
    private var offset: UInt64 = 0
    private var partialLine = Data()

    init(
        directory: URL,
        preferredID: String?,
        adoptSince: Date?,
        onSession: @escaping @Sendable (String) -> Void = { _ in },
        onPrompt: @escaping @Sendable (String) -> Void = { _ in },
        onTitle: @escaping @Sendable (String) -> Void
    ) {
        self.directory = directory
        self.adoptSince = adoptSince
        self.onSession = onSession
        self.onPrompt = onPrompt
        self.onTitle = onTitle
        queue.async {
            self.preferredID = preferredID
            self.rescan()
        }
    }

    /// The tab's own session changed, as after Resume.
    func prefer(_ id: String?) {
        queue.async {
            guard id != nil, id != self.preferredID else { return }
            self.preferredID = id
            self.rescan()
        }
    }

    func stop() {
        queue.async {
            self.folderSource?.cancel()
            self.fileSource?.cancel()
            self.folderSource = nil
            self.fileSource = nil
        }
    }

    deinit {
        folderSource?.cancel()
        fileSource?.cancel()
    }

    /// How many prompts at the start of a file `follow` reports: enough to name a tab (issue 11).
    static let reportedPrompts = 3

    // MARK: - Watching

    private func rescan() {
        let manager = FileManager.default
        var folder = directory
        while !manager.fileExists(atPath: folder.path), folder.path != "/" {
            folder = folder.deletingLastPathComponent()
        }
        if watchedFolder != folder.path {
            folderSource?.cancel()
            folderSource = source(on: folder.path, events: [.write, .delete, .rename]) { [weak self] in self?.rescan() }
            watchedFolder = folder.path
            // The folder may have appeared between the check and the watch.
            if folder != directory, manager.fileExists(atPath: directory.path) {
                rescan()
                return
            }
        }
        let next = folder == directory ? chooseFile() : nil
        if next?.path != target { follow(next) }
    }

    /// The tab's session file, or a session started in the folder since
    /// `adoptSince`: of those, the one written last.
    private func chooseFile() -> URL? {
        let manager = FileManager.default
        var candidates: [URL] = []
        if let id = preferredID {
            let file = directory.appendingPathComponent("\(id).jsonl")
            if manager.fileExists(atPath: file.path) { candidates.append(file) }
        }
        if let adoptSince,
            let files = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])
        {
            candidates += files.filter { file in
                file.pathExtension == "jsonl" && UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil
                    && (date(file, .creationDateKey) ?? .distantPast) >= adoptSince
            }
        }
        return candidates.max {
            (date($0, .contentModificationDateKey) ?? .distantPast)
                < (date($1, .contentModificationDateKey) ?? .distantPast)
        }
    }

    private func date(_ file: URL, _ key: URLResourceKey) -> Date? {
        let values = try? file.resourceValues(forKeys: [key])
        return key == .creationDateKey ? values?.creationDate : values?.contentModificationDate
    }

    private func follow(_ file: URL?) {
        fileSource?.cancel()
        fileSource = nil
        target = file?.path
        guard let file else { return }
        offset = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? UInt64) ?? 0
        partialLine = Data()
        let id = file.deletingPathExtension().lastPathComponent
        if id != preferredID {
            preferredID = id
            onSession(id)
        }
        if let title = ClaudeSessions.latestCustomTitle(in: file) { onTitle(title) }
        // Claude creates the file with the first prompt already in it.
        ClaudeSessions.prompts(in: file, count: Self.reportedPrompts).forEach(onPrompt)
        fileSource = source(on: file.path, events: [.write, .extend, .delete, .rename]) { [weak self] in
            self?.fileChanged()
        }
    }

    private func fileChanged() {
        guard let fileSource else { return }
        if !fileSource.data.isDisjoint(with: [.delete, .rename]) {
            follow(nil)
            rescan()
            return
        }
        readAppended()
    }

    /// Reads the bytes after `offset` and reports each whole `custom-title` line.
    private func readAppended() {
        guard let target, let handle = FileHandle(forReadingAtPath: target) else { return }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? offset
        if size < offset {  // the file was replaced by a shorter one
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
            if let prompt = ClaudeSessions.prompt(inLine: Data(line)) { onPrompt(prompt) }
        }
        partialLine = buffer
    }

    private func source(
        on path: String,
        events: DispatchSource.FileSystemEvent,
        handler: @escaping () -> Void
    ) -> DispatchSourceFileSystemObject? {
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: events,
            queue: queue
        )
        source.setEventHandler(handler: handler)
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }
}
