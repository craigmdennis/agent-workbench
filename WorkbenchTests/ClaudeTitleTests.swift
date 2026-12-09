import Foundation
import Testing

@testable import Workbench

/// Claude's `/rename` names its tab (decision 85).
final class ClaudeTitleTests {
    private let root: URL
    private let sessionA = UUID().uuidString.lowercased()
    private let sessionB = UUID().uuidString.lowercased()

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkbenchClaudeTitle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func line(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self) + "\n"
    }

    private func title(_ text: String) -> String {
        line(["type": "custom-title", "customTitle": text, "sessionId": "s"])
    }

    private func write(_ text: String, to name: String = "session.jsonl") throws -> URL {
        let file = root.appendingPathComponent(name)
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    private func append(_ text: String, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    // MARK: Parsing

    @Test func `The latest custom title wins and ai-title lines do not count`() throws {
        let filler = String(
            repeating: line(["type": "assistant", "message": String(repeating: "x", count: 1_000)]),
            count: 300
        )
        let file = try write(
            line(["type": "user", "message": ["role": "user", "content": "Start"]])
                + line(["type": "ai-title", "aiTitle": "A guess"])
                + title("First") + filler + title("Second")
                + line(["type": "ai-title", "aiTitle": "A later guess"])
                + line(["type": "agent-name", "agentName": "Second"])
        )
        #expect(ClaudeSessions.latestCustomTitle(in: file) == "Second")
    }

    @Test func `A title far back in a large file is found`() throws {
        let filler = String(
            repeating: line(["type": "assistant", "message": String(repeating: "y", count: 1_000)]),
            count: 300
        )
        let file = try write(title("Early") + filler)
        #expect(ClaudeSessions.latestCustomTitle(in: file) == "Early")
    }

    @Test func `A session with no custom title has none`() throws {
        let file = try write(line(["type": "ai-title", "aiTitle": "A guess"]) + line(["type": "user"]))
        #expect(ClaudeSessions.latestCustomTitle(in: file) == nil)
    }

    // MARK: Which rename wins

    @Test func `A title the tab has not taken renames it`() {
        #expect(ClaudeTitle.resolve(latest: "Build", seen: nil, name: "fix-sidebar") == ("Build", "Build"))
        #expect(ClaudeTitle.resolve(latest: "Next", seen: "Build", name: "Mine") == ("Next", "Next"))
    }

    @Test func `A repeated title leaves a later Workbench rename in place`() {
        #expect(ClaudeTitle.resolve(latest: "Build", seen: "Build", name: "Mine") == ("Mine", "Build"))
        #expect(ClaudeTitle.resolve(latest: nil, seen: "Build", name: "Mine") == ("Mine", "Build"))
        #expect(ClaudeTitle.resolve(latest: "  ", seen: nil, name: "Mine") == ("Mine", nil))
    }

    @Test func `The store renames the tab and keeps its worktree and branch`() {
        let tab = WorkTab(
            name: "fix-sidebar",
            folderPath: "/tmp/w",
            branch: "fix-sidebar",
            agent: .claude,
            kind: .worktree,
            sessionID: "s"
        )
        var store = ProjectStore(projects: [Project(folderPath: "/tmp/p", tabs: [tab], selectedTabID: tab.id)])
        let renamed = store.applyClaudeTitle("Build", toTab: tab.id)
        #expect(renamed)
        #expect(store.tab(tab.id)?.name == "Build")
        #expect(store.tab(tab.id)?.branch == "fix-sidebar")
        #expect(store.tab(tab.id)?.folderPath == "/tmp/w")
        store.updateTab(tab.id) { $0.name = "Mine" }  // a rename in Workbench
        let renamedAgain = store.applyClaudeTitle("Build", toTab: tab.id)
        #expect(!renamedAgain)
        #expect(store.tab(tab.id)?.name == "Mine")
    }

    // MARK: Live

    private final class Titles: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []
        func add(_ title: String) { lock.withLock { values.append(title) } }
        var all: [String] { lock.withLock { values } }
    }

    private func wait(for titles: Titles, count: Int) async {
        for _ in 0..<60 where titles.all.count < count {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    @Test func `An appended title renames a running tab`() async throws {
        let file = try write(line(["type": "user"]) + title("Old"), to: "\(sessionA).jsonl")
        let titles = Titles()
        let watcher = SessionTitleWatcher(directory: root, preferredID: sessionA, adoptSince: nil) { titles.add($0) }
        defer { watcher.stop() }
        await wait(for: titles, count: 1)
        #expect(titles.all == ["Old"])  // the latest title, read once when the watch starts

        try append(line(["type": "ai-title", "aiTitle": "Ignored"]) + title("Building Workbench"), to: file)
        await wait(for: titles, count: 2)
        #expect(titles.all == ["Old", "Building Workbench"])

        let tab = WorkTab(
            name: "Old",
            folderPath: "/tmp/w",
            branch: "b",
            agent: .claude,
            kind: .worktree,
            sessionID: sessionA,
            claudeTitle: "Old"
        )
        var store = ProjectStore(projects: [Project(folderPath: "/tmp/p", tabs: [tab], selectedTabID: tab.id)])
        for title in titles.all { store.applyClaudeTitle(title, toTab: tab.id) }
        #expect(store.tab(tab.id)?.name == "Building Workbench")
    }

    /// A tab started with no prompt is named from these (issue 11): the
    /// prompts already in the file, then each appended one; never a command.
    @Test func `The watcher reports the user's prompts`() async throws {
        let prompt: (String) -> String = { self.line(["type": "user", "message": ["role": "user", "content": $0]]) }
        let file = try write(prompt("Hi") + prompt("<command-name>/clear</command-name>"), to: "\(sessionA).jsonl")
        let prompts = Titles()
        let watcher = SessionTitleWatcher(
            directory: root,
            preferredID: sessionA,
            adoptSince: nil,
            onPrompt: { prompts.add($0) },
            onTitle: { _ in }
        )
        defer { watcher.stop() }
        await wait(for: prompts, count: 1)
        try append(prompt("Fix the tab drag order"), to: file)
        await wait(for: prompts, count: 2)
        #expect(prompts.all == ["Hi", "Fix the tab drag order"])
    }

    @Test func `A session folder that appears later is watched`() async throws {
        let directory = root.appendingPathComponent("not-yet", isDirectory: true)
        let file = directory.appendingPathComponent("\(sessionA).jsonl")
        let titles = Titles()
        let watcher = SessionTitleWatcher(directory: directory, preferredID: sessionA, adoptSince: nil) {
            titles.add($0)
        }
        defer { watcher.stop() }
        try? await Task.sleep(for: .milliseconds(200))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? await Task.sleep(for: .milliseconds(200))
        try line(["type": "user"]).write(to: file, atomically: false, encoding: .utf8)
        try? await Task.sleep(for: .milliseconds(200))
        try append(title("Late"), to: file)
        await wait(for: titles, count: 1)
        #expect(titles.all == ["Late"])
    }

    @Test func `A session started by hand in the folder is followed`() async throws {
        let titles = Titles()
        let sessions = Titles()
        let watcher = SessionTitleWatcher(
            directory: root,
            preferredID: sessionA,
            adoptSince: Date(),
            onSession: { sessions.add($0) },
            onTitle: { titles.add($0) }
        )
        defer { watcher.stop() }
        try? await Task.sleep(for: .milliseconds(200))
        let file = try write(line(["type": "mode"]), to: "\(sessionB).jsonl")
        try? await Task.sleep(for: .milliseconds(300))
        try append(title("Test"), to: file)
        await wait(for: titles, count: 1)
        #expect(sessions.all == [sessionB])
        #expect(titles.all == ["Test"])
    }

    @Test func `A session started before the tab is not taken`() async throws {
        _ = try write(title("Someone else's"), to: "\(sessionB).jsonl")
        try? await Task.sleep(for: .milliseconds(1_100))  // creation dates have one-second steps on some volumes
        let titles = Titles()
        let sessions = Titles()
        let watcher = SessionTitleWatcher(
            directory: root,
            preferredID: nil,
            adoptSince: Date(),
            onSession: { sessions.add($0) },
            onTitle: { titles.add($0) }
        )
        defer { watcher.stop() }
        try? await Task.sleep(for: .milliseconds(400))
        #expect(sessions.all.isEmpty)
        #expect(titles.all.isEmpty)
    }

    // MARK: Claude's folder names

    @Test func `Folder names match Claude's encoding`() {
        #expect(
            ClaudeSessions.folderName(for: "/Users/me/Projects/Apollo/.claude/worktrees/tv-3b6605")
                == "-Users-me-Projects-Apollo--claude-worktrees-tv-3b6605"
        )
        // One `-` per UTF-16 unit: é as e and a combining accent is two, an emoji is two.
        #expect(ClaudeSessions.folderName(for: "/a/e\u{301}/\u{1F600}") == "-a-e----")
        let long = "/" + String(repeating: "x", count: 250)
        let name = ClaudeSessions.folderName(for: long)
        #expect(name.hasPrefix("-" + String(repeating: "x", count: 199) + "-"))
        #expect(name.count > 201 && name.count < 210)
    }

    @Test func `A symlinked folder is looked up under its real path`() throws {
        let real = root.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let sessions = ClaudeSessions(root: root.appendingPathComponent("projects", isDirectory: true))
        let expected = ClaudeSessions.folderName(for: ClaudeSessions.realPath(real.path))
        #expect(sessions.directory(for: link.path).lastPathComponent == expected)
        // The temporary folder itself sits under /var, a symlink to /private/var,
        // and Claude records /private/var (decision 88).
        #expect(sessions.directory(for: link.path).lastPathComponent.hasPrefix("-private-var-"))
        #expect(
            sessions.directory(for: link.appendingPathComponent("not-yet").path).lastPathComponent
                == expected + "-not-yet"
        )
    }

    @Test func `Fixtures read Claude's own session folder as well as their made-up one`() {
        #expect(FixtureFactory.sessions.root == ClaudeSessions.standard.root)
        #expect(FixtureFactory.sessions.extraRoots == [FixtureFactory.fixtureSessionsRoot])
    }
}
