import Foundation

/// One Claude Code session: its ID, when it last ran, the first prompt typed
/// into it, and the name the user last gave it with `/rename` (decision 85).
struct ClaudeSession: Equatable, Sendable {
    let id: String
    let lastRun: Date
    let firstPrompt: String?
    var customTitle: String? = nil
}

/// Claude Code's session files: one folder per working directory under
/// `~/.claude/projects` (or `$CLAUDE_CONFIG_DIR/projects`), one `<id>.jsonl`
/// per session. Reads the disk: call it off the main actor.
struct ClaudeSessions: Sendable {
    let root: URL

    static let standard: ClaudeSessions = {
        let environment = ProcessInfo.processInfo.environment
        let config = environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        return ClaudeSessions(root: config.appendingPathComponent("projects", isDirectory: true))
    }()

    /// The folder name Claude Code uses for a working directory: every
    /// character that is not an ASCII letter or digit becomes `-`.
    static func folderName(for path: String) -> String {
        String(path.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    /// The session directories for `folder`: as given, and with symlinks
    /// resolved (`/var` is `/private/var`), since Claude records the real path.
    private func directories(for folder: String) -> [URL] {
        let resolved = URL(fileURLWithPath: folder).resolvingSymlinksInPath().path
        return Array(Set([folder, resolved])).map { root.appendingPathComponent(Self.folderName(for: $0)) }
    }

    /// The session with `id` in `folder`, or nil when its file is gone.
    func session(id: String, in folder: String) -> ClaudeSession? {
        guard let file = file(id: id, in: folder), let date = modificationDate(file) else { return nil }
        return ClaudeSession(id: id, lastRun: date, firstPrompt: Self.firstPrompt(in: file),
                             customTitle: Self.latestCustomTitle(in: file))
    }

    /// Whether the session's file is still there, without reading it.
    func exists(id: String, in folder: String) -> Bool {
        file(id: id, in: folder) != nil
    }

    func file(id: String, in folder: String) -> URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        return directories(for: folder)
            .map { $0.appendingPathComponent("\(id).jsonl") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Where Claude writes the session's file for `folder` once it starts:
    /// under the folder's real path, as Claude records it.
    func expectedFile(id: String, in folder: String) -> URL {
        let resolved = URL(fileURLWithPath: folder).resolvingSymlinksInPath().path
        return root.appendingPathComponent(Self.folderName(for: resolved), isDirectory: true)
            .appendingPathComponent("\(id).jsonl")
    }

    /// The session that ran last in `folder`, if any.
    func newest(in folder: String) -> ClaudeSession? {
        let files = directories(for: folder).flatMap { directory in
            (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]))
                ?? []
        }
        let newest = files
            .filter { $0.pathExtension == "jsonl" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
            .compactMap { file in modificationDate(file).map { (file, $0) } }
            .max { $0.1 < $1.1 }
        guard let (file, date) = newest else { return nil }
        return ClaudeSession(id: file.deletingPathExtension().lastPathComponent, lastRun: date,
                             firstPrompt: Self.firstPrompt(in: file), customTitle: Self.latestCustomTitle(in: file))
    }

    private func modificationDate(_ file: URL) -> Date? {
        try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// The first prompt the user typed: the first `user` line whose content
    /// is text and not a command, a hook or a meta message.
    // ponytail: reads at most 4 MB; a session whose first prompt comes later shows no prompt.
    static func firstPrompt(in file: URL, limit: Int = 4 << 20) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var buffer = Data()
        var read = 0
        while read < limit, let chunk = try? handle.read(upToCount: 64 << 10), !chunk.isEmpty {
            read += chunk.count
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                if let prompt = prompt(inLine: line) { return prompt }
            }
        }
        return prompt(inLine: buffer)
    }

    /// The session's latest `custom-title` (`/rename`), read from the end of
    /// the file back, so a title near the end costs one chunk. `ai-title`
    /// lines are Claude's own guesses and do not count.
    // ponytail: reads back at most 16 MB; a title only earlier than that is missed.
    static func latestCustomTitle(in file: URL, limit: Int = 16 << 20) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file),
              var position = try? handle.seekToEnd() else { return nil }
        defer { try? handle.close() }
        let chunkSize: UInt64 = 64 << 10
        var tail = Data()   // the bytes after `position` not yet split into whole lines
        var read = 0
        while position > 0, read < limit {
            let start = position > chunkSize ? position - chunkSize : 0
            try? handle.seek(toOffset: start)
            guard let chunk = try? handle.read(upToCount: Int(position - start)), !chunk.isEmpty else { return nil }
            read += chunk.count
            position = start
            tail = chunk + tail
            // Every line after the first newline is whole; the part before it may continue further back.
            var lines = tail.split(separator: 0x0A, omittingEmptySubsequences: false)
            let head = position > 0 ? lines.removeFirst() : Data()
            for line in lines.reversed() {
                if let title = customTitle(inLine: Data(line)) { return title }
            }
            tail = Data(head)
        }
        return nil
    }

    /// The title of a `custom-title` line, or nil for any other line.
    static func customTitle(inLine line: Data) -> String? {
        guard line.count > 2, line.range(of: Data("custom-title".utf8)) != nil,
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "custom-title",
              let title = (object["customTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else { return nil }
        return title
    }

    private static func prompt(inLine line: Data) -> String? {
        guard line.count > 2,
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "user",
              object["isMeta"] as? Bool != true,
              let message = object["message"] as? [String: Any],
              let content = message["content"] as? String else { return nil }
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.hasPrefix("<") ? nil : text
    }
}
