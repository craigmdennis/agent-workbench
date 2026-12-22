#if DEBUG
import Foundation

/// Each state in `states.md` opens with `-state <ID>`. The argument is read
/// through `UserDefaults` (macOS parses `-state S3` launch arguments into the
/// `state` key). Debug builds only; the fixtures and the argument are absent
/// from Release.
enum Fixture: String, CaseIterable {
    case s1, s2, s3, s4, s5, s6, s7, s8, s9, s10, s11, s12, s13, s14, s15, s16, s17, s18
    case c1, c2, c3, c4, c5, c8, c9, c10, c11
    case a1, a2, a3, a4, a5, a6, n1, n2, n3, n4, e1
    case m1
    case md1
    case f1, f2, f3, f4, f5, f6, f7
    case g1, g2, g3

    static func fromLaunchArguments() -> Fixture? {
        guard let state = UserDefaults.standard.string(forKey: "state") else { return nil }
        return Fixture(rawValue: state.lowercased())
    }
}

/// Builds the `AppInitialState` for each fixture, using repositories created in
/// a dedicated temporary directory (no real data from this Mac). The folder is
/// emptied at each launch, so worktrees from an earlier launch never collide.
enum FixtureFactory {
    static let root: URL = {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkbenchFixtures", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    /// A shell command that stays running, so the tab shows a running terminal without a real agent.
    private static let stayingCommand = "/bin/sh -c 'echo \"Fixture: a terminal that keeps running.\"; exec cat'"

    static func makeInitialState(for fixture: Fixture) -> AppInitialState {
        var initial = AppInitialState(store: ProjectStore(), persistsStore: false)
        initial.sessions = sessions
        // Never the user's Codex hooks file, and no permission prompt but N4's.
        initial.codexHooksURL = codexHooksURL
        initial.asksNotificationPermission = fixture == .n4
        let repo = makeRepository("alpha", origin: .reachable)

        switch fixture {
        case .s1:
            // A project from slice 1: no tabs yet.
            initial.store = store(project(repo))

        case .s2:
            let tab = WorkTab()
            initial.store = store(project(repo, tabs: [tab]))
            initial.drafts[tab.id] = NewWorkDraft(prompt: "Add a steer button that sends text into the running turn")

        case .s3:
            let notes = makeFolder("notes")
            let tab = WorkTab()
            initial.store = store(project(notes, tabs: [tab]))
            initial.drafts[tab.id] = NewWorkDraft(prompt: "Rename the invoices")

        case .s4:
            let main = WorkTab(
                name: "fix-sidebar",
                folderPath: repo.path,
                branch: "main",
                agent: .terminal,
                kind: .mainCheckout
            )
            let new = WorkTab()
            initial.store = store(project(repo, tabs: [main, new], selected: new.id))
            initial.drafts[new.id] = NewWorkDraft(prompt: "Fix the sidebar", createWorktree: false)

        case .s5:
            let tab = WorkTab(name: "add-steer-button", agent: .claude)
            initial.store = store(project(repo, tabs: [tab]))
            initial.phases[tab.id] = .launching(.worktree)
            initial.drafts[tab.id] = NewWorkDraft(prompt: "Add steer button")

        case .s6:
            let tab = worktreeTab("add-steer-button", agent: .terminal, repo: repo)
            initial.store = store(project(repo, tabs: [tab]))

        case .s7:
            let tab = worktreeTab("add-steer-button", agent: .claude, repo: repo)
            initial.store = store(project(repo, tabs: [tab]))
            initial.commands[tab.id] = stayingCommand

        case .s8:
            let one = worktreeTab("add-steer-button", agent: .claude, repo: repo)
            let two = worktreeTab("fix-sidebar", agent: .terminal, repo: repo)
            let three = WorkTab(
                name: "claude-1",
                folderPath: repo.path,
                branch: "main",
                agent: .claude,
                kind: .mainCheckout
            )
            initial.store = store(project(repo, tabs: [one, two, three], selected: two.id))
            initial.commands[one.id] = stayingCommand

        case .s9:
            let long = [
                "refactor-the-whole-notification-pipeline-before-release",
                "add-a-steer-button-that-sends-text-into-the-running-turn",
                "investigate-why-the-pending-steer-goes-to-the-back-of-the-queue",
            ]
            let tabs = long.map { worktreeTab($0, agent: .terminal, repo: repo) }
            initial.store = store(project(repo, tabs: tabs + [WorkTab(), WorkTab(), WorkTab()], selected: tabs[1].id))

        case .s10:
            let tab = worktreeTab("add-steer-button", agent: .terminal, repo: repo)
            initial.store = store(project(repo, tabs: [tab]))
            initial.renamingTab = tab.id

        case .s11:
            let tab = worktreeTab("add-steer-button", agent: .claude, repo: repo)
            initial.store = store(project(repo, tabs: [tab]))
            initial.commands[tab.id] = stayingCommand
            initial.closeAlertTab = tab.id

        case .s12:
            let tab = worktreeTab("add-steer-button", agent: .terminal, repo: repo)
            initial.store = store(project(repo, tabs: [tab]))
            initial.commands[tab.id] = "/bin/sh -c 'echo hello from Workbench'"

        case .s13:
            let tab = WorkTab()
            initial.store = store(project(repo, tabs: [tab]))
            initial.drafts[tab.id] = NewWorkDraft(prompt: "Add steer button")
            initial.drafts[tab.id]?.createWorktree = false
            initial.launchErrors[tab.id] = GitFailure(
                message: "fatal: '\(root.path)/alpha/.worktree/add-steer-button' already exists"
            )

        case .s14:
            let unreachable = makeRepository("beta", origin: .unreachable)
            let tab = worktreeTab("add-steer-button", agent: .terminal, repo: unreachable)
            initial.store = store(project(unreachable, tabs: [tab]))
            initial.fetchWarnings[tab.id] = FetchWarning(remote: Git.remote, defaultBranch: "main")

        case .s15:
            let tab = worktreeTab("add-steer-button", agent: .claude, repo: repo)
            initial.store = store(project(repo, tabs: [tab]))
            initial.phases[tab.id] = .commandNotFound("claude")

        case .s16:
            // As after a relaunch: tabs in order, the second selected, each in a new shell; Claude does not restart.
            let one = worktreeTab("add-steer-button", agent: .claude, repo: repo)
            let two = worktreeTab("fix-sidebar", agent: .terminal, repo: repo)
            let three = WorkTab(
                name: "claude-1",
                folderPath: repo.path,
                branch: "main",
                agent: .claude,
                kind: .mainCheckout
            )
            initial.store = store(project(repo, tabs: [one, two, three], selected: two.id))

        case .s18:
            // A tab running a long command, so Quit (Command-Q) shows the alert.
            let tab = worktreeTab("add-steer-button", agent: .terminal, repo: repo)
            initial.store = store(project(repo, tabs: [tab]))
            initial.commands[tab.id] = "/bin/sh -c 'sleep 600'"

        case .s17:
            let gone = root.appendingPathComponent("alpha/.worktree/removed-outside-workbench").path
            let tab = WorkTab(
                name: "removed-outside-workbench",
                folderPath: gone,
                branch: "removed-outside-workbench",
                agent: .terminal,
                kind: .worktree
            )
            initial.store = store(project(repo, tabs: [tab]))

        // MARK: Closed work

        case .c1:
            initial.store = store(project(repo, tabs: [WorkTab()]))

        case .c2, .c5, .c8, .c9:
            let closed = makeClosedWork(in: repo)
            let open = worktreeTab("open-work", agent: .terminal, repo: repo)
            let new = WorkTab()
            initial.store = store(
                project(repo, tabs: [open, new], selected: new.id, closedTabs: [closed.mainCheckout])
            )
            initial.commands[open.id] = stayingCommand
            switch fixture {
            case .c5:
                // After Remove on the fix-sidebar row: it stays on disk, off the list.
                initial.store.projects[0].removedWork = ["branch:fix-sidebar"]
            case .c8:
                initial.closedWorkMessages["branch:add-steer-button"] = .resumeFailed(closed.steerSession)
            case .c9:
                let gone = worktreeTab("old-experiment", agent: .terminal, repo: repo).folderPath ?? ""
                commit("Try a new queue", in: URL(fileURLWithPath: gone), daysAgo: 8)
                try? FileManager.default.removeItem(atPath: gone)
            default:
                break
            }

        case .c3:
            // As after Resume on the add-steer-button row: a Claude tab named after the row.
            let closed = makeClosedWork(in: repo)
            let resumed = WorkTab(
                name: "add-steer-button",
                folderPath: closed.steerFolder,
                branch: "add-steer-button",
                agent: .claude,
                kind: .worktree,
                sessionID: closed.steerSession
            )
            initial.store = store(project(repo, tabs: [resumed, WorkTab()], closedTabs: [closed.mainCheckout]))
            initial.commands[resumed.id] =
                "/bin/sh -c 'echo \"Fixture: claude --resume \(closed.steerSession)\"; exec cat'"

        case .c4:
            // One branch row creating its worktree, one that could not.
            _ = makeClosedWork(in: repo)
            branch("spike/old-idea", commit: "Sketch the old idea", in: repo, daysAgo: 9)
            let blocked = WorkNaming.worktreePath(repositoryRoot: repo.path, name: "spike-old-idea")
            try? FileManager.default.createDirectory(atPath: blocked, withIntermediateDirectories: true)
            FileManager.default.createFile(
                atPath: (blocked as NSString).appendingPathComponent("notes.txt"),
                contents: Data()
            )
            if case .failure(let failure) = ClosedWork.addWorktree(branch: "spike/old-idea", root: repo.path) {
                initial.closedWorkMessages["branch:spike/old-idea"] = .worktreeFailed(failure.message)
            }
            initial.closedWorkMessages["branch:feature/approval-copy"] = .creatingWorktree
            initial.store = store(project(repo, tabs: [WorkTab()]))

        case .c10:
            // As after a relaunch: each Claude tab in a new shell. The first
            // has its session file and offers Resume; the second's is gone.
            let closed = makeClosedWork(in: repo)
            let one = WorkTab(
                name: "add-steer-button",
                folderPath: closed.steerFolder,
                branch: "add-steer-button",
                agent: .claude,
                kind: .worktree,
                sessionID: closed.steerSession
            )
            let two = worktreeTab("session-gone", agent: .claude, repo: repo)
            initial.store = store(project(repo, tabs: [one, withSession(two, UUID().uuidString.lowercased())]))

        case .c11:
            let id = UUID().uuidString.lowercased()
            writeSession(id, in: repo.path, prompt: "Draft release notes for the steer and queue work", daysAgo: 0)
            let tab = WorkTab(
                name: "release-notes",
                folderPath: repo.path,
                branch: "main",
                agent: .claude,
                kind: .mainCheckout,
                sessionID: id
            )
            initial.store = store(project(repo, tabs: [tab]))
            initial.commands[tab.id] = stayingCommand
            initial.closeAlertTab = tab.id

        // MARK: Agent status

        case .a1, .a2, .a3, .a5:
            let activity: AgentActivity =
                switch fixture {
                case .a2: .yourTurn
                case .a3: .needsYou
                default: .working
                }
            let tab = agentTab("add-steer-button", .claude, activity, repo: repo, into: &initial)
            initial.store = store(project(repo, tabs: [tab]))
            initial.stillArcs = fixture == .a5

        case .a4:
            // A plain terminal: no agent, no status. A `claude` or `codex` typed here shows its status.
            let tab = worktreeTab("add-steer-button", agent: .terminal, repo: repo)
            initial.store = store(project(repo, tabs: [tab]))

        case .a6:
            // Two arcs out of step, a ring with the loop symbol, the selected tab's blue dot over the accent line, and a terminal.
            let one = agentTab("add-steer-button", .claude, .working, since: 0.2, repo: repo, into: &initial)
            let two = agentTab("fix-sidebar", .codex, .working, since: 0.55, repo: repo, into: &initial)
            let three = agentTab("release-notes", .claude, .yourTurn, repo: repo, into: &initial)
            // Between a loop's runs: the ring and the loop symbol.
            initial.agentStatus[three.id]?.loopJobs = ["fixture"]
            let four = agentTab("approval-copy", .claude, .needsYou, repo: repo, into: &initial)
            let five = worktreeTab("terminal", agent: .terminal, repo: repo)
            initial.store = store(project(repo, tabs: [one, two, three, four, five], selected: four.id))

        case .n1:
            // Switch to another app: in 5 seconds the turn ends and N1 arrives.
            let tab = agentTab("add-steer-button", .claude, .working, repo: repo, into: &initial)
            initial.store = store(project(repo, tabs: [tab]))
            initial.scheduledSignals = [
                ScheduledSignal(
                    tabID: tab.id,
                    signal: .turnEnded(
                        lastMessage:
                            "Added the steer button and its tests.\n\n**All 14 tests pass**, and `swift build` has no warnings."
                    )
                )
            ]

        case .n2:
            // The working tab is not the selected one: N2 arrives in 5 seconds, also while Workbench is in front.
            let working = agentTab("add-steer-button", .claude, .working, repo: repo, into: &initial)
            let other = agentTab("fix-sidebar", .claude, .yourTurn, repo: repo, into: &initial)
            initial.store = store(project(repo, tabs: [working, other], selected: other.id))
            initial.scheduledSignals = [
                ScheduledSignal(tabID: working.id, signal: .needsPermission(tool: "Bash", requester: nil))
            ]

        case .n3:
            // Two notifications in 5 seconds: one opens its tab, one names a tab gone since a relaunch.
            let asking = agentTab("release-notes", .claude, .working, repo: repo, into: &initial)
            let other = agentTab("fix-sidebar", .claude, .yourTurn, repo: repo, into: &initial)
            initial.store = store(project(repo, tabs: [asking, other], selected: other.id))
            initial.scheduledSignals = [
                ScheduledSignal(
                    tabID: asking.id,
                    signal: .needsAnswer(
                        message: "Which branch should the release notes cover?",
                        requester: nil
                    )
                )
            ]
            initial.scheduledNotifications = [
                AgentNotification(
                    .turnEnded(lastMessage: nil),
                    tabID: UUID(),
                    tabName: "old-experiment",
                    projectName: "alpha",
                    agent: .claude
                )
            ]

        case .n4:
            // An agent starts in a tab: macOS asks for permission, if it has not asked Workbench Beta before.
            let tab = agentTab("add-steer-button", .claude, .working, repo: repo, into: &initial)
            initial.store = store(project(repo, tabs: [tab]))

        case .md1:
            // A Markdown tab beside a terminal tab, on a file with each kind of block.
            let notes = makeFolder("notes")
            let file = notes.appendingPathComponent("notes.md")
            let markdown = """
                # Release notes

                Workbench shows **Markdown** files in a tab of their own, with `inline code` and a [web link](https://example.com).

                - One item
                  - A nested item
                - Another item

                1. First
                2. Second

                > A quote from the plan.

                | Column | Value |
                | --- | --- |
                | Rows | 2 |
                | Columns | 2 |

                ```swift
                let answer = 42
                ```

                See [the other notes](other.md).
                """
            try? Data(markdown.utf8).write(to: file)
            try? Data("# Other notes\n\nA second file.\n".utf8).write(to: notes.appendingPathComponent("other.md"))
            let terminal = WorkTab(name: "shell", folderPath: notes.path, agent: .terminal)
            let document = WorkTab(
                name: "notes.md",
                folderPath: notes.path,
                agent: .terminal,
                markdownFile: file.path
            )
            initial.store = store(project(notes, tabs: [terminal, document], selected: document.id))

        case .m1:
            // As at the first launch after Workbench 0.1: worktrees beside the
            // repository, then the real migration. The spike worktree's new path
            // is taken, so it stays and the banner lists it.
            let legacy = WorkNaming.legacyWorktreeFolder(repositoryRoot: repo.path)
            func legacyWorktree(_ name: String) -> String {
                let path = (legacy as NSString).appendingPathComponent(name)
                _ = Git.run(["worktree", "add", "-b", name, path], in: repo.path)
                return path
            }
            let steer = legacyWorktree("add-steer-button")
            commit("Add the steer button", in: URL(fileURLWithPath: steer), daysAgo: 2)
            writeSession(
                UUID().uuidString.lowercased(),
                in: steer,
                prompt: "Add a steer button that sends text into the running turn",
                daysAgo: 2
            )
            let fix = legacyWorktree("fix-sidebar")
            commit("Pin the sidebar width", in: URL(fileURLWithPath: fix), daysAgo: 3)
            writeSession(UUID().uuidString.lowercased(), in: fix, prompt: "Pin the sidebar width", daysAgo: 3)
            let spike = legacyWorktree("spike")
            commit("Sketch the old idea", in: URL(fileURLWithPath: spike), daysAgo: 9)
            try? FileManager.default.createDirectory(
                atPath: WorkNaming.worktreePath(repositoryRoot: repo.path, name: "spike"),
                withIntermediateDirectories: true
            )
            let tab = WorkTab(
                name: "add-steer-button",
                folderPath: steer,
                branch: "add-steer-button",
                agent: .terminal,
                kind: .worktree
            )
            initial.store = store(project(repo, tabs: [tab, WorkTab()]))
            // The fixture's own session folder: never the user's.
            initial.worktreeSkips = WorktreeMigration.run(
                store: &initial.store,
                sessions: ClaudeSessions(root: fixtureSessionsRoot)
            )

        // MARK: Feedback (the project's S1 to S7)

        case .f1, .f2, .f3, .f4, .f5, .f6, .f7:
            initial.store = store(project(repo))
            initial.sidebarVisible = fixture != .f2
            initial.feedback = feedbackDraft(for: fixture)

        // MARK: GitHub sign-in (spec "Debug fixtures")

        case .g1, .g2, .g3:
            initial.store = store(project(repo))
            if fixture == .g2 { initial.gitHubUser = GitHubUser(login: "octo", name: "Mona Octocat", avatarURL: nil) }
            if fixture == .g3 {
                let code = DeviceCode(
                    deviceCode: "fixture",
                    userCode: "ABCD-1234",
                    verificationURI: URL(string: "https://github.com/login/device")!,
                    expiresIn: 900,
                    interval: 5
                )
                initial.signIn = SignInState(code: code, phase: .waiting)
            }

        case .e1:
            // A socket path longer than macOS allows, so the socket cannot start.
            initial.hookSocketPath =
                root.appendingPathComponent(String(repeating: "socket-", count: 16) + "hooks.sock").path
            let tab = worktreeTab("add-steer-button", agent: .terminal, repo: repo)
            initial.store = store(project(repo, tabs: [tab]))
        }
        return initial
    }

    // MARK: - Feedback

    /// F3 empty; F4 and F5 filled in (select Continue on GitHub for S5); F6
    /// after macOS did not open the link; F7 too long for the link.
    private static func feedbackDraft(for fixture: Fixture) -> FeedbackDraft? {
        var draft = FeedbackDraft()
        switch fixture {
        case .f3: return draft
        case .f4, .f5, .f6, .f7: break
        default: return nil
        }
        draft.title = "Tab bar flickers while dragging a tab"
        draft.description =
            "1. Open two tabs.\n2. Drag the second tab over the first.\n\nThe tab bar flickers. I expected the tabs to slide aside."
        draft.openFailed = fixture == .f6
        if fixture == .f7 {
            draft.description +=
                "\n\n" + String(repeating: "The tab bar flickers again when the tab passes the sidebar. ", count: 120)
        }
        return draft
    }

    // MARK: - Agent status

    /// The temporary file fixtures add Codex's entries to, in place of `~/.codex/hooks.json`.
    static let codexHooksURL: URL = {
        let folder = root.appendingPathComponent("codex-home", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("hooks.json")
    }()

    /// A worktree tab whose agent's status is set without a real agent:
    /// Workbench's own process stands in for the agent, so the status stays.
    /// `since` is how many seconds ago the agent became busy.
    private static func agentTab(
        _ name: String,
        _ agent: AgentIdentity,
        _ activity: AgentActivity,
        since: TimeInterval = 0,
        repo: URL,
        into initial: inout AppInitialState
    ) -> WorkTab {
        let tab = worktreeTab(name, agent: agent == .claude ? .claude : .terminal, repo: repo)
        initial.commands[tab.id] = stayingCommand
        initial.agentStatus[tab.id] = AgentStatus(
            agent: agent,
            pid: getpid(),
            hasHooks: true,
            activity: activity,
            since: Date(timeIntervalSinceNow: -since)
        )
        return tab
    }

    // MARK: - Closed work

    /// The fake Claude session folder: never the user's own.
    /// The made-up sessions the fixtures write. A real `claude` run in a
    /// fixture tab writes to Claude's own folder, which Workbench also reads
    /// and watches, so `/rename` works in a fixture (decision 88).
    static let fixtureSessionsRoot = root.appendingPathComponent("claude-projects", isDirectory: true)
    static let sessions = ClaudeSessions(root: ClaudeSessions.standard.root, extraRoots: [fixtureSessionsRoot])

    struct ClosedWorkFixture {
        let steerFolder: String
        let steerSession: String
        let mainCheckout: ClosedTab
    }

    /// C2's rows: a worktree with a Claude session, a worktree with
    /// uncommitted files and no session, a branch with no worktree, and a stored main
    /// checkout row.
    private static func makeClosedWork(in repo: URL) -> ClosedWorkFixture {
        let steer = worktreeTab("add-steer-button", agent: .claude, repo: repo).folderPath ?? ""
        commit("Add the steer button", in: URL(fileURLWithPath: steer), daysAgo: 2)
        let steerSession = UUID().uuidString.lowercased()
        writeSession(
            steerSession,
            in: steer,
            prompt: "Add a steer button that sends text into the running turn",
            daysAgo: 2
        )

        let fix = worktreeTab("fix-sidebar", agent: .terminal, repo: repo).folderPath ?? ""
        for message in ["Pin the sidebar width", "Flatten the sidebar", "Add the Projects label"] {
            commit(message, in: URL(fileURLWithPath: fix), daysAgo: 3)
        }
        for name in ["Sidebar.swift", "Theme.swift"] {
            FileManager.default.createFile(
                atPath: (fix as NSString).appendingPathComponent(name),
                contents: Data("// draft\n".utf8)
            )
        }

        branch("feature/approval-copy", commit: "Shorter text on the approval sheet", in: repo, daysAgo: 5)

        let mainSession = UUID().uuidString.lowercased()
        writeSession(mainSession, in: repo.path, prompt: "Draft release notes for the steer and queue work", daysAgo: 1)
        let main = ClosedTab(
            name: "release-notes",
            folderPath: repo.path,
            branch: "main",
            kind: .mainCheckout,
            sessionID: mainSession
        )
        return ClosedWorkFixture(steerFolder: steer, steerSession: steerSession, mainCheckout: main)
    }

    /// A fake session file, as Claude Code writes it, last run `daysAgo`.
    private static func writeSession(_ id: String, in folder: String, prompt: String, daysAgo: Double) {
        let real = ClaudeSessions.realPath(folder)
        let directory = fixtureSessionsRoot.appendingPathComponent(
            ClaudeSessions.folderName(for: real),
            isDirectory: true
        )
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lines: [[String: Any]] = [
            ["type": "permission-mode", "sessionId": id],
            ["type": "user", "sessionId": id, "cwd": real, "message": ["role": "user", "content": prompt]],
        ]
        let text =
            lines.compactMap { try? JSONSerialization.data(withJSONObject: $0) }
            .map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n") + "\n"
        let file = directory.appendingPathComponent("\(id).jsonl")
        try? text.write(to: file, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -daysAgo * 86_400)],
            ofItemAtPath: file.path
        )
    }

    private static let identity = ["-c", "user.name=Workbench", "-c", "user.email=workbench@example.invalid"]

    private static func commit(_ message: String, in folder: URL, daysAgo: Double) {
        let date = ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: -daysAgo * 86_400))
        _ = Git.run(identity + ["commit", "--allow-empty", "-m", message, "--date", date], in: folder.path)
    }

    /// A local branch with one commit `main` lacks, and no worktree.
    private static func branch(_ name: String, commit message: String, in repo: URL, daysAgo: Double) {
        _ = Git.run(["switch", "-c", name], in: repo.path)
        commit(message, in: repo, daysAgo: daysAgo)
        _ = Git.run(["switch", "main"], in: repo.path)
    }

    private static func withSession(_ tab: WorkTab, _ id: String) -> WorkTab {
        var tab = tab
        tab.sessionID = id
        return tab
    }

    // MARK: - Builders

    private static func project(
        _ folder: URL,
        tabs: [WorkTab] = [],
        selected: UUID? = nil,
        closedTabs: [ClosedTab] = []
    ) -> Project {
        Project(folderPath: folder.path, tabs: tabs, selectedTabID: selected ?? tabs.first?.id, closedTabs: closedTabs)
    }

    private static func store(_ project: Project) -> ProjectStore {
        ProjectStore(projects: [project], selectedProjectID: project.id)
    }

    /// A tab in a real worktree of `repo`, made with the same code a launch uses.
    private static func worktreeTab(_ name: String, agent: TabAgent, repo: URL) -> WorkTab {
        var path = WorkNaming.worktreePath(repositoryRoot: repo.path, name: name)
        if case .success(let created) = Git.createWorktree(name: name, projectFolder: repo.path) {
            path = created.path
        } else if name.count > 40 {
            // A long name still needs a folder; git refused nothing here, so this only guards a clash.
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        }
        return WorkTab(name: name, folderPath: path, branch: name, agent: agent, kind: .worktree)
    }

    enum Origin { case none, reachable, unreachable }

    /// A git repository with one commit on `main`, and optionally an `origin`.
    private static func makeRepository(_ name: String, origin: Origin) -> URL {
        let folder = makeFolder(name)
        _ = Git.run(["init", "-b", "main"], in: folder.path)
        _ = Git.run(identity + ["commit", "--allow-empty", "-m", "Initial commit"], in: folder.path)
        switch origin {
        case .none:
            break
        case .reachable:
            let bare = root.appendingPathComponent("\(name)-origin.git").path
            _ = Git.run(["init", "--bare", "-b", "main", bare], in: root.path)
            _ = Git.run(["remote", "add", Git.remote, bare], in: folder.path)
            _ = Git.run(["push", Git.remote, "main"], in: folder.path)
            _ = Git.run(["remote", "set-head", Git.remote, "main"], in: folder.path)
        case .unreachable:
            _ = Git.run(
                ["remote", "add", Git.remote, root.appendingPathComponent("\(name)-gone.git").path],
                in: folder.path
            )
        }
        return folder
    }

    private static func makeFolder(_ name: String) -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
#endif
