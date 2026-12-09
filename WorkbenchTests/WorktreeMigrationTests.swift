import Foundation
import Testing

@testable import Workbench

/// The move from `<repo>-worktrees/` into `.worktree/`, against real git
/// repositories in a temporary folder, with a temporary Claude session folder.
final class WorktreeMigrationTests {
    private let root: URL
    private let sessions: ClaudeSessions
    private let fm = FileManager.default

    init() throws {
        // The real path, as git reports it (/private/var, not /var).
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkbenchMigration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        root = URL(fileURLWithPath: ClaudeSessions.realPath(folder.path), isDirectory: true)
        sessions = ClaudeSessions(root: root.appendingPathComponent("claude-projects"))
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    @discardableResult
    private func git(_ arguments: [String], in folder: String) -> GitResult {
        let identity = ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false"]
        let result = Git.run(identity + arguments, in: folder)
        #expect(result.succeeded, "git \(arguments): \(result.error)")
        return result
    }

    /// A repository at `<root>/app` with one commit holding `pkg/file`.
    private func makeRepo() throws -> String {
        let repo = root.appendingPathComponent("app").path
        try fm.createDirectory(atPath: repo + "/pkg", withIntermediateDirectories: true)
        try "x".write(toFile: repo + "/pkg/file", atomically: true, encoding: .utf8)
        git(["init", "-b", "main"], in: repo)
        git(["add", "."], in: repo)
        git(["commit", "-m", "first"], in: repo)
        return repo
    }

    /// A worktree where Workbench 0.1 made it: `<root>/app-worktrees/<name>`.
    private func legacyWorktree(_ name: String, in repo: String) -> String {
        let path = (WorkNaming.legacyWorktreeFolder(repositoryRoot: repo) as NSString).appendingPathComponent(name)
        git(["worktree", "add", "-b", name, path], in: repo)
        return path
    }

    /// A session file where Claude writes `folder`'s sessions.
    private func addSession(in folder: String) throws -> String {
        let id = UUID().uuidString.lowercased()
        let directory = sessions.directory(for: folder)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try "{}\n".write(to: directory.appendingPathComponent("\(id).jsonl"), atomically: true, encoding: .utf8)
        return id
    }

    private func store(project: String, tabFolder: String) -> ProjectStore {
        let tab = WorkTab(name: "t", folderPath: tabFolder, branch: "t", agent: .claude, kind: .worktree)
        return ProjectStore(projects: [Project(folderPath: project, tabs: [tab], selectedTabID: tab.id)])
    }

    // MARK: - Tests

    @Test func `An idle worktree moves into .worktree with its sessions and tab`() throws {
        let repo = try makeRepo()
        let old = legacyWorktree("work", in: repo)
        let session = try addSession(in: old)
        var store = store(project: repo, tabFolder: old)

        let skips = WorktreeMigration.run(store: &store, sessions: sessions)

        let new = repo + "/.worktree/work"
        #expect(skips.isEmpty)
        #expect(store.projects[0].tabs[0].folderPath == new)
        #expect(Git.currentBranch(in: new) == "work")
        #expect(ClosedWork.worktreeList(in: repo).map(\.path).contains(new))
        #expect(sessions.exists(id: session, in: new))
        #expect(!fm.fileExists(atPath: WorkNaming.legacyWorktreeFolder(repositoryRoot: repo)))
        #expect(git(["status", "--porcelain"], in: repo).output == "")
    }

    @Test func `A project in a subfolder keeps the sessions of its folder inside the worktree`() throws {
        let repo = try makeRepo()
        let old = legacyWorktree("work", in: repo)
        let session = try addSession(in: old + "/pkg")
        var store = store(project: repo + "/pkg", tabFolder: old + "/pkg")

        #expect(WorktreeMigration.run(store: &store, sessions: sessions).isEmpty)

        #expect(store.projects[0].tabs[0].folderPath == repo + "/.worktree/work/pkg")
        #expect(sessions.exists(id: session, in: repo + "/.worktree/work/pkg"))
    }

    @Test func `A taken path in .worktree leaves the worktree`() throws {
        let repo = try makeRepo()
        let old = legacyWorktree("work", in: repo)
        try fm.createDirectory(atPath: repo + "/.worktree/work", withIntermediateDirectories: true)
        var store = store(project: repo, tabFolder: old)

        let skips = WorktreeMigration.run(store: &store, sessions: sessions)

        #expect(skips == [WorktreeMigration.Skip(path: old, reason: .exists(repo + "/.worktree/work"))])
        #expect(store.projects[0].tabs[0].folderPath == old)
    }

    @Test func `A .worktree link leaves every worktree in the old folder`() throws {
        let repo = try makeRepo()
        let old = legacyWorktree("work", in: repo)
        let elsewhere = root.appendingPathComponent("elsewhere")
        try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: repo + "/.worktree", withDestinationPath: elsewhere.path)
        var store = store(project: repo, tabFolder: old)

        let skips = WorktreeMigration.run(store: &store, sessions: sessions)

        #expect(skips.map(\.path) == [old])
        #expect(Git.currentBranch(in: old) == "work")
        #expect(try fm.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    @Test func `The other build's store follows a worktree already moved`() throws {
        let repo = try makeRepo()
        let old = legacyWorktree("work", in: repo)
        var first = store(project: repo, tabFolder: old)
        _ = WorktreeMigration.run(store: &first, sessions: sessions)

        var second = store(project: repo, tabFolder: old + "/pkg")
        second.projects[0].closedTabs = [ClosedTab(name: "c", folderPath: old, kind: .mainCheckout, sessionID: "s")]
        #expect(WorktreeMigration.run(store: &second, sessions: sessions).isEmpty)

        #expect(second.projects[0].tabs[0].folderPath == repo + "/.worktree/work/pkg")
        #expect(second.projects[0].closedTabs[0].folderPath == repo + "/.worktree/work")
    }

    @Test func `A worktree outside the legacy folder stays`() throws {
        let repo = try makeRepo()
        let elsewhere = root.appendingPathComponent("elsewhere").path
        git(["worktree", "add", "-b", "other", elsewhere], in: repo)
        var store = store(project: repo, tabFolder: elsewhere)

        #expect(WorktreeMigration.run(store: &store, sessions: sessions).isEmpty)
        #expect(store.projects[0].tabs[0].folderPath == elsewhere)
        #expect(Git.currentBranch(in: elsewhere) == "other")
    }

    @Test func `Merging session folders keeps files already at the destination`() throws {
        let source = root.appendingPathComponent("source")
        let destination = root.appendingPathComponent("destination")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        try "old".write(to: source.appendingPathComponent("a.jsonl"), atomically: true, encoding: .utf8)
        try "old".write(to: source.appendingPathComponent("b.jsonl"), atomically: true, encoding: .utf8)
        try "new".write(to: destination.appendingPathComponent("b.jsonl"), atomically: true, encoding: .utf8)

        WorktreeMigration.merge(source, into: destination)

        #expect(try String(contentsOf: destination.appendingPathComponent("a.jsonl"), encoding: .utf8) == "old")
        #expect(try String(contentsOf: destination.appendingPathComponent("b.jsonl"), encoding: .utf8) == "new")
        // b.jsonl had nowhere to go, so the source folder stays.
        #expect(fm.fileExists(atPath: source.appendingPathComponent("b.jsonl").path))
    }
}
