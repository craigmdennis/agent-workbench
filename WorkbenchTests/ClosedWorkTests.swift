import Foundation
import Testing

@testable import Workbench

/// Closed work against real git repositories in a temporary folder, with a
/// temporary Claude session folder.
final class ClosedWorkTests {
    private let root: URL
    private let sessions: ClaudeSessions
    /// Signed out of GitHub by default: a branch the default branch lacks is unmerged.
    private var github = MergedPullRequests(token: { nil }, send: { _ in nil })

    init() throws {
        // Resolved, so paths compare equal to what git reports (/var vs /private/var).
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkbenchClosedWork-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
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

    private func makeRepo() -> String {
        let folder = root.appendingPathComponent("app").path
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        git(["init", "-b", "main"], in: folder)
        git(["commit", "--allow-empty", "-m", "first"], in: folder)
        return folder
    }

    /// A worktree on a new branch, with `commits` commits the default branch lacks.
    private func worktree(_ name: String, in repo: String, commits: Int = 0) -> String {
        let path = WorkNaming.worktreePath(repositoryRoot: repo, name: name)
        git(["worktree", "add", "-b", name, path], in: repo)
        for n in 0..<commits { git(["commit", "--allow-empty", "-m", "\(name) \(n)"], in: path) }
        return path
    }

    private func branch(_ name: String, in repo: String, commits: Int) {
        git(["switch", "-c", name], in: repo)
        for n in 0..<commits { git(["commit", "--allow-empty", "-m", "\(name) \(n)"], in: repo) }
        git(["switch", "main"], in: repo)
    }

    /// GitHub, answering for every branch one merged pull request with `head` as its
    /// head commit. Adds a github.com `origin` to `repo`, so the merge check has a repository to ask.
    private func gitHub(mergedHead head: String, in repo: String) -> MergedPullRequests {
        git(["remote", "add", "origin", "https://github.com/test/repo.git"], in: repo)
        let json =
            #"{"data":{"repository":{"pullRequests":{"nodes":[{"number":7,"mergedAt":"2026-12-01T10:00:00Z","headRefOid":"\#(head)"}]}}}}"#
        return MergedPullRequests(token: { "gho_test" }, send: { _ in (200, Data(json.utf8)) })
    }

    // MARK: - Issue 10

    /// Removing for the test deletes the folder; the app moves it to the Trash.
    private func remove(_ path: String, branch: String, repo: String) -> Bool {
        ClosedWork.removeIfMerged(folder: path, branch: branch, root: repo, pullRequests: github) {
            (try? FileManager.default.removeItem(at: $0)) != nil
        }
    }

    @Test func mergedCleanWorktreeIsRemoved() {
        let repo = makeRepo()
        let path = worktree("done", in: repo, commits: 1)
        git(["merge", "--ff-only", "done"], in: repo)
        #expect(remove(path, branch: "done", repo: repo))
        #expect(!FileManager.default.fileExists(atPath: path))
        #expect(!Git.branchExists("done", in: repo))
        #expect(ClosedWork.worktreeList(in: repo).count == 1)
    }

    @Test func unmergedOrChangedWorktreeStays() throws {
        let repo = makeRepo()
        let unmerged = worktree("unmerged", in: repo, commits: 1)
        #expect(!remove(unmerged, branch: "unmerged", repo: repo))
        #expect(FileManager.default.fileExists(atPath: unmerged))

        let changed = worktree("changed", in: repo)
        try "draft".write(
            toFile: (changed as NSString).appendingPathComponent("notes.txt"),
            atomically: true,
            encoding: .utf8
        )
        #expect(!remove(changed, branch: "changed", repo: repo))
        #expect(Git.branchExists("changed", in: repo))
    }

    @Test func `A squash-merged or rebase-merged worktree at its pull request's head is removed`() throws {
        let repo = makeRepo()
        let path = worktree("done", in: repo, commits: 2)
        // GitHub's squash commit: on the default branch, without the branch's commits.
        git(["commit", "--allow-empty", "-m", "done (#7)"], in: repo)
        github = gitHub(mergedHead: git(["rev-parse", "done"], in: repo).output, in: repo)
        #expect(remove(path, branch: "done", repo: repo))
        #expect(!Git.branchExists("done", in: repo))
    }

    @Test func `A squash-merged worktree with a later commit, or with no answer from GitHub, stays`() throws {
        let repo = makeRepo()
        let later = worktree("later", in: repo, commits: 1)
        github = gitHub(mergedHead: git(["rev-parse", "later"], in: repo).output, in: repo)
        git(["commit", "--allow-empty", "-m", "after the merge"], in: later)
        #expect(!remove(later, branch: "later", repo: repo))

        let unknown = worktree("unknown", in: repo, commits: 1)
        github = MergedPullRequests(token: { nil }, send: { _ in nil })
        #expect(!remove(unknown, branch: "unknown", repo: repo))
        #expect(Git.branchExists("later", in: repo) && Git.branchExists("unknown", in: repo))
    }

    /// Commits a new file named `file`, holding its own name.
    private func commit(_ file: String, in folder: String) throws {
        try file.write(toFile: (folder as NSString).appendingPathComponent(file), atomically: true, encoding: .utf8)
        git(["add", file], in: folder)
        git(["commit", "-m", file], in: folder)
    }

    @Test func `Without an answer from gh, a squash-merged worktree with several commits is removed`() throws {
        let repo = makeRepo()
        let path = worktree("done", in: repo)
        try commit("a.txt", in: path)
        try commit("b.txt", in: path)
        try commit("main.txt", in: repo)
        git(["merge", "--squash", "done"], in: repo)
        git(["commit", "-m", "done (#7)"], in: repo)
        #expect(remove(path, branch: "done", repo: repo))
        #expect(!Git.branchExists("done", in: repo))
    }

    @Test func `Without an answer from gh, a rebase-merged worktree is removed`() throws {
        let repo = makeRepo()
        let path = worktree("rebased", in: repo)
        try commit("a.txt", in: path)
        try commit("b.txt", in: path)
        try commit("main.txt", in: repo)
        git(["cherry-pick", "main..rebased"], in: repo)
        #expect(remove(path, branch: "rebased", repo: repo))
    }

    @Test func `Without an answer from gh, a squash-merged worktree with a later commit stays`() throws {
        let repo = makeRepo()
        let path = worktree("later", in: repo)
        try commit("a.txt", in: path)
        git(["merge", "--squash", "later"], in: repo)
        git(["commit", "-m", "later (#7)"], in: repo)
        try commit("b.txt", in: path)
        #expect(!remove(path, branch: "later", repo: repo))
        let row = try #require(row("later", in: repo))
        #expect(row.hasUnmergedCommits)
        #expect(ClosedWork.loss(of: row, root: repo, pullRequests: github).unmergedCommits == 2)
    }

    private func writeSession(_ id: String, in folder: String, lines: [String], age: TimeInterval = 0) throws {
        // As Claude writes it: under the real path (/private/var, not /var).
        let directory = sessions.root.appendingPathComponent(
            ClaudeSessions.folderName(for: ClaudeSessions.realPath(folder))
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("\(id).jsonl")
        try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -age)],
            ofItemAtPath: file.path
        )
    }

    private func userLine(_ text: String, meta: Bool = false) -> String {
        let object: [String: Any] = ["type": "user", "isMeta": meta, "message": ["role": "user", "content": text]]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func list(
        _ repo: String,
        open: [String] = [],
        stored: [ClosedTab] = [],
        removed: Set<String> = []
    ) -> [ClosedWorkItem] {
        var context = ClosedWork.Context(
            projectFolder: repo,
            openFolders: open,
            stored: stored,
            removed: removed,
            sessions: sessions
        )
        context.pullRequests = github
        return ClosedWork.list(context)
    }

    // MARK: - Listing

    @Test func `Lists worktrees and unmerged branches, never the default branch or the main checkout`() {
        let repo = makeRepo()
        _ = worktree("steer", in: repo)
        branch("approval-copy", in: repo, commits: 1)
        branch("merged", in: repo, commits: 0)

        let items = list(repo)
        #expect(Set(items.map(\.name)) == ["steer", "approval-copy"])
        #expect(items.first { $0.name == "steer" }?.kind == .worktree)
        #expect(items.first { $0.name == "approval-copy" }?.kind == .branch)
        #expect(items.first { $0.name == "approval-copy" }?.folderPath == nil)
    }

    @Test func `A worktree with an open tab, or a tab in a folder inside it, is not listed`() throws {
        let repo = makeRepo()
        let open = worktree("open", in: repo)
        let inner = worktree("inner", in: repo)
        let sub = (inner as NSString).appendingPathComponent("packages/app")
        try FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: true)
        _ = worktree("closed", in: repo)

        #expect(list(repo, open: [open, sub]).map(\.name) == ["closed"])
    }

    @Test func `A worktree whose folder was deleted is a C9 row for its branch`() throws {
        let repo = makeRepo()
        let path = worktree("gone", in: repo, commits: 1)
        try FileManager.default.removeItem(atPath: path)

        let item = try #require(list(repo).first)
        #expect(item.kind == .missingWorktree)
        #expect(item.branch == "gone")
        #expect(item.folderPath == nil)
    }

    @Test func `Rows are newest first, by session or else by last commit`() throws {
        let repo = makeRepo()
        let old = worktree("old", in: repo)
        let recent = worktree("recent", in: repo)
        try writeSession(UUID().uuidString.lowercased(), in: old, lines: [userLine("Old work")], age: 7 * 86_400)
        try writeSession(UUID().uuidString.lowercased(), in: recent, lines: [userLine("Recent work")], age: 60)

        let items = list(repo)
        #expect(items.map(\.name) == ["recent", "old"])
        #expect(items.first?.session?.firstPrompt == "Recent work")
    }

    @Test func `A stored main checkout row carries its own session, and loses it when the file is gone`() throws {
        let repo = makeRepo()
        let id = UUID().uuidString.lowercased()
        try writeSession(id, in: repo, lines: [userLine("Release notes")])
        let stored = ClosedTab(
            name: "release-notes",
            folderPath: repo,
            branch: "main",
            kind: .mainCheckout,
            sessionID: id
        )

        let item = try #require(list(repo, stored: [stored]).first)
        #expect(item.kind == .mainCheckout)
        #expect(item.session?.id == id)

        let gone = ClosedTab(
            name: "old",
            folderPath: repo,
            branch: "main",
            kind: .mainCheckout,
            sessionID: UUID().uuidString.lowercased()
        )
        #expect(list(repo, stored: [gone]).first?.session == nil)
    }

    @Test func `Each session with a prompt is its own row, and the session /clear leaves is not listed`() throws {
        let repo = makeRepo()
        let clear = "<command-name>/clear</command-name>"
        let (first, second, cleared) = (
            UUID().uuidString.lowercased(), UUID().uuidString.lowercased(), UUID().uuidString.lowercased()
        )
        try writeSession(first, in: repo, lines: [userLine("First piece of work")], age: 120)
        try writeSession(second, in: repo, lines: [userLine(clear), userLine("Second piece of work")], age: 60)
        try writeSession(cleared, in: repo, lines: [userLine(clear)])
        let stored = [first, second, cleared].map {
            ClosedTab(name: "tab", folderPath: repo, branch: "main", kind: .mainCheckout, sessionID: $0)
        }

        #expect(
            list(repo, stored: stored).map(\.session?.firstPrompt) == ["Second piece of work", "First piece of work"]
        )
    }

    @Test func `A worktree row takes its newest session with a prompt, and its earlier sessions are rows of their own`()
        throws
    {
        let repo = makeRepo()
        let folder = worktree("feature", in: repo)
        let (first, second, cleared) = (
            UUID().uuidString.lowercased(), UUID().uuidString.lowercased(), UUID().uuidString.lowercased()
        )
        try writeSession(first, in: folder, lines: [userLine("First")], age: 120)
        try writeSession(second, in: folder, lines: [userLine("Second")], age: 60)
        try writeSession(cleared, in: folder, lines: [userLine("<command-name>/clear</command-name>")])
        #expect(sessions.newest(in: folder)?.id == second)

        // The tab stored both sessions /clear replaced; the worktree row lists the second.
        let stored = [first, second].map {
            ClosedTab(name: "feature", folderPath: folder, branch: "feature", kind: .worktree, sessionID: $0)
        }
        let items = list(repo, stored: stored)
        #expect(items.map(\.session?.id) == [second, first])
        #expect(items.map(\.kind) == [.worktree, .mainCheckout])
    }

    @Test func `A session's /rename title names its row, unless a later Workbench rename stays`() throws {
        let repo = makeRepo()
        let titleLine = #"{"type":"custom-title","customTitle":"Release notes v2","sessionId":"s"}"#
        let id = UUID().uuidString.lowercased()
        try writeSession(id, in: repo, lines: [userLine("Release notes"), titleLine])
        let unseen = ClosedTab(
            name: "release-notes",
            folderPath: repo,
            branch: "main",
            kind: .mainCheckout,
            sessionID: id
        )
        #expect(list(repo, stored: [unseen]).first?.name == "Release notes v2")
        let renamedLater = ClosedTab(
            name: "Mine",
            folderPath: repo,
            branch: "main",
            kind: .mainCheckout,
            sessionID: id,
            claudeTitle: "Release notes v2"
        )
        #expect(list(repo, stored: [renamedLater]).first?.name == "Mine")

        let path = worktree("add-steer", in: repo, commits: 1)
        try writeSession(UUID().uuidString.lowercased(), in: path, lines: [userLine("Steer"), titleLine])
        #expect(list(repo).first { $0.kind == .worktree }?.name == "Release notes v2")
    }

    @Test func `A folder with no git repository lists its stored rows only`() throws {
        let folder = root.appendingPathComponent("notes").path
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let stored = ClosedTab(name: "rename-invoices", folderPath: folder, kind: .folder, sessionID: UUID().uuidString)
        #expect(list(folder, stored: [stored]).map(\.kind) == [.folder])
    }

    // MARK: - Sessions

    @Test func `The session folder name replaces every character but letters and digits`() {
        #expect(ClaudeSessions.folderName(for: "/Users/me/.warp/my_app") == "-Users-me--warp-my-app")
    }

    @Test func `Session lookup finds the newest file, a session by ID, and the first typed prompt`() throws {
        let folder = root.appendingPathComponent("work").path
        let older = UUID().uuidString.lowercased()
        let newer = UUID().uuidString.lowercased()
        try writeSession(older, in: folder, lines: [userLine("Older")], age: 3_600)
        try writeSession(
            newer,
            in: folder,
            lines: [
                #"{"type":"permission-mode"}"#,
                userLine("<command-name>/clear</command-name>"),
                userLine("Caveat: meta", meta: true),
                userLine("  Add a steer button  "),
                userLine("Second prompt"),
            ]
        )

        #expect(sessions.newest(in: folder)?.id == newer)
        #expect(sessions.newest(in: folder)?.firstPrompt == "Add a steer button")
        #expect(sessions.session(id: older, in: folder)?.firstPrompt == "Older")
        #expect(sessions.exists(id: older, in: folder))
        #expect(!sessions.exists(id: UUID().uuidString, in: folder))
        #expect(sessions.newest(in: root.appendingPathComponent("none").path) == nil)
    }

    // MARK: - Remove (C5)

    @Test func `Remove stores the row and the list excludes it, and nothing on disk changes`() throws {
        let repo = makeRepo()
        let path = worktree("steer", in: repo, commits: 1)
        FileManager.default.createFile(atPath: path + "/draft.txt", contents: Data())
        branch("approval-copy", in: repo, commits: 1)
        let id = UUID().uuidString.lowercased()
        try writeSession(id, in: repo, lines: [userLine("Release notes")])

        var store = ProjectStore()
        let project = store.addProject(folderPath: repo)
        store.addClosedTab(
            ClosedTab(
                name: "release-notes",
                folderPath: repo,
                branch: "main",
                kind: .mainCheckout,
                sessionID: id
            ),
            to: project.id
        )
        let before = list(repo, stored: store.projects[0].closedTabs)
        #expect(before.count == 3)
        let worktrees = Git.run(["worktree", "list", "--porcelain"], in: repo).output
        let branches = Git.run(["branch", "--list"], in: repo).output

        for item in before { store.removeClosedWork(item, from: project.id) }
        #expect(store.projects[0].removedWork.sorted() == ["branch:approval-copy", "branch:steer"])
        #expect(store.projects[0].closedTabs.isEmpty)
        #expect(list(repo, stored: store.projects[0].closedTabs, removed: Set(store.projects[0].removedWork)).isEmpty)

        // The worktree, its uncommitted file, the branches and the session file are all still there.
        #expect(FileManager.default.fileExists(atPath: path + "/draft.txt"))
        #expect(Git.run(["worktree", "list", "--porcelain"], in: repo).output == worktrees)
        #expect(Git.run(["branch", "--list"], in: repo).output == branches)
        #expect(sessions.exists(id: id, in: repo))
    }

    @Test func `A removed row stays off after a relaunch, and comes back when a tab in it closes`() throws {
        var store = ProjectStore()
        let project = store.addProject(folderPath: "/tmp/app")
        store.removeClosedWork(ClosedWorkItem(kind: .worktree, name: "steer", branch: "steer"), from: project.id)

        let reloaded = try JSONDecoder().decode(ProjectStore.self, from: JSONEncoder().encode(store))
        #expect(reloaded.projects[0].removedWork == ["branch:steer"])

        store.restoreClosedWork(branch: "steer", in: project.id)
        #expect(store.projects[0].removedWork.isEmpty)
    }

    @Test func `A store from before Closed work loads with no stored or removed rows`() throws {
        let json = #"{"projects":[{"id":"\#(UUID().uuidString)","folderPath":"/tmp/app","tabs":[]}]}"#
        let store = try JSONDecoder().decode(ProjectStore.self, from: Data(json.utf8))
        #expect(store.projects[0].closedTabs.isEmpty)
        #expect(store.projects[0].removedWork.isEmpty)
    }

    @Test func `Stored rows keep one entry per session, newest first`() {
        var store = ProjectStore()
        let project = store.addProject(folderPath: "/tmp/app")
        let one = ClosedTab(name: "a", folderPath: "/tmp/app", kind: .mainCheckout, sessionID: "1")
        let two = ClosedTab(name: "b", folderPath: "/tmp/app", kind: .mainCheckout, sessionID: "2")
        store.addClosedTab(one, to: project.id)
        store.addClosedTab(two, to: project.id)
        store.addClosedTab(one, to: project.id)
        #expect(store.projects[0].closedTabs.map(\.sessionID) == ["1", "2"])
    }

    // MARK: - Open on a branch row (C4)

    @Test func `Open on a branch row creates a worktree for the branch in the repository's .worktree folder`() throws {
        let repo = makeRepo()
        branch("feature/copy", in: repo, commits: 1)

        let path = try ClosedWork.addWorktree(branch: "feature/copy", root: repo).get()
        #expect(path == root.appendingPathComponent("app/.worktree/feature-copy").path)
        #expect(Git.currentBranch(in: path) == "feature/copy")
        #expect(list(repo).first?.kind == .worktree)
    }

    @Test func `Open in a new worktree works for a branch whose worktree was deleted`() throws {
        let repo = makeRepo()
        let old = worktree("gone", in: repo, commits: 1)
        try FileManager.default.removeItem(atPath: old)

        let path = try ClosedWork.addWorktree(branch: "gone", root: repo).get()
        #expect(Git.currentBranch(in: path) == "gone")
    }

    @Test func `Open fails with git's message when the folder is taken`() throws {
        let repo = makeRepo()
        branch("taken", in: repo, commits: 1)
        let path = WorkNaming.worktreePath(repositoryRoot: repo, name: "taken")
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: path + "/file", contents: Data())

        switch ClosedWork.addWorktree(branch: "taken", root: repo) {
        case .success: Issue.record("expected a failure")
        case .failure(let failure): #expect(failure.message.contains("already exists"))
        }
    }

    // MARK: - Workbench's own work

    @Test func `Worktrees in .worktree and branch rows are Workbench's own work, other worktrees are not`() throws {
        let repo = makeRepo()
        _ = worktree("steer", in: repo)
        let slashPath = WorkNaming.worktreePath(repositoryRoot: repo, name: "feature-x")
        git(["worktree", "add", "-b", "feature/x", slashPath], in: repo)
        let lewitt = (repo as NSString).appendingPathComponent(".lewitt/worktrees/tabs")
        git(["worktree", "add", "-b", "tabs", lewitt], in: repo)
        branch("approval-copy", in: repo, commits: 1)

        let items = list(repo)
        #expect(items.first { $0.name == "steer" }?.isOwnWork == true)
        #expect(items.first { $0.name == "feature-x" }?.isOwnWork == true)
        #expect(items.first { $0.name == "tabs" }?.isOwnWork == false)
        #expect(items.first { $0.name == "approval-copy" }?.isOwnWork == true)
        #expect(ClosedWork.isOwnWorktree(WorkNaming.worktreePath(repositoryRoot: repo, name: "gone"), root: repo))
        #expect(!ClosedWork.isOwnWorktree((repo as NSString).appendingPathComponent(".worktree/a/b"), root: repo))
    }

    // MARK: - Automatic cleanup

    private func sweep(
        _ repo: String,
        open: [String] = [],
        stored: [ClosedTab] = [],
        kept: [String] = [],
        minimumAge: TimeInterval = 0
    ) -> Bool {
        var context = ClosedWork.Context(
            projectFolder: repo,
            openFolders: open,
            stored: stored,
            removed: ["branch:hidden"],
            sessions: sessions
        )
        context.keptFolders = kept
        context.pullRequests = github
        return ClosedWork.removeMergedWorktrees(context, minimumAge: minimumAge) {
            (try? FileManager.default.removeItem(at: $0)) != nil
        }
    }

    // MARK: - Closing the last tab in a merged worktree

    /// The branch closing a tab in `folder` lets the cleanup remove, with `open` still open.
    private func closing(
        _ folder: String,
        repo: String,
        open: [String] = [],
        minimumAge: TimeInterval = 0
    ) -> String? {
        var context = ClosedWork.Context(projectFolder: repo, openFolders: open, stored: [], sessions: sessions)
        context.pullRequests = github
        return ClosedWork.branchRemovedByClosing(folder: folder, context: context, minimumAge: minimumAge)
    }

    /// A worktree whose one commit the default branch has merged.
    private func mergedWorktree(_ name: String, in repo: String) -> String {
        let path = worktree(name, in: repo, commits: 1)
        git(["merge", "--ff-only", name], in: repo)
        return path
    }

    @Test func `Closing the last tab in a merged worktree names its branch`() throws {
        let repo = makeRepo()
        let done = mergedWorktree("done", in: repo)
        let docs = (done as NSString).appendingPathComponent("docs")
        try FileManager.default.createDirectory(atPath: docs, withIntermediateDirectories: true)
        #expect(closing(docs, repo: repo) == "done")
        #expect(closing(done, repo: repo) == "done")
        #expect(FileManager.default.fileExists(atPath: done), "the check moves nothing")
    }

    @Test func `Closing a tab in an unmerged worktree names nothing`() {
        let repo = makeRepo()
        let wip = worktree("wip", in: repo, commits: 1)
        #expect(closing(wip, repo: repo) == nil)
    }

    @Test func `Closing a tab while another tab is open in the worktree names nothing`() {
        let repo = makeRepo()
        let done = mergedWorktree("done", in: repo)
        #expect(closing(done, repo: repo, open: [done]) == nil)
    }

    @Test func `Closing a tab in a worktree with changes names nothing`() throws {
        let repo = makeRepo()
        let done = mergedWorktree("done", in: repo)
        try "draft".write(toFile: done + "/notes.txt", atomically: true, encoding: .utf8)
        #expect(closing(done, repo: repo) == nil)
    }

    @Test func `Closing a tab in a new worktree names nothing`() {
        let repo = makeRepo()
        let done = mergedWorktree("done", in: repo)
        #expect(closing(done, repo: repo, minimumAge: ClosedWork.minimumCleanupAge) == nil)
    }

    @Test func `Closing a tab in the main checkout names nothing`() {
        let repo = makeRepo()
        _ = mergedWorktree("done", in: repo)
        #expect(closing(repo, repo: repo) == nil)
    }

    @Test func `Automatic cleanup leaves a worktree made in the last ten minutes`() {
        let repo = makeRepo()
        let fresh = worktree("fresh", in: repo)
        #expect(!sweep(repo, minimumAge: ClosedWork.minimumCleanupAge))
        #expect(FileManager.default.fileExists(atPath: fresh))
        #expect(ClosedWork.minimumCleanupAge == 600)
    }

    @Test func `Automatic cleanup leaves worktrees that hold a kept folder`() throws {
        let repo = makeRepo()
        let project = worktree("project", in: repo)
        let other = worktree("other", in: repo)
        let inside = (other as NSString).appendingPathComponent("packages/app")
        try FileManager.default.createDirectory(atPath: inside, withIntermediateDirectories: true)
        #expect(!sweep(repo, kept: [project, inside]))
        #expect(FileManager.default.fileExists(atPath: project))
        #expect(FileManager.default.fileExists(atPath: other))
    }

    @Test func `A store's folders are its projects, tabs and stored rows, and a missing store has none`() throws {
        var store = ProjectStore()
        let project = store.addProject(folderPath: "/repo/.worktree/project")
        store.addClosedTab(
            ClosedTab(
                name: "s",
                folderPath: "/repo/.worktree/stored",
                branch: "s",
                kind: .worktree,
                sessionID: "s"
            ),
            to: project.id
        )
        let url = root.appendingPathComponent("projects.json")
        try JSONEncoder().encode(store).write(to: url)
        #expect(
            Set(ProjectPersistence.folders(inStoreAt: url)).isSuperset(of: [
                "/repo/.worktree/project", "/repo/.worktree/stored",
            ])
        )
        #expect(ProjectPersistence.folders(inStoreAt: root.appendingPathComponent("none.json")).isEmpty)
    }

    @Test func `Automatic cleanup removes merged clean worktrees, hidden ones and ones with no commits included`() {
        let repo = makeRepo()
        let done = worktree("done", in: repo, commits: 1)
        git(["merge", "--ff-only", "done"], in: repo)
        let hidden = worktree("hidden", in: repo, commits: 1)
        git(["merge", "--ff-only", "hidden"], in: repo)
        let empty = worktree("empty", in: repo)
        #expect(sweep(repo))
        for path in [done, hidden, empty] { #expect(!FileManager.default.fileExists(atPath: path)) }
        for name in ["done", "hidden", "empty"] { #expect(!Git.branchExists(name, in: repo)) }
    }

    @Test func `Automatic cleanup leaves open, changed, unmerged, stored, detached and Lewitt worktrees`() throws {
        let repo = makeRepo()
        let open = worktree("open", in: repo)
        let inner = worktree("inner", in: repo)
        // `packages/app` is an empty folder, which git does not list: only the open tab inside it keeps `inner`.
        let sub = (inner as NSString).appendingPathComponent("packages/app")
        try FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: true)
        let changed = worktree("changed", in: repo)
        try "draft".write(toFile: changed + "/notes.txt", atomically: true, encoding: .utf8)
        let unmerged = worktree("unmerged", in: repo, commits: 1)
        let stored = worktree("stored", in: repo)
        let detached = WorkNaming.worktreePath(repositoryRoot: repo, name: "detached")
        git(["worktree", "add", "--detach", detached], in: repo)
        let lewitt = (repo as NSString).appendingPathComponent(".lewitt/worktrees/tabs")
        git(["worktree", "add", "-b", "tabs", lewitt], in: repo)
        let row = ClosedTab(name: "stored", folderPath: stored, branch: "stored", kind: .worktree, sessionID: "s")

        #expect(!sweep(repo, open: [open, sub], stored: [row]))
        for path in [open, inner, changed, unmerged, stored, detached, lewitt] {
            #expect(FileManager.default.fileExists(atPath: path))
        }
    }

    // MARK: - Deleting own work

    private func row(_ name: String, in repo: String) -> ClosedWorkItem? { list(repo).first { $0.name == name } }

    private func delete(_ item: ClosedWorkItem, repo: String) -> Bool {
        (try? ClosedWork.delete(item, root: repo) { (try? FileManager.default.removeItem(at: $0)) != nil }.get()) != nil
    }

    @Test func `Own work with commits the default branch lacks is marked unmerged`() throws {
        let repo = makeRepo()
        _ = worktree("unmerged", in: repo, commits: 1)
        let changed = worktree("changed", in: repo)
        try "draft".write(toFile: changed + "/notes.txt", atomically: true, encoding: .utf8)
        branch("approval-copy", in: repo, commits: 1)
        let gone = worktree("gone", in: repo, commits: 1)
        try FileManager.default.removeItem(atPath: gone)
        let detached = WorkNaming.worktreePath(repositoryRoot: repo, name: "detached")
        git(["worktree", "add", "--detach", detached], in: repo)
        git(["commit", "--allow-empty", "-m", "loose"], in: detached)
        let clean = WorkNaming.worktreePath(repositoryRoot: repo, name: "clean")
        git(["worktree", "add", "--detach", clean], in: repo)

        for name in ["unmerged", "approval-copy", "gone", "detached"] {
            #expect(row(name, in: repo)?.hasUnmergedCommits == true, "\(name)")
        }
        for name in ["changed", "clean"] { #expect(row(name, in: repo)?.hasUnmergedCommits == false, "\(name)") }
    }

    @Test func `Loss counts changed files and commits the default branch lacks`() throws {
        let repo = makeRepo()
        let path = worktree("steer", in: repo, commits: 2)
        try "a".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try "b".write(toFile: path + "/b.txt", atomically: true, encoding: .utf8)
        branch("approval-copy", in: repo, commits: 3)
        _ = worktree("merged", in: repo)

        #expect(
            ClosedWork.loss(of: try #require(row("steer", in: repo)), root: repo, pullRequests: github)
                == .init(changedFiles: 2, unmergedCommits: 2)
        )
        #expect(
            ClosedWork.loss(of: try #require(row("approval-copy", in: repo)), root: repo, pullRequests: github)
                == .init(changedFiles: 0, unmergedCommits: 3)
        )
        #expect(ClosedWork.loss(of: try #require(row("merged", in: repo)), root: repo, pullRequests: github).isEmpty)
    }

    @Test func `Squash-merged work is merged in the list and in the loss`() throws {
        let repo = makeRepo()
        _ = worktree("steer", in: repo, commits: 1)
        // A branch with no worktree at the same commit: the fake GitHub reports one head for every branch.
        git(["branch", "approval-copy", "steer"], in: repo)
        git(["commit", "--allow-empty", "-m", "steer (#7)"], in: repo)
        github = gitHub(mergedHead: git(["rev-parse", "steer"], in: repo).output, in: repo)

        let steer = try #require(row("steer", in: repo))
        #expect(!steer.hasUnmergedCommits)
        #expect(ClosedWork.loss(of: steer, root: repo, pullRequests: github).isEmpty)
        #expect(row("approval-copy", in: repo) == nil)
    }

    @Test func `Loss counts commits a detached worktree holds on no branch`() throws {
        let repo = makeRepo()
        let detached = WorkNaming.worktreePath(repositoryRoot: repo, name: "detached")
        git(["worktree", "add", "--detach", detached], in: repo)
        git(["commit", "--allow-empty", "-m", "loose"], in: detached)
        #expect(
            ClosedWork.loss(of: try #require(row("detached", in: repo)), root: repo, pullRequests: github)
                .unmergedCommits == 1
        )
    }

    @Test func `Loss of a worktree git cannot read needs a confirmation`() throws {
        let repo = makeRepo()
        let path = worktree("broken", in: repo)
        let item = try #require(row("broken", in: repo))
        try "gitdir: /nowhere".write(toFile: path + "/.git", atomically: true, encoding: .utf8)
        let loss = ClosedWork.loss(of: item, root: repo, pullRequests: github)
        #expect(loss.isUnreadable)
        #expect(!loss.isEmpty)
    }

    @Test func `Delete removes a worktree and its branch, a branch row's branch, and a missing worktree's branch`()
        throws
    {
        let repo = makeRepo()
        let path = worktree("steer", in: repo, commits: 1)
        branch("approval-copy", in: repo, commits: 1)
        let gone = worktree("gone", in: repo, commits: 1)
        try FileManager.default.removeItem(atPath: gone)

        for name in ["steer", "approval-copy", "gone"] {
            #expect(delete(try #require(row(name, in: repo)), repo: repo))
        }
        #expect(!FileManager.default.fileExists(atPath: path))
        for name in ["steer", "approval-copy", "gone"] { #expect(!Git.branchExists(name, in: repo)) }
        #expect(ClosedWork.worktreeList(in: repo).count == 1)
        #expect(list(repo).isEmpty)
    }

    @Test func `Delete of a detached worktree moves its folder and deletes no branch`() throws {
        let repo = makeRepo()
        let detached = WorkNaming.worktreePath(repositoryRoot: repo, name: "detached")
        git(["worktree", "add", "--detach", detached], in: repo)
        let branches = Git.run(["branch", "--list"], in: repo).output

        #expect(delete(try #require(row("detached", in: repo)), repo: repo))
        #expect(!FileManager.default.fileExists(atPath: detached))
        #expect(Git.run(["branch", "--list"], in: repo).output == branches)
    }
}
