#if DEBUG
import Foundation

/// Each state in `states.md` opens with `-state <ID>`. The argument is read
/// through `UserDefaults` (macOS parses `-state S3` launch arguments into the
/// `state` key). Debug builds only; the fixtures and the argument are absent
/// from Release.
enum Fixture: String, CaseIterable {
    case s1, s2, s3, s4, s5, s6, s7, s8, s9, s10, s11, s12, s13, s14, s15, s16, s17, s18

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
            let main = WorkTab(name: "fix-sidebar", folderPath: repo.path, branch: "main", agent: .terminal, kind: .mainCheckout)
            let new = WorkTab()
            initial.store = store(project(repo, tabs: [main, new], selected: new.id))
            initial.drafts[new.id] = NewWorkDraft(prompt: "Fix the sidebar", createWorktree: false)

        case .s5:
            let tab = WorkTab(name: "add-steer-button", agent: .claude)
            initial.store = store(project(repo, tabs: [tab]))
            initial.phases[tab.id] = .launching(.worktree(remote: Git.remote))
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
            let three = WorkTab(name: "claude-1", folderPath: repo.path, branch: "main", agent: .claude, kind: .mainCheckout)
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
            initial.launchErrors[tab.id] = "fatal: '\(root.path)/alpha-worktrees/add-steer-button' already exists"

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
            let three = WorkTab(name: "claude-1", folderPath: repo.path, branch: "main", agent: .claude, kind: .mainCheckout)
            initial.store = store(project(repo, tabs: [one, two, three], selected: two.id))

        case .s18:
            // A tab running a long command, so Quit (Command-Q) shows the alert.
            let tab = worktreeTab("add-steer-button", agent: .terminal, repo: repo)
            initial.store = store(project(repo, tabs: [tab]))
            initial.commands[tab.id] = "/bin/sh -c 'sleep 600'"

        case .s17:
            let gone = root.appendingPathComponent("alpha-worktrees/removed-outside-workbench").path
            let tab = WorkTab(name: "removed-outside-workbench", folderPath: gone, branch: "removed-outside-workbench",
                              agent: .terminal, kind: .worktree)
            initial.store = store(project(repo, tabs: [tab]))
        }
        return initial
    }

    // MARK: - Builders

    private static func project(_ folder: URL, tabs: [WorkTab] = [], selected: UUID? = nil) -> Project {
        Project(folderPath: folder.path, tabs: tabs, selectedTabID: selected ?? tabs.first?.id)
    }

    private static func store(_ project: Project) -> ProjectStore {
        ProjectStore(projects: [project], selectedProjectID: project.id)
    }

    /// A tab in a real worktree of `repo`, made with the same code a launch uses.
    private static func worktreeTab(_ name: String, agent: TabAgent, repo: URL) -> WorkTab {
        var path = WorkNaming.worktreePath(projectFolder: repo.path, name: name)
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
        let identity = ["-c", "user.name=Workbench", "-c", "user.email=workbench@example.invalid"]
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
            _ = Git.run(["remote", "add", Git.remote, root.appendingPathComponent("\(name)-gone.git").path], in: folder.path)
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
