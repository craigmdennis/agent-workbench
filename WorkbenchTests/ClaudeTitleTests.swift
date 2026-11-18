import Foundation
import Testing
@testable import Workbench

/// Claude's `/rename` names its tab (decision 85).
final class ClaudeTitleTests {
    private let root: URL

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
        let filler = String(repeating: line(["type": "assistant", "message": String(repeating: "x", count: 1_000)]), count: 300)
        let file = try write(line(["type": "user", "message": ["role": "user", "content": "Start"]])
            + line(["type": "ai-title", "aiTitle": "A guess"])
            + title("First") + filler + title("Second")
            + line(["type": "ai-title", "aiTitle": "A later guess"])
            + line(["type": "agent-name", "agentName": "Second"]))
        #expect(ClaudeSessions.latestCustomTitle(in: file) == "Second")
    }

    @Test func `A title far back in a large file is found`() throws {
        let filler = String(repeating: line(["type": "assistant", "message": String(repeating: "y", count: 1_000)]), count: 300)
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
        let tab = WorkTab(name: "fix-sidebar", folderPath: "/tmp/w", branch: "fix-sidebar", agent: .claude,
                          kind: .worktree, sessionID: "s")
        var store = ProjectStore(projects: [Project(folderPath: "/tmp/p", tabs: [tab], selectedTabID: tab.id)])
        let renamed = store.applyClaudeTitle("Build", toTab: tab.id)
        #expect(renamed)
        #expect(store.tab(tab.id)?.name == "Build")
        #expect(store.tab(tab.id)?.branch == "fix-sidebar")
        #expect(store.tab(tab.id)?.folderPath == "/tmp/w")
        store.updateTab(tab.id) { $0.name = "Mine" }   // a rename in Workbench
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
        let file = try write(line(["type": "user"]) + title("Old"))
        let titles = Titles()
        let watcher = SessionTitleWatcher(file: file) { titles.add($0) }
        defer { watcher.stop() }
        await wait(for: titles, count: 1)
        #expect(titles.all == ["Old"])   // the latest title, read once when the watch starts

        try append(line(["type": "ai-title", "aiTitle": "Ignored"]) + title("Building Workbench"), to: file)
        await wait(for: titles, count: 2)
        #expect(titles.all == ["Old", "Building Workbench"])

        let tab = WorkTab(name: "Old", folderPath: "/tmp/w", branch: "b", agent: .claude, kind: .worktree,
                          sessionID: "s", claudeTitle: "Old")
        var store = ProjectStore(projects: [Project(folderPath: "/tmp/p", tabs: [tab], selectedTabID: tab.id)])
        for title in titles.all { store.applyClaudeTitle(title, toTab: tab.id) }
        #expect(store.tab(tab.id)?.name == "Building Workbench")
    }

    @Test func `A session file that appears later is watched`() async throws {
        let file = root.appendingPathComponent("not-yet/session.jsonl")
        let titles = Titles()
        let watcher = SessionTitleWatcher(file: file) { titles.add($0) }
        defer { watcher.stop() }
        try? await Task.sleep(for: .milliseconds(200))
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? await Task.sleep(for: .milliseconds(200))
        try line(["type": "user"]).write(to: file, atomically: false, encoding: .utf8)
        try? await Task.sleep(for: .milliseconds(200))
        try append(title("Late"), to: file)
        await wait(for: titles, count: 1)
        #expect(titles.all == ["Late"])
    }
}
