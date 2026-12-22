import XCTest

@testable import Workbench

/// Spec "Current folder and branch" and "Checkout warnings".
final class CheckoutsTests: XCTestCase {
    private var root: URL!
    private let noGitHub = MergedPullRequests(token: { nil }, send: { _ in nil })

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkbenchCheckoutTests-\(UUID().uuidString)", isDirectory: true)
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

    private func makeRepo() -> URL {
        let folder = root.appendingPathComponent("app", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        git(["init", "-b", "main"], in: folder)
        git(["commit", "--allow-empty", "-m", "first"], in: folder)
        return folder
    }

    private func state(
        branch: String? = "developer-id-signing",
        main: Bool = true,
        count: Int = 0,
        merged: MergedPullRequest? = MergedPullRequest(
            number: 22,
            mergedAt: Date(timeIntervalSince1970: 1_764_331_200),
            headCommit: "a86fd59"
        ),
        path: String = "/Users/test/Projects/agent-workbench"
    ) -> CheckoutState {
        CheckoutState(
            path: path,
            branch: branch,
            isMainCheckout: main,
            uncommittedCount: count,
            defaultBranch: "main",
            merged: merged
        )
    }

    // MARK: Reading a checkout

    func testReadsTheMainCheckoutAndAWorktree() throws {
        let repo = makeRepo()
        try "x".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "y".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        let main = try XCTUnwrap(Checkouts.read(folder: repo.path, pullRequests: noGitHub))
        XCTAssertEqual(WorkTab.resolved(main.path), WorkTab.resolved(repo.path))
        XCTAssertTrue(main.isMainCheckout)
        XCTAssertEqual(main.branch, "main")
        XCTAssertEqual(main.uncommittedCount, 2)
        XCTAssertEqual(main.defaultBranch, "main")
        XCTAssertNil(main.merged)

        let worktree = try Git.createWorktree(name: "idea", projectFolder: repo.path).get()
        let sub = URL(fileURLWithPath: worktree.path).appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        // A subfolder reads as its checkout's top folder.
        let read = try XCTUnwrap(Checkouts.read(folder: sub.path, pullRequests: noGitHub))
        XCTAssertEqual(WorkTab.resolved(read.path), WorkTab.resolved(worktree.path))
        XCTAssertFalse(read.isMainCheckout)
        XCTAssertEqual(read.branch, "idea")
        XCTAssertEqual(read.folderKind, .worktree)
    }

    func testDetachedHeadHasNoBranchAndNoWarning() throws {
        let repo = makeRepo()
        git(["checkout", "--detach"], in: repo)
        let read = try XCTUnwrap(Checkouts.read(folder: repo.path, pullRequests: noGitHub))
        XCTAssertNil(read.branch)
        XCTAssertNil(state(branch: nil, count: 3).warning)
    }

    func testAFolderOutsideGitHasNoCheckout() {
        XCTAssertNil(Checkouts.read(folder: root.path, pullRequests: noGitHub))
    }

    // MARK: Warning states

    func testWarningStates() {
        XCTAssertEqual(state(count: 5).warning, .uncommittedFiles)
        XCTAssertEqual(state(main: false, count: 2).warning, .uncommittedFiles)
        XCTAssertEqual(state().warning, .mergedBranch)
        // A worktree on a merged branch with no files needs no warning.
        XCTAssertNil(state(main: false).warning)
        // A branch that has not merged: a pull request carries its commits.
        XCTAssertNil(state(count: 5, merged: nil).warning)
        XCTAssertNil(state(branch: "main", count: 5).warning)
    }

    func testFingerprintChangesWithTheState() {
        XCTAssertEqual(state(count: 5).fingerprint, state(count: 5).fingerprint)
        XCTAssertNotEqual(state(count: 5).fingerprint, state(count: 4).fingerprint)
        XCTAssertNotEqual(state(count: 5).fingerprint, state(branch: "other", count: 5).fingerprint)
    }

    // MARK: Text

    func testUncommittedFilesText() throws {
        let merged = state(count: 5)
        let date = CheckoutWarningText.mergeDate(merged.merged!.mergedAt, now: merged.merged!.mergedAt)
        let text = try XCTUnwrap(CheckoutWarningText(state: merged, agent: "Claude", now: merged.merged!.mergedAt))
        XCTAssertEqual(text.title, "5 uncommitted files could be lost")
        XCTAssertEqual(
            text.body,
            "The folder /Users/test/Projects/agent-workbench has 5 uncommitted files on developer-id-signing, "
                + "a branch that pull request #22 merged on \(date). Before you commit or switch branches here, "
                + "put them on a new branch, or discard them if the default branch (main) already has the changes."
        )
        XCTAssertEqual(
            text.prompt,
            "This checkout is on developer-id-signing, which pull request #22 merged, and has 5 uncommitted files. "
                + "List each file and whether the default branch (main) already has that change. "
                + "Propose what to do with each one, and wait for my answer before you change anything."
        )
        XCTAssertFalse(text.body.contains(", main,"), "the default branch's name goes in brackets")
    }

    func testOneFile() throws {
        let text = try XCTUnwrap(CheckoutWarningText(state: state(main: false, count: 1), agent: "Claude"))
        XCTAssertEqual(text.title, "1 uncommitted file could be lost")
        XCTAssertTrue(
            text.body.hasSuffix(
                "Before you commit or switch branches here, put it on a new branch, "
                    + "or discard it if the default branch (main) already has the change."
            )
        )
    }

    func testMergedBranchText() throws {
        let merged = state()
        let date = CheckoutWarningText.mergeDate(merged.merged!.mergedAt, now: merged.merged!.mergedAt)
        let withAgent = try XCTUnwrap(CheckoutWarningText(state: merged, agent: "Claude", now: merged.merged!.mergedAt))
        XCTAssertEqual(withAgent.title, "developer-id-signing has already merged")
        XCTAssertEqual(
            withAgent.body,
            "Pull request #22 merged it on \(date), so commits made in /Users/test/Projects/agent-workbench "
                + "only reach the default branch (main) through a new pull request. Fix with Claude pastes a prompt that asks "
                + "Claude to propose a move to a new worktree from the default branch (main)."
        )
        XCTAssertEqual(
            withAgent.prompt,
            "This checkout is on developer-id-signing, which pull request #22 merged. Propose how to move "
                + "this session’s work to a new worktree from the default branch (origin/main), and wait for my answer before "
                + "you change anything."
        )
        let noAgent = try XCTUnwrap(CheckoutWarningText(state: merged, agent: nil))
        XCTAssertTrue(
            noAgent.body.hasSuffix("Ask an agent to propose a move to a new worktree from the default branch (main).")
        )
    }

    func testMergeDateAddsTheYearOnlyForAnotherYear() {
        let date = Date(timeIntervalSince1970: 1_764_331_200)  // 28 November 2025
        let locale = Locale(identifier: "en_GB")
        XCTAssertEqual(CheckoutWarningText.mergeDate(date, now: date, locale: locale), "28 November")
        XCTAssertEqual(
            CheckoutWarningText.mergeDate(date, now: date.addingTimeInterval(400 * 86_400), locale: locale),
            "28 November 2025"
        )
    }

    func testAgentStartsWithTheMainCheckoutsFiles() throws {
        let off = state(branch: "perf/homepod-latency", count: 2, merged: nil, path: "/Users/test/Projects/AirBeam")
        XCTAssertEqual(
            CheckoutWarningText.agentPrompt("fix the bug", main: off, createsWorktree: false, remote: "origin"),
            "Before you start my task: this checkout is on perf/homepod-latency, a branch other than the default branch "
                + "(origin/main), and has 2 uncommitted files. Deal with these files first. List each file, propose what to do "
                + "with it, and wait for my answer. Do not start, plan or research my task until the files are dealt with. "
                + "When they are, start this task: fix the bug"
        )
        XCTAssertTrue(
            CheckoutWarningText.agentPrompt("", main: off, createsWorktree: false, remote: "origin").hasPrefix(
                "Before you start:"
            )
        )
        XCTAssertTrue(
            CheckoutWarningText.agentPrompt("x", main: state(count: 2), createsWorktree: false, remote: "origin")
                .contains("a branch that pull request #22 merged")
        )
        XCTAssertEqual(
            CheckoutWarningText.agentPrompt("fix the bug", main: off, createsWorktree: true, remote: "origin"),
            "Note: the main checkout at /Users/test/Projects/AirBeam has 2 uncommitted files on perf/homepod-latency, "
                + "which this worktree does not have. fix the bug"
        )
        XCTAssertEqual(CheckoutWarningText.agentPrompt("", main: off, createsWorktree: true, remote: "origin"), "")
        // The default branch, or no uncommitted files: the prompt is unchanged.
        XCTAssertEqual(
            CheckoutWarningText.agentPrompt(
                "x",
                main: state(branch: "main", count: 2),
                createsWorktree: false,
                remote: "origin"
            ),
            "x"
        )
        XCTAssertEqual(
            CheckoutWarningText.agentPrompt(
                "x",
                main: state(branch: "feature", merged: nil),
                createsWorktree: false,
                remote: "origin"
            ),
            "x"
        )

        let notice = try XCTUnwrap(CheckoutWarningText.newWork(main: off))
        XCTAssertEqual(notice.title, "Claude will start with 2 uncommitted files")
        XCTAssertEqual(
            notice.body,
            "The folder /Users/test/Projects/AirBeam has 2 uncommitted files on perf/homepod-latency, a branch "
                + "other than the default branch (main). Before your prompt, Claude is asked to propose what to do with each "
                + "file and to wait for your answer."
        )
        XCTAssertEqual(
            CheckoutWarningText.newWorktreeHint(main: off),
            "/Users/test/Projects/AirBeam keeps 2 uncommitted files on perf/homepod-latency. "
                + "The new worktree starts from the default branch (main) without them."
        )
    }

    // MARK: GitHub

    /// A repository with these remotes, and these `git config` entries.
    private func repo(remotes: [String: String], config: [String: String] = [:]) -> String {
        let folder = makeRepo()
        for (name, url) in remotes.sorted(by: { $0.key < $1.key }) {
            git(["remote", "add", name, url], in: folder)
        }
        for (key, value) in config { git(["config", key, value], in: folder) }
        return folder.path
    }

    /// The requests a fake GitHub received, and the tokens it was told to forget.
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var _requests: [URLRequest] = []
        private var _forgotten: [String] = []
        var requests: [URLRequest] { lock.withLock { _requests } }
        var forgotten: [String] { lock.withLock { _forgotten } }
        func record(_ request: URLRequest) { lock.withLock { _requests.append(request) } }
        func forget(_ token: String) { lock.withLock { _forgotten.append(token) } }
    }

    private static let mergedJSON = Data(
        #"{"data":{"repository":{"pullRequests":{"nodes":[{"number":22,"mergedAt":"2025-11-28T22:05:11Z","headRefOid":"abc123"}]}}}}"#
            .utf8
    )

    private func gitHub(
        _ calls: Calls,
        token: String? = "gho_used",
        status: Int = 200,
        data: Data = mergedJSON
    ) -> MergedPullRequests {
        MergedPullRequests(
            token: { token },
            send: { request in
                calls.record(request)
                return (status, data)
            },
            unauthorized: { calls.forget($0) }
        )
    }

    func testParsesRemoteURLs() {
        let repo = GitHubRepository(owner: "octo", name: "hello")
        for url in [
            "https://github.com/octo/hello.git", "https://github.com/octo/hello",
            "git@github.com:octo/hello.git", "ssh://git@github.com/octo/hello.git",
        ] {
            XCTAssertEqual(GitHubRepository.parse(remoteURL: url), repo, url)
        }
        XCTAssertNil(GitHubRepository.parse(remoteURL: "https://gitlab.com/octo/hello.git"))
        XCTAssertNil(GitHubRepository.parse(remoteURL: "https://github.com/octo"))
    }

    func testResolvePrefersUpstreamOverOrigin() {
        let path = repo(remotes: [
            "origin": "https://github.com/fork/hello.git", "upstream": "git@github.com:octo/hello.git",
        ])
        XCTAssertEqual(GitHubRepository.resolve(in: path), GitHubRepository(owner: "octo", name: "hello"))
    }

    func testResolveFollowsGhResolved() {
        let base = repo(
            remotes: ["origin": "https://github.com/fork/hello.git", "upstream": "https://github.com/octo/hello.git"],
            config: ["remote.origin.gh-resolved": "base"]
        )
        XCTAssertEqual(GitHubRepository.resolve(in: base), GitHubRepository(owner: "fork", name: "hello"))
        try? FileManager.default.removeItem(at: root.appendingPathComponent("app"))
        let named = repo(
            remotes: ["origin": "https://github.com/fork/hello.git", "upstream": "https://github.com/octo/hello.git"],
            config: ["remote.upstream.gh-resolved": "other/repo"]
        )
        XCTAssertEqual(GitHubRepository.resolve(in: named), GitHubRepository(owner: "other", name: "repo"))
    }

    func testOtherHostIsNotAnswered() {
        let calls = Calls()
        let pullRequests = gitHub(calls)
        let path = repo(remotes: ["origin": "https://gitlab.com/octo/hello.git"])
        let result = pullRequests.lookup(branch: "feature", repository: path)
        XCTAssertNil(result.pullRequest)
        XCTAssertFalse(result.answered)
        XCTAssertTrue(calls.requests.isEmpty)
        XCTAssertEqual(pullRequests.access, .unknown)
    }

    func testNoTokenIsSignedOut() {
        let calls = Calls()
        let pullRequests = gitHub(calls, token: nil)
        let path = repo(remotes: ["origin": "https://github.com/octo/hello.git"])
        let result = pullRequests.lookup(branch: "feature", repository: path)
        XCTAssertNil(result.pullRequest)
        XCTAssertFalse(result.answered)
        XCTAssertEqual(pullRequests.access, .signedOut)
        XCTAssertTrue(calls.requests.isEmpty)
    }

    func testAKeychainErrorIsNotAnswered() {
        // A refused Keychain prompt or a locked keychain says nothing about the sign-in.
        let calls = Calls()
        let pullRequests = MergedPullRequests(
            token: { throw GitHubAccount.KeychainError(status: errSecInteractionNotAllowed) },
            send: {
                calls.record($0)
                return (200, Self.mergedJSON)
            }
        )
        let path = repo(remotes: ["origin": "https://github.com/octo/hello.git"])
        XCTAssertFalse(pullRequests.lookup(branch: "feature", repository: path).answered)
        XCTAssertEqual(pullRequests.access, .unknown)
        XCTAssertTrue(calls.requests.isEmpty)
    }

    func testAModelMadeInCodeAsksGitHubNothingAtLaunch() {
        XCTAssertFalse(AppInitialState(store: ProjectStore()).refreshesGitHubUser)
    }

    func testWithNoGitHubNothingMerges() {
        XCTAssertEqual(noGitHub.access, .unknown, "nothing is known before the first ask")
        XCTAssertNil(noGitHub.merged(branch: "developer-id-signing", repository: makeRepo().path))
    }

    func testAnswerFromGraphQL() throws {
        let found = MergedPullRequests.answer(status: 200, data: Self.mergedJSON)
        XCTAssertEqual(found.pullRequest?.number, 22)
        XCTAssertEqual(found.pullRequest?.headCommit, "abc123")
        XCTAssertEqual(found.pullRequest?.mergedAt, ISO8601DateFormatter().date(from: "2025-11-28T22:05:11Z"))
        XCTAssertTrue(found.answered)
        XCTAssertEqual(found.access, .ready)

        let none = MergedPullRequests.answer(
            status: 200,
            data: Data(#"{"data":{"repository":{"pullRequests":{"nodes":[]}}}}"#.utf8)
        )
        XCTAssertNil(none.pullRequest)
        XCTAssertTrue(none.answered)
        XCTAssertEqual(none.access, .ready)

        let refused = MergedPullRequests.answer(status: 401, data: Data())
        XCTAssertFalse(refused.answered)
        XCTAssertEqual(refused.access, .signedOut)

        let other = MergedPullRequests.answer(status: 502, data: Data())
        XCTAssertFalse(other.answered)
        XCTAssertNil(other.access)

        let garbage = MergedPullRequests.answer(status: 200, data: Data("not json".utf8))
        XCTAssertFalse(garbage.answered)
        XCTAssertNil(garbage.access)
    }

    func testGraphQLErrorsAreNotAnswered() {
        // An organization that restricts OAuth apps answers 200 with errors and no repository.
        let data = Data(#"{"data":{"repository":null},"errors":[{"type":"FORBIDDEN","message":"restricted"}]}"#.utf8)
        let result = MergedPullRequests.answer(status: 200, data: data)
        XCTAssertFalse(result.answered)
        XCTAssertNil(result.access)
    }

    func testUnauthorizedDeletesOnlyTheTokenItUsed() {
        let calls = Calls()
        let pullRequests = gitHub(calls, status: 401, data: Data())
        let path = repo(remotes: ["origin": "https://github.com/octo/hello.git"])
        XCTAssertFalse(pullRequests.lookup(branch: "feature", repository: path).answered)
        XCTAssertEqual(calls.forgotten, ["gho_used"])
        XCTAssertEqual(pullRequests.access, .signedOut)
    }

    func testRequestBody() throws {
        let calls = Calls()
        let pullRequests = gitHub(calls)
        let path = repo(remotes: ["origin": "git@github.com:octo/hello.git"])
        let found = pullRequests.lookup(branch: "feature-x", repository: path)
        XCTAssertEqual(found.pullRequest?.number, 22)
        XCTAssertTrue(found.answered)
        XCTAssertEqual(pullRequests.access, .ready)
        let request = try XCTUnwrap(calls.requests.first)
        XCTAssertEqual(calls.requests.count, 1)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://api.github.com/graphql")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "bearer gho_used")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Workbench")
        let body = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any]
        )
        XCTAssertEqual(
            body["variables"] as? [String: String],
            ["owner": "octo", "name": "hello", "branch": "feature-x"]
        )
        XCTAssertTrue((body["query"] as? String)?.contains("states: MERGED") == true)
    }

    func testResetForgetsAnswers() {
        let calls = Calls()
        let pullRequests = gitHub(calls)
        let path = repo(remotes: ["origin": "https://github.com/octo/hello.git"])
        XCTAssertNotNil(pullRequests.merged(branch: "feature", repository: path))
        XCTAssertNotNil(pullRequests.merged(branch: "feature", repository: path))
        XCTAssertEqual(calls.requests.count, 1, "a found pull request is kept")
        pullRequests.reset()
        XCTAssertEqual(pullRequests.access, .unknown)
        XCTAssertNotNil(pullRequests.merged(branch: "feature", repository: path))
        XCTAssertEqual(calls.requests.count, 2)
    }

    func testGitHubNotice() throws {
        XCTAssertNil(CheckoutWarningText.gitHub(.unknown))
        XCTAssertNil(CheckoutWarningText.gitHub(.ready))
        let signedOut = try XCTUnwrap(CheckoutWarningText.gitHub(.signedOut))
        XCTAssertEqual(signedOut.title, "Workbench can't warn about merged branches")
        XCTAssertEqual(
            signedOut.body,
            "Workbench asks GitHub which pull request merged each branch. Without a sign-in, it compares commits with git, which can miss a merge."
        )
        XCTAssertTrue(signedOut.signIn)
    }

    @MainActor
    func testGitHubNoticeInATabHeader() {
        var initial = AppInitialState(store: ProjectStore())
        initial.persistsStore = false
        initial.checkoutStates = [
            "/repo": state(branch: "feature-x", merged: nil, path: "/repo"),
            "/main": state(branch: "main", merged: nil, path: "/main"),
        ]
        let model = AppModel(initial: initial)
        let feature = WorkTab(name: "a", folderPath: "/repo", branch: "feature-x", agent: .claude, kind: .worktree)
        let onDefault = WorkTab(name: "b", folderPath: "/main", branch: "main", agent: .claude, kind: .mainCheckout)
        XCTAssertNil(model.gitHubNotice(for: feature), "nothing is known about GitHub yet")
        model.gitHubAccess = .signedOut
        XCTAssertNotNil(model.gitHubNotice(for: feature))
        XCTAssertNil(model.gitHubNotice(for: onDefault), "the default branch never has a merge warning")
        model.dismissGitHubNotice(tabID: feature.id)
        XCTAssertNil(model.gitHubNotice(for: feature))
    }

    @MainActor
    func testATerminalFolderOutsideTheProjectIsNotReadWithGit() {
        let repo = makeRepo()
        let tab = WorkTab(name: "t", folderPath: repo.path, branch: "main", agent: .terminal, kind: .mainCheckout)
        var initial = AppInitialState(store: ProjectStore(projects: [Project(folderPath: repo.path, tabs: [tab])]))
        initial.persistsStore = false
        let model = AppModel(initial: initial)
        XCTAssertTrue(model.readsGit(repo.path, tab: tab))
        XCTAssertTrue(model.readsGit(repo.appendingPathComponent(".worktree/idea").path, tab: tab))
        XCTAssertFalse(model.readsGit(root.appendingPathComponent("elsewhere").path, tab: tab))
    }

    // MARK: Markdown tabs

    @MainActor
    private func markdownModel(folder: String) -> (AppModel, WorkTab) {
        let tab = WorkTab(name: "plan.md", folderPath: folder, agent: .terminal, markdownFile: folder + "/plan.md")
        var initial = AppInitialState(store: ProjectStore(projects: [Project(folderPath: folder, tabs: [tab])]))
        initial.persistsStore = false
        return (AppModel(initial: initial), tab)
    }

    @MainActor
    func testAMarkdownTabIsInTheDocumentPhase() {
        let (model, tab) = markdownModel(folder: makeRepo().path)
        XCTAssertEqual(model.phase(of: tab), .document)
        XCTAssertFalse(model.showsTerminal(tab))
    }

    @MainActor
    func testAMarkdownTabsFolderIsNotReadWithGit() {
        let repo = makeRepo()
        let (model, tab) = markdownModel(folder: repo.path)
        XCTAssertFalse(model.readsGit(repo.path, tab: tab))
    }

    @MainActor
    func testStartStartsNoTerminalForAMarkdownTab() {
        let (model, tab) = markdownModel(folder: makeRepo().path)
        model.start()
        XCTAssertNil(model.surfaces[tab.id])
    }

    /// Two projects in real folders, each with a terminal tab, the first selected.
    @MainActor
    private func twoProjects() -> (AppModel, [Project]) {
        let folders = ["one", "two"].map { root.appendingPathComponent($0).path }
        for folder in folders {
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        let projects = folders.map {
            Project(folderPath: $0, tabs: [WorkTab(name: "t", folderPath: $0, agent: .terminal)])
        }
        var initial = AppInitialState(store: ProjectStore(projects: projects, selectedProjectID: projects[0].id))
        initial.persistsStore = false
        return (AppModel(initial: initial), projects)
    }

    @MainActor
    func testClosingAMarkdownTabChecksTheProjectThatHoldsItsFile() throws {
        let (model, projects) = twoProjects()
        let file = projects[1].folderPath + "/notes.md"
        try Data("# Notes\n".utf8).write(to: URL(fileURLWithPath: file))
        model.openMarkdown(file: URL(fileURLWithPath: file), fromTab: projects[0].tabs[0].id)
        let tab = try XCTUnwrap(model.store.projects[0].tabs.first(where: \.isMarkdown))
        XCTAssertEqual(model.cleanupProject(forTab: tab.id)?.id, projects[1].id)
        XCTAssertEqual(model.cleanupProject(forTab: projects[0].tabs[0].id)?.id, projects[0].id)
    }

    @MainActor
    func testAMarkdownTabCannotBeRenamed() {
        let (model, projects) = twoProjects()
        model.beginRename(tabID: projects[0].tabs[0].id)
        XCTAssertEqual(model.renamingTabID, projects[0].tabs[0].id)
        model.cancelRename()

        model.openMarkdown(file: URL(fileURLWithPath: projects[0].folderPath + "/a.md"), fromTab: nil)
        XCTAssertFalse(model.canRenameActiveTab)
        model.renameActiveTab()
        XCTAssertNil(model.renamingTabID)
    }

    @MainActor
    func testAMarkdownLinkOpensATabInTheClickedTabsProject() {
        let (model, projects) = twoProjects()
        model.openMarkdown(
            file: URL(fileURLWithPath: projects[0].folderPath + "/a.md"),
            fromTab: projects[1].tabs[0].id
        )
        XCTAssertEqual(model.store.selectedProjectID, projects[1].id)
        XCTAssertEqual(model.store.selectedProject?.selectedTab?.name, "a.md")
        XCTAssertEqual(model.store.projects[0].tabs.count, 1)
    }

    @MainActor
    func testAMarkdownFileFromFinderOpensInTheContainingProject() {
        let (model, projects) = twoProjects()
        model.openMarkdown(file: URL(fileURLWithPath: projects[1].folderPath + "/docs/b.md"), fromTab: nil)
        XCTAssertEqual(model.store.selectedProjectID, projects[1].id)
        XCTAssertEqual(model.store.selectedProject?.selectedTab?.markdownFile, projects[1].folderPath + "/docs/b.md")
    }

    @MainActor
    func testAMarkdownFileOutsideEveryProjectOpensInTheSelectedProject() {
        let (model, projects) = twoProjects()
        model.openMarkdown(file: URL(fileURLWithPath: "/tmp/elsewhere/c.md"), fromTab: nil)
        XCTAssertEqual(model.store.selectedProjectID, projects[0].id)
        XCTAssertEqual(model.store.selectedProject?.selectedTab?.name, "c.md")
    }

    @MainActor
    func testAMarkdownFileWithNoProjectAddsItsFolderAsAProject() {
        var initial = AppInitialState(store: ProjectStore())
        initial.persistsStore = false
        let model = AppModel(initial: initial)
        model.openMarkdown(file: URL(fileURLWithPath: "/tmp/notes/plan.md"), fromTab: nil)
        XCTAssertEqual(model.store.projects.map(\.folderPath), ["/tmp/notes"])
        XCTAssertEqual(model.store.selectedProjectID, model.store.projects[0].id)
        XCTAssertEqual(model.store.selectedProject?.selectedTab?.markdownFile, "/tmp/notes/plan.md")
    }

    /// A downloaded folder's own git configuration can name a command that `git status` runs.
    @MainActor
    func testOpeningAMarkdownFileRunsNoCommandFromItsFoldersGitConfiguration() async throws {
        let folder = root.appendingPathComponent("downloaded")
        let ran = root.appendingPathComponent("ran")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("# Read me\n".utf8).write(to: folder.appendingPathComponent("README.md"))
        XCTAssertTrue(Git.run(["init", "-b", "main"], in: folder.path).succeeded)
        XCTAssertTrue(Git.run(["config", "core.fsmonitor", "touch '\(ran.path)'; false"], in: folder.path).succeeded)

        var initial = AppInitialState(store: ProjectStore())
        initial.persistsStore = false
        let model = AppModel(initial: initial)
        model.openMarkdown(file: folder.appendingPathComponent("README.md"), fromTab: nil)
        let project = try XCTUnwrap(model.store.selectedProject)
        let saved = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(saved.addedByFile, true)
        model.select(projectID: project.id)
        model.refreshClosedWork(of: project.id)
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ran.path))

        // Adding the folder by hand is the person's own choice, and git then reads it.
        model.addProject(folderPath: folder.path)
        model.refreshCheckouts(ofProject: project.id)
        for _ in 0..<50 where !FileManager.default.fileExists(atPath: ran.path) {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: ran.path))
    }

    /// A partial clone's configuration names the command that fetches a missing commit.
    func testLookingForACommitRunsNoFetchCommand() throws {
        let folder = root.appendingPathComponent("partial")
        let ran = root.appendingPathComponent("fetched")
        let command = root.appendingPathComponent("upload-pack.sh")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("#!/bin/sh\ntouch '\(ran.path)'\n".utf8).write(to: command)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: command.path)
        XCTAssertTrue(Git.run(["init", "-b", "main"], in: folder.path).succeeded)
        XCTAssertFalse(Git.hasCommits(in: folder.path))
        for (key, value) in [
            ("core.repositoryformatversion", "1"), ("extensions.partialClone", "origin"),
            ("remote.origin.url", root.path), ("remote.origin.promisor", "true"),
            ("remote.origin.uploadpack", command.path),
        ] {
            XCTAssertTrue(Git.run(["config", key, value], in: folder.path).succeeded)
        }
        try Data((String(repeating: "1", count: 40) + "\n").utf8)
            .write(to: folder.appendingPathComponent(".git/refs/heads/main"))
        _ = Git.hasCommits(in: folder.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ran.path))
        // The configuration does run the command once git reads the commit.
        _ = Git.run(["cat-file", "-e", "HEAD^{commit}"], in: folder.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ran.path))
    }

    @MainActor
    func testALinkInADocumentToAnotherMarkdownFileOpensIt() throws {
        let (model, projects) = twoProjects()
        let docs = URL(fileURLWithPath: projects[0].folderPath).appendingPathComponent("docs")
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        for name in ["a.md", "b.md"] { try Data("# \(name)\n".utf8).write(to: docs.appendingPathComponent(name)) }
        model.openMarkdown(file: docs.appendingPathComponent("a.md"), fromTab: nil)
        let a = try XCTUnwrap(model.store.selectedProject?.selectedTab)
        model.openDocumentLink(docs.appendingPathComponent("b.md"), fromTab: a.id)
        XCTAssertEqual(model.store.selectedProject?.selectedTab?.name, "b.md")
        XCTAssertEqual(model.store.selectedProject?.tabs.count, 3)
    }

    @MainActor
    func testAChangedMarkdownFileIncreasesItsTabsVersion() async throws {
        let (model, projects) = twoProjects()
        let file = URL(fileURLWithPath: projects[0].folderPath).appendingPathComponent("live.md")
        try Data("# One\n".utf8).write(to: file)
        model.openMarkdown(file: file, fromTab: nil)
        let tab = try XCTUnwrap(model.store.selectedProject?.selectedTab)
        try await Task.sleep(for: .milliseconds(300))
        try Data("# Two\n".utf8).write(to: file)
        for _ in 0..<50 where (model.markdownVersions[tab.id] ?? 0) == 0 {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertGreaterThan(model.markdownVersions[tab.id] ?? 0, 0)
        model.closeTab(tabID: tab.id)
        XCTAssertNil(model.markdownVersions[tab.id])
    }

    // MARK: Current folder

    func testHookMessageCarriesTheCurrentFolder() throws {
        let tab = UUID()
        let message = try XCTUnwrap(
            HookMessage(Data("\(tab.uuidString) 4242 claude\n{\"hook_event_name\":\"Stop\",\"cwd\":\"/tmp/wt\"}".utf8))
        )
        XCTAssertEqual(message.cwd, "/tmp/wt")
        let none = try XCTUnwrap(
            HookMessage(Data("\(tab.uuidString) 4242 claude\n{\"hook_event_name\":\"Stop\"}".utf8))
        )
        XCTAssertNil(none.cwd)
    }

    func testTabShowsWhereItWorksNow() {
        var tab = WorkTab(name: "fix", folderPath: "/repo", branch: "main", agent: .claude, kind: .mainCheckout)
        XCTAssertEqual(tab.liveFolderPath, "/repo")
        XCTAssertEqual(tab.liveBranch, "main")
        XCTAssertNil(tab.movedFrom)
        tab.currentBranch = "dmg-installer"
        XCTAssertEqual(tab.liveBranch, "dmg-installer", "a git switch in the same folder changes the branch")
        XCTAssertNil(tab.movedFrom)
        tab.currentFolderPath = "/repo/.worktree/idea"
        tab.currentKind = .worktree
        XCTAssertEqual(tab.liveFolderPath, "/repo/.worktree/idea")
        XCTAssertEqual(tab.liveKind, .worktree)
        XCTAssertEqual(tab.movedFrom, "/repo")
    }

    func testOldTabsAndClosedTabsDecode() throws {
        let tab = try JSONDecoder().decode(
            WorkTab.self,
            from: Data(#"{"id":"\#(UUID().uuidString)","name":"a","agent":"claude"}"#.utf8)
        )
        XCTAssertNil(tab.currentFolderPath)
        let closed = try JSONDecoder().decode(
            ClosedTab.self,
            from: Data(#"{"name":"a","folderPath":"/repo","kind":"mainCheckout","sessionID":"s"}"#.utf8)
        )
        XCTAssertNil(closed.lastFolderPath)
    }

    @MainActor
    func testFolderFromShellReport() {
        XCTAssertEqual(
            AppModel.folderPath(fromWorkingDirectory: "file://host/Users/test/Projects/app"),
            "/Users/test/Projects/app"
        )
        XCTAssertEqual(
            AppModel.folderPath(fromWorkingDirectory: "/Users/test/Projects/app"),
            "/Users/test/Projects/app"
        )
    }
}
