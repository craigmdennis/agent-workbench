import Foundation

/// What a tab runs: the login shell, or Claude started from the login shell.
enum TabAgent: String, Codable, Sendable {
    case terminal, claude

    /// The command name the shell must find on the user's PATH, if any (S15).
    var command: String? {
        switch self {
        case .terminal: nil
        case .claude: "claude"
        }
    }

    /// The agent's name, for the progress line and tooltips.
    var displayName: String {
        switch self {
        case .terminal: L10n.agentTerminal
        case .claude: L10n.agentClaude
        }
    }
}

/// Where a tab's folder sits: a worktree Workbench created, a folder with no
/// git repository, or the project's own checkout shared with other tabs.
enum FolderKind: String, Codable, Sendable {
    case worktree, folder, mainCheckout
}

/// Which tab a tab shortcut selects (Command-1 to 9, Command-Shift-[ and ]).
enum TabSelection: Equatable, Sendable {
    case previous, next, last
    case number(Int)

    /// The shortcut's number: 9 is the last tab, as in Ghostty.
    static func shortcut(_ number: Int) -> TabSelection { number == 9 ? .last : .number(number) }
}

/// One piece of work in a project. A tab without a folder is the new-work tab (S1, S2).
struct WorkTab: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String
    var folderPath: String?
    var branch: String?
    var agent: TabAgent
    var kind: FolderKind?
    /// The Claude session the tab started or resumed (`--session-id`, `--resume`).
    var sessionID: String?
    /// The session's last `/rename` title the tab has taken (decision 85).
    var claudeTitle: String?
    /// Where the agent works now, when it moved from `folderPath`: from its
    /// hooks' `cwd`, or from the shell's for a terminal tab (spec "Current
    /// folder and branch"). `folderPath` stays the folder the tab started in.
    var currentFolderPath: String?
    /// The branch and kind of the current folder, read again on each hook.
    var currentBranch: String?
    var currentKind: FolderKind?
    /// The absolute path of the Markdown file a Markdown tab shows. Such a tab
    /// keeps `agent` as `.terminal`, so a build without Markdown tabs decodes the store.
    var markdownFile: String?
    /// The OpenCode, Pi or Codex session a launch button started. `agent` stays
    /// `.terminal`, so the release build reads the store and resumes nothing.
    var agentSession: AgentSession?

    init(
        id: UUID = UUID(),
        name: String = "",
        folderPath: String? = nil,
        branch: String? = nil,
        agent: TabAgent = .terminal,
        kind: FolderKind? = nil,
        sessionID: String? = nil,
        claudeTitle: String? = nil,
        markdownFile: String? = nil
    ) {
        self.id = id
        self.name = name
        self.folderPath = folderPath
        self.branch = branch
        self.agent = agent
        self.kind = kind
        self.sessionID = sessionID
        self.claudeTitle = claudeTitle
        self.markdownFile = markdownFile
    }

    var isNewWork: Bool { folderPath == nil }

    /// A read-only tab that shows a Markdown file, with no terminal.
    var isMarkdown: Bool { markdownFile != nil }

    /// A Markdown tab always has its file's name, and a new-work tab has no name yet.
    var canRename: Bool { !isNewWork && !isMarkdown }

    /// The folder, branch and kind the header shows: the current ones once known.
    var liveFolderPath: String? { currentFolderPath ?? folderPath }
    var liveBranch: String? { currentBranch ?? branch }
    var liveKind: FolderKind? { currentKind ?? kind }

    /// The folder the tab started in, when the agent works somewhere else now.
    var movedFrom: String? {
        guard let start = folderPath, let current = currentFolderPath,
            Self.resolved(start) != Self.resolved(current)
        else { return nil }
        return start
    }

    static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    var folderName: String { ((folderPath ?? "") as NSString).lastPathComponent }
    var folderParentPath: String { ((folderPath ?? "") as NSString).deletingLastPathComponent }
    var folderExists: Bool { folderPath.map { FileManager.default.fileExists(atPath: $0) } ?? true }
}

/// A project: one folder, with the tabs of its work.
struct Project: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var folderPath: String
    var tabs: [WorkTab]
    var selectedTabID: UUID?
    /// The name the user gave the project in Workbench, if any (decision 46).
    /// The folder on disk keeps its name.
    var customName: String?
    /// Claude tabs closed in the main checkout or a plain folder, newest
    /// first: their Closed work rows (decision 59).
    var closedTabs: [ClosedTab]
    /// The IDs of Closed work rows the user hid with Remove, so they stay off
    /// the list after a relaunch (C5, decision 63). Nothing on disk changes.
    var removedWork: [String]
    /// Opening a Markdown file added the project, and no work has started in it. The folder can be
    /// a download, and `git status` runs commands that a repository's configuration names, so
    /// Workbench runs no `git status` in it.
    var addedByFile: Bool?
    /// OpenCode, Pi and Codex tabs closed in any folder, newest first: their
    /// Closed work rows. A key of their own, which the release build ignores.
    var closedAgentTabs: [ClosedTab] = []

    init(
        id: UUID = UUID(),
        folderPath: String,
        tabs: [WorkTab] = [],
        selectedTabID: UUID? = nil,
        customName: String? = nil,
        closedTabs: [ClosedTab] = [],
        removedWork: [String] = []
    ) {
        self.id = id
        self.folderPath = folderPath
        self.tabs = tabs
        self.selectedTabID = selectedTabID
        self.customName = customName
        self.closedTabs = closedTabs
        self.removedWork = removedWork
    }

    // Slice 1 stores have no tabs; they decode to none, and the app adds the new-work tab.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        folderPath = try container.decode(String.self, forKey: .folderPath)
        tabs = try container.decodeIfPresent([WorkTab].self, forKey: .tabs) ?? []
        selectedTabID = try container.decodeIfPresent(UUID.self, forKey: .selectedTabID)
        customName = try container.decodeIfPresent(String.self, forKey: .customName)
        closedTabs = try container.decodeIfPresent([ClosedTab].self, forKey: .closedTabs) ?? []
        removedWork = try container.decodeIfPresent([String].self, forKey: .removedWork) ?? []
        addedByFile = try container.decodeIfPresent(Bool.self, forKey: .addedByFile)
        closedAgentTabs = try container.decodeIfPresent([ClosedTab].self, forKey: .closedAgentTabs) ?? []
    }

    var selectedTab: WorkTab? {
        tabs.first { $0.id == selectedTabID } ?? tabs.first
    }

    /// A quick guess at whether the folder is a git repository, from `.git`
    /// (a folder, or a file in a worktree) in the folder itself. Used until
    /// `git rev-parse` answers; the app model's cached answer decides (S3).
    var isGitRepository: Bool {
        FileManager.default.fileExists(atPath: (folderPath as NSString).appendingPathComponent(".git"))
    }

    /// The tab a shortcut selects, or nil when it selects nothing. Relative to
    /// the selected tab, with wrapping at the ends; a number past the last tab
    /// selects nothing, and 9 is the last tab, as in Ghostty.
    func tab(for selection: TabSelection) -> WorkTab? {
        guard !tabs.isEmpty else { return nil }
        let current = tabs.firstIndex { $0.id == selectedTab?.id } ?? 0
        switch selection {
        case .previous: return tabs[(current - 1 + tabs.count) % tabs.count]
        case .next: return tabs[(current + 1) % tabs.count]
        case .last: return tabs.last
        case .number(let n): return n >= 1 && n <= tabs.count ? tabs[n - 1] : nil
        }
    }

    /// Whether closing the tab changes anything. The new-work tab alone in its
    /// project would only come back as the same "New tab", so it does not close
    /// (decision 35). A running tab that is the last one closes, to S1.
    func canClose(_ tabID: UUID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == tabID }) else { return false }
        return !(tab.isNewWork && tabs.count == 1)
    }

    /// The name in the sidebar: the user's name for the project, or else the
    /// folder's name (S4, decision 46).
    var name: String {
        customName ?? folderName
    }

    /// The folder's name on disk.
    var folderName: String {
        (folderPath as NSString).lastPathComponent
    }

    /// The folder that contains the project's folder (S8, S11).
    var parentPath: String {
        (folderPath as NSString).deletingLastPathComponent
    }

    /// Whether the folder still exists on disk (S11).
    var folderExists: Bool {
        FileManager.default.fileExists(atPath: folderPath)
    }
}

/// The persisted state: the ordered projects and the selection.
struct ProjectStore: Codable, Equatable, Sendable {
    var projects: [Project] = []
    var selectedProjectID: UUID?
    /// The new-work tab's launch buttons, in order. The first is the one Return starts.
    var launchers: [Launcher] = Launcher.defaults

    var selectedProject: Project? {
        projects.first { $0.id == selectedProjectID }
    }

    // MARK: - Adding and removing

    /// Adds a project for `folderPath`, selects it, and returns it. The project
    /// starts with its new-work tab (S1).
    @discardableResult
    mutating func addProject(folderPath: String) -> Project {
        var project = Project(folderPath: folderPath)
        let tab = WorkTab()
        project.tabs = [tab]
        project.selectedTabID = tab.id
        projects.append(project)
        selectedProjectID = project.id
        return project
    }

    /// Removes the project with `id`. The next project becomes selected, or
    /// nothing when none remain (S14). The folder stays on disk.
    @discardableResult
    mutating func removeProject(id: UUID) -> Bool {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return false }
        projects.remove(at: index)
        if selectedProjectID == id {
            if projects.isEmpty {
                selectedProjectID = nil
            } else {
                selectedProjectID = projects[min(index, projects.count - 1)].id
            }
        }
        return true
    }

    /// Renames the project in Workbench only; the folder keeps its name. An
    /// empty name, or the folder's own name, goes back to the folder's name.
    mutating func renameProject(id: UUID, to name: String) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        projects[index].customName = trimmed.isEmpty || trimmed == projects[index].folderName ? nil : trimmed
    }

    // MARK: - Validation (S7, S8, S11)

    /// S7 — the project whose folder path equals `path`, if any.
    func project(withFolder path: String) -> Project? {
        projects.first { $0.folderPath == path }
    }

    /// The project whose folder holds `path`, both resolved: the deepest such folder.
    func project(containingPath path: String) -> Project? {
        let target = WorkTab.resolved(path)
        return
            projects
            .filter {
                let folder = WorkTab.resolved($0.folderPath)
                return target == folder || target.hasPrefix(folder + "/")
            }
            .max { WorkTab.resolved($0.folderPath).count < WorkTab.resolved($1.folderPath).count }
    }

    /// S8 — whether `project` shares its folder name with another project.
    func sharesName(with project: Project) -> Bool {
        projects.contains { $0.id != project.id && $0.name == project.name }
    }

    /// S11 — whether `project`'s folder is missing from disk.
    func folderIsMissing(_ project: Project) -> Bool {
        !project.folderExists
    }
}

// MARK: - Tabs

extension ProjectStore {
    private func projectIndex(_ projectID: UUID) -> Int? {
        projects.firstIndex { $0.id == projectID }
    }

    /// Every tab of every project, in order.
    var allTabs: [WorkTab] { projects.flatMap(\.tabs) }

    func project(containingTab tabID: UUID) -> Project? {
        projects.first { $0.tabs.contains { $0.id == tabID } }
    }

    func tab(_ tabID: UUID) -> WorkTab? {
        allTabs.first { $0.id == tabID }
    }

    /// Gives every project at least one tab (S1).
    mutating func ensureTabs() {
        for index in projects.indices where projects[index].tabs.isEmpty {
            let tab = WorkTab()
            projects[index].tabs = [tab]
            projects[index].selectedTabID = tab.id
        }
    }

    /// Appends a new-work tab to the project and selects it (the `plus` button).
    @discardableResult
    mutating func addNewWorkTab(to projectID: UUID) -> WorkTab? {
        guard let index = projectIndex(projectID) else { return nil }
        let tab = WorkTab()
        projects[index].tabs.append(tab)
        projects[index].selectedTabID = tab.id
        return tab
    }

    /// Selects the project's Markdown tab for `file`, compared resolved, or appends and selects a new one.
    @discardableResult
    mutating func openMarkdownTab(file: String, in projectID: UUID) -> WorkTab? {
        guard let index = projectIndex(projectID) else { return nil }
        let target = WorkTab.resolved(file)
        if let open = projects[index].tabs.first(where: { $0.markdownFile.map(WorkTab.resolved) == target }) {
            projects[index].selectedTabID = open.id
            return open
        }
        let tab = WorkTab(
            name: (file as NSString).lastPathComponent,
            folderPath: (file as NSString).deletingLastPathComponent,
            agent: .terminal,
            markdownFile: file
        )
        projects[index].tabs.append(tab)
        projects[index].selectedTabID = tab.id
        return tab
    }

    mutating func selectTab(_ tabID: UUID, in projectID: UUID) {
        guard let index = projectIndex(projectID),
            projects[index].tabs.contains(where: { $0.id == tabID })
        else { return }
        projects[index].selectedTabID = tabID
    }

    mutating func updateTab(_ tabID: UUID, _ change: (inout WorkTab) -> Void) {
        for p in projects.indices {
            if let t = projects[p].tabs.firstIndex(where: { $0.id == tabID }) {
                change(&projects[p].tabs[t])
                return
            }
        }
    }

    /// Claude's `/rename` (decision 85): the tab takes the session's title as a
    /// rename in Workbench would; the worktree and branch keep their names.
    /// Returns whether the name changed.
    @discardableResult
    mutating func applyClaudeTitle(_ title: String, toTab tabID: UUID) -> Bool {
        guard let tab = tab(tabID) else { return false }
        let next = ClaudeTitle.resolve(latest: title, seen: tab.claudeTitle, name: tab.name)
        guard next.name != tab.name || next.seen != tab.claudeTitle else { return false }
        updateTab(tabID) {
            $0.name = next.name
            $0.claudeTitle = next.seen
        }
        return true
    }

    /// Moves the project to `index` in the sidebar, clamped to the ends.
    mutating func moveProject(_ projectID: UUID, to index: Int) {
        guard let from = projects.firstIndex(where: { $0.id == projectID }) else { return }
        let project = projects.remove(at: from)
        projects.insert(project, at: min(max(index, 0), projects.count))
    }

    /// Moves the tab to `index` among its project's tabs, clamped to the ends (issue 3).
    mutating func moveTab(_ tabID: UUID, to index: Int) {
        guard let p = projects.firstIndex(where: { $0.tabs.contains { $0.id == tabID } }),
            let from = projects[p].tabs.firstIndex(where: { $0.id == tabID })
        else { return }
        let tab = projects[p].tabs.remove(at: from)
        projects[p].tabs.insert(tab, at: min(max(index, 0), projects[p].tabs.count))
    }

    /// Removes the tab. The tab to its left is selected, or the first one when
    /// it was the first; a project left with no tab gets a new-work tab (S11).
    mutating func closeTab(_ tabID: UUID) {
        guard let p = projects.firstIndex(where: { $0.tabs.contains { $0.id == tabID } }),
            let t = projects[p].tabs.firstIndex(where: { $0.id == tabID })
        else { return }
        projects[p].tabs.remove(at: t)
        if projects[p].tabs.isEmpty {
            ensureTabs()
        } else if projects[p].selectedTabID == tabID {
            projects[p].selectedTabID = projects[p].tabs[max(t - 1, 0)].id
        }
    }

    /// Stores a Closed work row for a closed Claude tab, newest first; one per session (decision 59).
    mutating func addClosedTab(_ closed: ClosedTab, to projectID: UUID) {
        guard let index = projectIndex(projectID) else { return }
        projects[index].closedTabs.removeAll { $0.sessionID == closed.sessionID }
        projects[index].closedTabs.insert(closed, at: 0)
    }

    mutating func removeClosedTab(sessionID: String, from projectID: UUID) {
        guard let index = projectIndex(projectID) else { return }
        projects[index].closedTabs.removeAll { $0.sessionID == sessionID }
        projects[index].closedAgentTabs.removeAll { $0.sessionID == sessionID }
    }

    /// Stores a Closed work row for a closed OpenCode, Pi or Codex tab, newest
    /// first: one per session, and one per worktree, the newest.
    mutating func addClosedAgentTab(_ closed: ClosedTab, to projectID: UUID) {
        guard let index = projectIndex(projectID) else { return }
        projects[index].closedAgentTabs.removeAll {
            $0.sessionID == closed.sessionID
                || (closed.kind == .worktree && $0.kind == .worktree
                    && WorkTab.resolved($0.folderPath) == WorkTab.resolved(closed.folderPath))
        }
        projects[index].closedAgentTabs.insert(closed, at: 0)
    }

    /// Forgets the stored agent rows whose worktree is gone: their work went with it.
    mutating func pruneClosedAgentTabs(in projectID: UUID, exists: (String) -> Bool) {
        guard let index = projectIndex(projectID) else { return }
        projects[index].closedAgentTabs.removeAll { $0.kind == .worktree && !exists($0.folderPath) }
    }

    /// C5 Remove: a stored row is forgotten; a row from git is remembered as
    /// removed, so it stays off the list. Nothing on disk changes (decision 63).
    mutating func removeClosedWork(_ item: ClosedWorkItem, from projectID: UUID) {
        guard let index = projectIndex(projectID) else { return }
        if let id = item.agentSession?.id { projects[index].closedAgentTabs.removeAll { $0.sessionID == id } }
        if let sessionID = item.storedSessionID {
            projects[index].closedTabs.removeAll { $0.sessionID == sessionID }
        } else if !projects[index].removedWork.contains(item.id) {
            projects[index].removedWork.append(item.id)
        }
    }

    /// A worktree tab that closes lists its work again, even if its row was removed before.
    mutating func restoreClosedWork(branch: String, in projectID: UUID) {
        guard let index = projectIndex(projectID) else { return }
        projects[index].removedWork.removeAll { $0 == "branch:\(branch)" }
    }

    /// S4: the first other tab of the project that runs in the main checkout.
    func mainCheckoutTab(in projectID: UUID, excluding tabID: UUID) -> WorkTab? {
        projects.first { $0.id == projectID }?
            .tabs.first { $0.id != tabID && $0.kind == .mainCheckout }
    }
}

/// Which name wins between Claude's `/rename` and a rename in Workbench
/// (decision 85). A session's `custom-title` lines carry no time, and Claude
/// writes the same line again on every resume, so a title counts as a new
/// rename only when it differs from the last one the tab took. A new title is
/// newer than any earlier Workbench rename and wins; a repeated one leaves a
/// later Workbench rename in place.
enum ClaudeTitle {
    static func resolve(latest: String?, seen: String?, name: String) -> (name: String, seen: String?) {
        guard let latest = latest?.trimmingCharacters(in: .whitespacesAndNewlines), !latest.isEmpty,
            latest != seen
        else { return (name, seen) }
        return (latest, latest)
    }
}
