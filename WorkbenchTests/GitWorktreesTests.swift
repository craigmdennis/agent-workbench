import XCTest

@testable import Workbench

final class GitWorktreesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        // Resolve symlinks so paths compare equal to what git reports (/var vs /private/var).
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkbenchGitTests-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func git(_ args: [String], in folder: URL) {
        let identity = ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false"]
        let result = Git.run(identity + args, in: folder.path)
        XCTAssertTrue(result.succeeded, "git \(args) failed: \(result.error)")
    }

    private func makeRepo(_ name: String = "app", branch: String = "main") -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        git(["init", "-b", branch], in: folder)
        git(["commit", "--allow-empty", "-m", "first"], in: folder)
        return folder
    }

    private func addOrigin(to repo: URL) -> URL {
        let bare = root.appendingPathComponent("origin.git", isDirectory: true)
        git(["init", "--bare", "-b", "main", bare.path], in: root)
        git(["remote", "add", "origin", bare.path], in: repo)
        git(["push", "origin", "main"], in: repo)
        git(["remote", "set-head", "origin", "main"], in: repo)
        return bare
    }

    func testCreatesWorktreeInWorktreeFolderOnNewBranch() throws {
        let repo = makeRepo()
        let created = try Git.createWorktree(name: "add-steer-button", projectFolder: repo.path).get()
        XCTAssertEqual(created.path, root.appendingPathComponent("app/.worktree/add-steer-button").path)
        XCTAssertEqual(created.branch, "add-steer-button")
        XCTAssertNil(created.fetchWarning)
        XCTAssertEqual(Git.currentBranch(in: created.path), "add-steer-button")
        XCTAssertTrue(Git.branchExists("add-steer-button", in: repo.path))
        // info/exclude ignores .worktree, so the main checkout stays clean.
        XCTAssertEqual(Git.run(["status", "--porcelain"], in: repo.path).output, "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.appendingPathComponent(".gitignore").path))
    }

    func testRefusesWorktreeFolderThatIsALink() throws {
        let repo = makeRepo()
        let elsewhere = root.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: repo.appendingPathComponent(".worktree"),
            withDestinationURL: elsewhere
        )

        guard case .failure = Git.createWorktree(name: "work", projectFolder: repo.path) else {
            return XCTFail("created through a link")
        }
        guard case .failure = ClosedWork.addWorktree(branch: "main", root: repo.path) else {
            return XCTFail("added through a link")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path), [])
    }

    func testRefusesWorktreeFolderThatGitTracks() throws {
        let repo = makeRepo()
        try FileManager.default.createDirectory(
            at: repo.appendingPathComponent(".worktree"),
            withIntermediateDirectories: true
        )
        try "x".write(to: repo.appendingPathComponent(".worktree/file"), atomically: true, encoding: .utf8)
        git(["add", "."], in: repo)
        git(["commit", "-m", "tracked"], in: repo)

        XCTAssertNotNil(Git.worktreeFolderRefusal(in: repo.path))
        guard case .failure = Git.createWorktree(name: "work", projectFolder: repo.path) else {
            return XCTFail("created in a tracked folder")
        }
    }

    func testExcludeWorktreeFolderAddsLineOnce() throws {
        let repo = makeRepo()
        let exclude = repo.appendingPathComponent(".git/info/exclude")
        try "# comment".write(to: exclude, atomically: true, encoding: .utf8)
        XCTAssertTrue(Git.excludeWorktreeFolder(in: repo.path))
        XCTAssertTrue(Git.excludeWorktreeFolder(in: repo.path))
        XCTAssertEqual(try String(contentsOf: exclude, encoding: .utf8), "# comment\n/.worktree/\n")
    }

    func testStartsFromFetchedOriginDefaultBranch() throws {
        let repo = makeRepo()
        let bare = addOrigin(to: repo)
        // Another clone pushes a commit the local checkout does not have.
        let other = root.appendingPathComponent("other", isDirectory: true)
        git(["clone", bare.path, other.path], in: root)
        git(["commit", "--allow-empty", "-m", "ahead"], in: other)
        git(["push", "origin", "main"], in: other)
        let ahead = Git.run(["rev-parse", "HEAD"], in: other.path).output

        let created = try Git.createWorktree(name: "work", projectFolder: repo.path).get()
        XCTAssertNil(created.fetchWarning)
        XCTAssertEqual(Git.run(["rev-parse", "HEAD"], in: created.path).output, ahead)
        // --no-track: the new branch has no upstream.
        XCTAssertFalse(Git.run(["rev-parse", "--abbrev-ref", "work@{upstream}"], in: repo.path).succeeded)
    }

    func testFetchFailureFallsBackToLocalDefaultBranchWithWarning() throws {
        let repo = makeRepo()
        git(["remote", "add", "origin", root.appendingPathComponent("gone.git").path], in: repo)
        let local = Git.run(["rev-parse", "HEAD"], in: repo.path).output

        let created = try Git.createWorktree(name: "work", projectFolder: repo.path).get()
        XCTAssertEqual(created.fetchWarning, FetchWarning(remote: "origin", defaultBranch: "main"))
        XCTAssertEqual(Git.run(["rev-parse", "HEAD"], in: created.path).output, local)
    }

    func testNoRemoteMeansNoFetchAndNoWarning() throws {
        let repo = makeRepo()
        var steps: [LaunchProgress] = []
        XCTAssertNil(
            try Git.createWorktree(name: "work", projectFolder: repo.path) { steps.append($0) }.get().fetchWarning
        )
        XCTAssertEqual(steps, [.worktree])
    }

    func testReportsTheFetchThenTheWorktree() throws {
        let repo = makeRepo()
        _ = addOrigin(to: repo)
        var steps: [LaunchProgress] = []
        _ = try Git.createWorktree(name: "work", projectFolder: repo.path) { steps.append($0) }.get()
        XCTAssertEqual(steps, [.fetching(remote: "origin"), .worktree])
    }

    func testDefaultBranchPrefersOriginHeadThenMainMasterThenCurrent() {
        let repo = makeRepo(branch: "trunk")
        XCTAssertEqual(Git.defaultBranch(in: repo.path), "trunk")
        git(["branch", "master"], in: repo)
        XCTAssertEqual(Git.defaultBranch(in: repo.path), "master")
        git(["branch", "main"], in: repo)
        XCTAssertEqual(Git.defaultBranch(in: repo.path), "main")
    }

    func testHasCommitsIsFalseUntilTheFirstCommit() {
        let repo = root.appendingPathComponent("fresh", isDirectory: true)
        try? FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        git(["init", "-b", "main"], in: repo)
        XCTAssertFalse(Git.hasCommits(in: repo.path))
        git(["commit", "--allow-empty", "-m", "first"], in: repo)
        XCTAssertTrue(Git.hasCommits(in: repo.path))
    }

    /// A worktree starts from a commit, and a new repository has none.
    func testRepositoryWithNoCommitsFailsAsNoCommits() {
        let repo = root.appendingPathComponent("empty", isDirectory: true)
        try? FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        git(["init", "-b", "main"], in: repo)
        guard case .failure(let failure) = Git.createWorktree(name: "fix-it", projectFolder: repo.path) else {
            return XCTFail("expected a failure")
        }
        XCTAssertTrue(failure.noCommits)
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.appendingPathComponent(".worktree/fix-it").path))
    }

    func testFailureReturnsGitsMessage() throws {
        let repo = makeRepo()
        _ = try Git.createWorktree(name: "work", projectFolder: repo.path).get()
        // The branch already exists, so git refuses.
        switch Git.createWorktree(name: "work", projectFolder: repo.path) {
        case .success: XCTFail("expected a failure")
        case .failure(let failure): XCTAssertTrue(failure.message.contains("work"), failure.message)
        }
    }

    func testCurrentBranchOfMainCheckout() {
        XCTAssertEqual(Git.currentBranch(in: makeRepo().path), "main")
    }

    func testProjectKnowsWhetherItIsAGitRepository() {
        let repo = makeRepo()
        XCTAssertTrue(Project(folderPath: repo.path).isGitRepository)
        XCTAssertFalse(Project(folderPath: root.path).isGitRepository)
    }

    func testRepositoryRootOfAFolderInsideARepository() throws {
        let repo = makeRepo()
        let inner = repo.appendingPathComponent("packages/app", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        // git reports /private/var where the temporary folder says /var.
        let resolved = { (path: String?) in path.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } }
        XCTAssertEqual(resolved(Git.repositoryRoot(of: repo.path)), resolved(repo.path))
        XCTAssertEqual(resolved(Git.repositoryRoot(of: inner.path)), resolved(repo.path))
        XCTAssertNil(Git.repositoryRoot(of: root.path))
        XCTAssertEqual(Git.relativePath(of: inner.path, in: repo.path), "packages/app")
        XCTAssertEqual(Git.relativePath(of: repo.path, in: repo.path), "")
    }

    /// A stand-in login shell: a script that ignores its arguments.
    private func fakeShell(_ body: String) throws -> String {
        let url = root.appendingPathComponent("shell-\(UUID().uuidString).sh")
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    func testAgentCommandLookupUsesTheLoginShell() {
        XCTAssertEqual(AgentCommand.check("ls", shell: "/bin/sh"), .found)
        XCTAssertEqual(AgentCommand.check("workbench-no-such-command", shell: "/bin/sh"), .missing)
    }

    func testAgentCommandCheckThatTimesOutIsNotMissing() throws {
        let slow = try fakeShell("exec sleep 30")
        XCTAssertEqual(AgentCommand.check("claude", shell: slow, timeout: 0.5), .timedOut)
        XCTAssertEqual(AgentCommand.check("claude", shell: try fakeShell("exit 1"), timeout: 5), .missing)
    }
}
