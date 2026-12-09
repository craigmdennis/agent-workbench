import Foundation

/// One Claude Code session: its ID, when it last ran, the first prompt typed
/// into it, the name the user last gave it with `/rename` (decision 85), and
/// Claude's latest recap of the work. Each `/clear` starts a new session.
struct ClaudeSession: Equatable, Sendable {
    let id: String
    let lastRun: Date
    let firstPrompt: String?
    var customTitle: String? = nil
    /// Claude's latest recap (`away_summary`), when no prompt comes after it.
    var recap: String? = nil
}

/// Claude Code's session files: one folder per working directory under
/// `~/.claude/projects` (or `$CLAUDE_CONFIG_DIR/projects`), one `<id>.jsonl`
/// per session. Reads the disk: call it off the main actor.
struct ClaudeSessions: Sendable {
    /// Where Claude writes its sessions, looked up first.
    let root: URL
    /// More folders looked up after `root`: the fixtures' made-up sessions.
    var extraRoots: [URL] = []

    static let standard: ClaudeSessions = {
        let environment = ProcessInfo.processInfo.environment
        let config =
            environment["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        return ClaudeSessions(root: config.appendingPathComponent("projects", isDirectory: true))
    }()

    /// The folder name Claude Code (2.1.327) uses for a working directory,
    /// as its own code makes it: each UTF-16 unit that is not an ASCII letter
    /// or digit becomes `-`; a name over 200 units is cut there and ends in
    /// `-` and a hash of the path in base 36.
    static func folderName(for path: String) -> String {
        let units = path.utf16.map { unit -> UInt16 in
            switch unit {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: unit
            default: 0x2D
            }
        }
        let name = String(decoding: units, as: UTF16.self)
        guard units.count > 200 else { return name }
        var hash: Int32 = 0
        for unit in path.utf16 { hash = (hash &<< 5) &- hash &+ Int32(unit) }
        return String(name.prefix(200)) + "-" + String(abs(Int(hash)), radix: 36)
    }

    /// The folder Claude writes `folder`'s sessions to: it records the real
    /// path, with symlinks resolved (`/var` is `/private/var`).
    func directory(for folder: String) -> URL {
        root.appendingPathComponent(Self.folderName(for: Self.realPath(folder)), isDirectory: true)
    }

    /// The path as the kernel resolves it, as Claude records its working
    /// directory: `realpath(3)`, which keeps `/private` (Foundation's
    /// `resolvingSymlinksInPath` drops it). A part that does not exist yet is
    /// kept as given after its real parent.
    static func realPath(_ path: String) -> String {
        var head = path
        var tail: [String] = []
        while !head.isEmpty {
            if let resolved = realpath(head, nil) {
                defer { free(resolved) }
                return ([String(cString: resolved)] + tail.reversed()).joined(separator: "/")
            }
            guard head != "/" else { break }
            tail.append((head as NSString).lastPathComponent)
            head = (head as NSString).deletingLastPathComponent
        }
        return path
    }

    /// The session directories for `folder` in every root: as given, and with symlinks resolved.
    private func directories(for folder: String) -> [URL] {
        let resolved = Self.realPath(folder)
        let names = [resolved, folder].map(Self.folderName(for:))
        var seen = Set<String>()
        return ([root] + extraRoots).flatMap { root in names.map { root.appendingPathComponent($0, isDirectory: true) }
        }
        .filter { seen.insert($0.path).inserted }
    }

    /// The session with `id` in `folder`, or nil when its file is gone.
    func session(id: String, in folder: String) -> ClaudeSession? {
        guard let file = file(id: id, in: folder), let date = modificationDate(file) else { return nil }
        return Self.session(id: id, file: file, lastRun: date)
    }

    private static func session(id: String, file: URL, lastRun: Date) -> ClaudeSession {
        ClaudeSession(
            id: id,
            lastRun: lastRun,
            firstPrompt: firstPrompt(in: file),
            customTitle: latestCustomTitle(in: file),
            recap: latestRecap(in: file)
        )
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

    /// The session that ran last in `folder` with a prompt in it, if any. A
    /// session with none, such as the one `/clear` leaves, holds no work.
    func newest(in folder: String) -> ClaudeSession? {
        let files = directories(for: folder).flatMap { directory in
            (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey]
            ))
                ?? []
        }
        let newest =
            files
            .filter {
                $0.pathExtension == "jsonl" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil
            }
            .compactMap { file in modificationDate(file).map { (file, $0) } }
            .sorted { $0.1 > $1.1 }
            .lazy.map { Self.session(id: $0.0.deletingPathExtension().lastPathComponent, file: $0.0, lastRun: $0.1) }
        return newest.first { $0.firstPrompt != nil }
    }

    private func modificationDate(_ file: URL) -> Date? {
        try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// The first prompt the user typed: the first `user` line whose content
    /// is text and not a command, a hook or a meta message.
    // ponytail: reads at most 4 MB; a session whose first prompt comes later shows no prompt.
    static func firstPrompt(in file: URL, limit: Int = 4 << 20) -> String? {
        prompts(in: file, count: 1, limit: limit).first
    }

    /// The first `count` prompts the user typed, as `firstPrompt` finds them.
    static func prompts(in file: URL, count: Int, limit: Int = 4 << 20) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        var found: [String] = []
        var buffer = Data()
        var read = 0
        while read < limit, let chunk = try? handle.read(upToCount: 64 << 10), !chunk.isEmpty {
            read += chunk.count
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                if let prompt = prompt(inLine: line) { found.append(prompt) }
                if found.count == count { return found }
            }
        }
        if let prompt = prompt(inLine: buffer) { found.append(prompt) }
        return found
    }

    /// The session's latest `custom-title` (`/rename`), read from the end of
    /// the file back, so a title near the end costs one chunk. `ai-title`
    /// lines are Claude's own guesses and do not count.
    // ponytail: reads back at most 16 MB; a title only earlier than that is missed.
    static func latestCustomTitle(in file: URL, limit: Int = 16 << 20) -> String? {
        lastLine(in: file, limit: limit, where: customTitle(inLine:))
    }

    /// Claude's latest recap, when no prompt comes after it: a prompt after
    /// the recap means the recap no longer covers the work.
    // ponytail: reads back at most 16 MB, like `latestCustomTitle`.
    static func latestRecap(in file: URL, limit: Int = 16 << 20) -> String? {
        if case .recap(let text) = lastLine(in: file, limit: limit, where: mark(inLine:)) { text } else { nil }
    }

    private enum Mark {
        case recap(String)
        case prompt
    }

    private static func mark(inLine line: Data) -> Mark? {
        guard line.count > 2,
            line.range(of: Data("away_summary".utf8)) != nil || line.range(of: Data(#""type":"user""#.utf8)) != nil,
            let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
        else { return nil }
        if object["type"] as? String == "system", object["subtype"] as? String == "away_summary",
            let content = object["content"] as? String
        {
            // Claude ends every recap with how to turn recaps off.
            let text = content.replacingOccurrences(of: "(turn off recaps in /config)", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : .recap(text)
        }
        return prompt(in: object) == nil ? nil : .prompt
    }

    /// The first value `match` finds, reading the file's lines from the end
    /// back, so a match near the end costs one chunk.
    private static func lastLine<T>(in file: URL, limit: Int, where match: (Data) -> T?) -> T? {
        guard let handle = try? FileHandle(forReadingFrom: file),
            var position = try? handle.seekToEnd()
        else { return nil }
        defer { try? handle.close() }
        let chunkSize: UInt64 = 64 << 10
        var tail = Data()  // the bytes after `position` not yet split into whole lines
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
                if let found = match(Data(line)) { return found }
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
            !title.isEmpty
        else { return nil }
        return title
    }

    static func prompt(inLine line: Data) -> String? {
        guard line.count > 2,
            let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
        else { return nil }
        return prompt(in: object)
    }

    private static func prompt(in object: [String: Any]) -> String? {
        guard object["type"] as? String == "user",
            object["isMeta"] as? Bool != true,
            let message = object["message"] as? [String: Any],
            let content = message["content"] as? String
        else { return nil }
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.hasPrefix("<") ? nil : text
    }
}
