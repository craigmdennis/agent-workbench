import Foundation
import SwiftUI
import AppKit
import GhosttyKit

/// What a tab shows, beyond the live terminal. A tab with a folder and no entry runs.
enum TabPhase: Equatable {
    case newWork                      // S1 to S4, S13
    case launching(LaunchProgress)    // S5
    case running                      // S6, S7
    case exited                       // S12: shell ended, output stays, "Restart Shell" below
    case missingFolder                // S17
    case commandNotFound(String)      // S15: the command name
    case failedToStart(String)        // the terminal could not start, with the error
}

enum LaunchProgress: Equatable {
    case worktree(remote: String)     // fetching and creating the worktree
    case starting(agent: String)
}

/// The prompt and checkbox of a new-work tab, kept while the user switches tabs.
struct NewWorkDraft: Equatable {
    var prompt = ""
    var createWorktree = true
}

struct CloseTabAlert: Equatable, Identifiable {
    let tabID: UUID
    var id: UUID { tabID }
}

/// The seed used to construct an `AppModel` (from persistence or, in Debug,
/// from a `-state` fixture).
struct AppInitialState {
    var store: ProjectStore
    var configErrors: [String] = []                    // fixtures: the Ghostty messages to show
    var commands: [UUID: String] = [:]                 // per-tab command override (fixtures)
    var phases: [UUID: TabPhase] = [:]                 // per-tab phase (fixtures)
    var launchErrors: [UUID: String] = [:]             // S13 fixtures
    var fetchWarnings: [UUID: FetchWarning] = [:]      // S14 fixtures
    var drafts: [UUID: NewWorkDraft] = [:]             // S2 to S4 fixtures
    var closeAlertTab: UUID? = nil                     // S11 fixture
    var renamingTab: UUID? = nil                       // S10 fixture
    var presentPicker: Bool = false
    var duplicateToPresent: DuplicateAlert? = nil
    var persistsStore = true                           // fixtures never overwrite the user's store

    static func fromPersistence() -> AppInitialState {
        AppInitialState(store: ProjectPersistence.loadStore())
    }
}

struct DuplicateAlert: Equatable, Identifiable {
    let id = UUID()
    let folder: String
    let otherProjectID: UUID
}

/// Where a launch runs, decided off the main actor.
private enum PreparedFolder: Sendable {
    case ready(path: String, branch: String?, kind: FolderKind, warning: FetchWarning?)
    case failed(GitFailure)
}

@MainActor
@Observable
final class AppModel: GhosttyRuntimeDelegate {
    var store: ProjectStore
    let runtime: GhosttyRuntime
    var tabPhases: [UUID: TabPhase] = [:]
    var drafts: [UUID: NewWorkDraft] = [:]
    var launchErrors: [UUID: String] = [:]
    var fetchWarnings: [UUID: FetchWarning] = [:]
    var configErrors: [String] = []
    var renamingTabID: UUID?
    /// The project whose sidebar row edits its name (decision 46).
    var renamingProjectID: UUID?
    var closeAlert: CloseTabAlert?
    /// The window's colours, from the terminal's in the Ghostty configuration.
    let chrome: ChromePalette
    var duplicateAlert: DuplicateAlert?
    var isPresentingPicker = false
    /// Whether the projects sidebar shows.
    var sidebarVisible = true
    /// Command-Shift-E: the projects list takes keyboard focus when it next can.
    var sidebarFocusRequested = false
    /// Tab from the sidebar's last control: the first tab takes keyboard focus (rule 7).
    var tabBarFocusRequested = false
    /// The tab with keyboard focus in the tab bar, if any: Delete and Command-W close it.
    @ObservationIgnored var focusedTabID: UUID?
    /// The project row with keyboard focus in the sidebar, if any.
    @ObservationIgnored var focusedProjectID: UUID?
    /// Per project, the root of the git repository its folder is in; empty when it is in none (S3).
    private(set) var repositoryRoots: [UUID: String] = [:]

    /// One surface per tab, created when the tab starts and kept alive until it closes.
    private(set) var surfaces: [UUID: TerminalSurface] = [:]

    private let commands: [UUID: String]
    @ObservationIgnored private var prompts: [UUID: String] = [:]
    private let presetPhases: [UUID: TabPhase]
    private let presentPickerOnStart: Bool
    private let duplicateOnStart: DuplicateAlert?
    private let closeAlertOnStart: UUID?
    private let renameOnStart: UUID?
    private let persistsStore: Bool
    @ObservationIgnored private var didStart = false

    init(initial: AppInitialState) {
        self.store = initial.store
        self.commands = initial.commands
        self.presetPhases = initial.phases
        self.tabPhases = initial.phases
        self.launchErrors = initial.launchErrors
        self.fetchWarnings = initial.fetchWarnings
        self.drafts = initial.drafts
        self.presentPickerOnStart = initial.presentPicker
        self.duplicateOnStart = initial.duplicateToPresent
        self.closeAlertOnStart = initial.closeAlertTab
        self.renameOnStart = initial.renamingTab
        self.persistsStore = initial.persistsStore
        let runtime = GhosttyRuntime()
        self.runtime = runtime
        self.chrome = ChromePalette.from(background: runtime.background, foreground: runtime.foreground)
        self.configErrors = initial.configErrors.isEmpty ? runtime.diagnostics : initial.configErrors
        runtime.delegate = self
        AppDelegate.model = self
    }

    /// Starts every tab's terminal. Called once the window is up, so the
    /// renderer's display link can be created (creating it before the window
    /// exists fails on macOS and leaves the terminal black). A relaunched tab
    /// starts a new login shell in its folder; Claude does not restart (S16).
    func start() {
        guard !didStart else { return }
        didStart = true

        store.ensureTabs()
        store.projects.forEach { refreshRepository(of: $0) }
        for tab in store.allTabs where !tab.isNewWork && presetPhases[tab.id] == nil {
            startSurface(for: tab)
        }
        applySelection()
        // Again once the terminals are in the window, so the selected one has
        // the keyboard at launch and not the first tab in the Tab order.
        DispatchQueue.main.async { [weak self] in self?.applySelection() }

        if presentPickerOnStart {
            DispatchQueue.main.async { [weak self] in self?.presentPicker() }
        }
        if let duplicate = duplicateOnStart {
            DispatchQueue.main.async { [weak self] in self?.duplicateAlert = duplicate }
        }
        if let id = closeAlertOnStart {
            DispatchQueue.main.async { [weak self] in self?.closeAlert = CloseTabAlert(tabID: id) }
        }
        renamingTabID = renameOnStart
        #if DEBUG
        // `-renameProject YES` opens with the selected project's row in rename mode, for screenshots.
        if UserDefaults.standard.bool(forKey: "renameProject") { renamingProjectID = store.selectedProjectID }
        #endif
    }

    // MARK: - Tab state

    func phase(of tab: WorkTab) -> TabPhase {
        tabPhases[tab.id] ?? (tab.isNewWork ? .newWork : .running)
    }

    /// Whether the tab's terminal is what the content shows.
    func showsTerminal(_ tab: WorkTab) -> Bool {
        switch phase(of: tab) {
        case .running, .exited: surfaces[tab.id] != nil
        default: false
        }
    }

    var activeTab: WorkTab? { store.selectedProject?.selectedTab }

    func draft(for tabID: UUID) -> NewWorkDraft { drafts[tabID] ?? NewWorkDraft() }

    // MARK: - Git repository (S3)

    /// Whether the project's folder is in a git repository: `git rev-parse`'s
    /// answer, cached per project. Until it answers, the `.git` check guesses.
    func isRepository(_ project: Project) -> Bool {
        repositoryRoots[project.id].map { !$0.isEmpty } ?? project.isGitRepository
    }

    /// Asks git again, off the main actor. Called when a new-work tab opens.
    func refreshRepository(of project: Project) {
        let id = project.id, folder = project.folderPath
        guard FileManager.default.fileExists(atPath: folder) else { return }
        Task { [weak self] in
            let root = await Task.detached { Git.repositoryRoot(of: folder) ?? "" }.value
            self?.repositoryRoots[id] = root
        }
    }

    private func refreshRepositoryIfNewWork() {
        guard let project = store.selectedProject, project.selectedTab?.isNewWork == true else { return }
        refreshRepository(of: project)
    }

    // MARK: - Surfaces

    /// Starts the tab's terminal in its folder: the login shell, with `initialInput` typed into it.
    private func startSurface(for tab: WorkTab, initialInput: String? = nil) {
        guard let folder = tab.folderPath else { return }
        guard FileManager.default.fileExists(atPath: folder) else {
            tabPhases[tab.id] = .missingFolder
            return
        }
        guard runtime.readiness == .ready else {
            tabPhases[tab.id] = .failedToStart("")
            return
        }
        let surfaceView = TerminalSurface(tabID: tab.id, delegate: self)
        let surface = runtime.newSurface(
            view: surfaceView,
            workingDirectory: folder,
            command: commands[tab.id],
            initialInput: initialInput)
        guard let surface else {
            tabPhases[tab.id] = .failedToStart("")
            return
        }
        surfaceView.ghosttySurface = surface
        surfaces[tab.id] = surfaceView
        tabPhases[tab.id] = .running
        applySelection()
    }

    private func freeSurface(for tabID: UUID) {
        guard let surfaceView = surfaces.removeValue(forKey: tabID) else { return }
        if let surface = surfaceView.ghosttySurface {
            ghostty_surface_free(surface)
        }
        surfaceView.ghosttySurface = nil
    }

    /// Sets occlusion and focus on every surface to match the selection. The
    /// selected terminal becomes first responder; a selected non-terminal tab
    /// takes it from a hidden terminal, so typing never reaches one.
    private func applySelection() {
        let activeID = activeTab.flatMap { showsTerminal($0) ? $0.id : nil }
        for (tabID, surfaceView) in surfaces {
            let selected = tabID == activeID
            surfaceView.setVisible(selected)
            surfaceView.setFocused(selected)
        }
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else { return }
        // A key press on a focused project row or tab keeps the focus there,
        // so the keyboard can move on from it (rule 7).
        if NSApp.currentEvent?.type == .keyDown,
           focusedProjectID != nil || focusedTabID != nil { return }
        // A name being edited keeps the keyboard.
        if renamingTabID != nil || renamingProjectID != nil { return }
        if let activeID, let view = surfaces[activeID] {
            window.makeFirstResponder(view)
        } else if window.firstResponder is TerminalSurface {
            window.makeFirstResponder(nil)
        }
    }

    // MARK: - Selection

    func select(projectID: UUID) {
        store.selectedProjectID = projectID
        refreshRepositoryIfNewWork()
        applySelection()
        persist()
    }

    func select(tabID: UUID) {
        guard let project = store.project(containingTab: tabID) else { return }
        store.selectTab(tabID, in: project.id)
        renamingTabID = nil
        refreshRepositoryIfNewWork()
        applySelection()
        persist()
    }

    /// The `plus` button: a new-work tab in the selected project.
    func addTab() {
        guard let id = store.selectedProjectID else { return }
        store.addNewWorkTab(to: id)
        renamingTabID = nil
        refreshRepositoryIfNewWork()
        applySelection()
        persist()
    }

    /// Command-1 to 9 and Command-Shift-[ and ]: selects a tab of the selected project.
    func selectTab(_ selection: TabSelection) {
        guard let tab = store.selectedProject?.tab(for: selection) else { return }
        select(tabID: tab.id)
    }

    /// Command-W: closes the focused tab, or else the selected tab, as its close
    /// button does, asking first when S11 does.
    func closeSelectedTab() {
        guard let id = focusedTabID ?? activeTab?.id else { return }
        requestClose(tabID: id)
    }

    // MARK: - Sidebars (Command-B, Command-., Command-Shift-E)

    /// Command-B and the toolbar's toggle: the sidebar slides in or out, or
    /// appears at once with Reduce Motion.
    func toggleSidebar() {
        let motion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : Theme.Motion.sidebar
        withAnimation(motion) { sidebarVisible.toggle() }
    }

    /// Whether any sidebar shows. The folder panel and the folding header join
    /// this and `toggleAllSidebars()` when later projects add them.
    var anySidebarVisible: Bool { sidebarVisible }

    /// Command-.: hides every sidebar, or shows them all when all are hidden.
    func toggleAllSidebars() {
        let show = !anySidebarVisible
        if sidebarVisible != show { toggleSidebar() }
    }

    /// Command-Shift-E: shows the projects sidebar if it is hidden, and focuses the selected project.
    func focusProjects() {
        if !sidebarVisible { toggleSidebar() }
        sidebarFocusRequested = true
    }

    // Rule 7 with a terminal showing: SwiftUI orders the title bar row after
    // the content, and the terminal keeps Tab, so Tab from the sidebar would
    // stop in the terminal before the tabs. These two steps give the order
    // sidebar, tabs, `plus`, terminal. Other content keeps SwiftUI's order,
    // which reaches every control.

    /// Tab from "New Project": the first tab, when the selected tab shows a terminal.
    func focusTabBar() -> Bool {
        guard let tab = activeTab, showsTerminal(tab) else { return false }
        tabBarFocusRequested = true
        return true
    }

    /// Tab from `plus`: the selected tab's terminal, when it shows one.
    func focusTerminal() -> Bool {
        guard let tab = activeTab, showsTerminal(tab), let view = surfaces[tab.id],
              let window = view.window else { return false }
        return window.makeFirstResponder(view)
    }

    // MARK: - Launch (S5)

    /// Starts the new-work tab's work: names it, creates the worktree when
    /// asked, then starts the terminal in the folder.
    func launch(tabID: UUID, agent: TabAgent) {
        guard let project = store.project(containingTab: tabID),
              let tab = store.tab(tabID), phase(of: tab) == .newWork else { return }
        let draft = draft(for: tabID)
        let prompt = draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let isRepository = isRepository(project)
        let useWorktree = isRepository && draft.createWorktree
        let projectFolder = project.folderPath
        // The worktree is of the whole repository; the tab starts in the project's folder inside it.
        let repositoryRoot = repositoryRoots[project.id].flatMap { $0.isEmpty ? nil : $0 } ?? projectFolder
        let used = Set(project.tabs.filter { $0.id != tabID }.map(\.name))
        let name = WorkNaming.name(prompt: prompt, agent: agent) { candidate in
            used.contains(candidate) || (useWorktree
                && (Git.branchExists(candidate, in: projectFolder)
                    || FileManager.default.fileExists(atPath: WorkNaming.worktreePath(projectFolder: repositoryRoot, name: candidate))))
        }

        launchErrors[tabID] = nil
        prompts[tabID] = prompt
        store.updateTab(tabID) { $0.name = name; $0.agent = agent }
        tabPhases[tabID] = .launching(useWorktree
            ? .worktree(remote: Git.remote)
            : .starting(agent: agent.displayName))

        Task { [weak self] in
            let prepared = await Task.detached { () -> PreparedFolder in
                if useWorktree {
                    switch Git.createWorktree(name: name, projectFolder: repositoryRoot) {
                    case .success(let created):
                        let inside = Git.relativePath(of: projectFolder, in: repositoryRoot)
                        let path = inside.isEmpty ? created.path : (created.path as NSString).appendingPathComponent(inside)
                        return .ready(path: path, branch: created.branch, kind: .worktree, warning: created.fetchWarning)
                    case .failure(let failure):
                        return .failed(failure)
                    }
                }
                if isRepository {
                    return .ready(path: projectFolder, branch: Git.currentBranch(in: projectFolder), kind: .mainCheckout, warning: nil)
                }
                return .ready(path: projectFolder, branch: nil, kind: .folder, warning: nil)
            }.value
            self?.finishLaunch(tabID: tabID, prepared)
        }
    }

    private func finishLaunch(tabID: UUID, _ prepared: PreparedFolder) {
        switch prepared {
        case .failed(let failure):
            // S13: back to the new-work tab, with the prompt kept.
            store.updateTab(tabID) { $0.name = "" }
            launchErrors[tabID] = failure.message
            tabPhases[tabID] = .newWork
        case .ready(let path, let branch, let kind, let warning):
            store.updateTab(tabID) { $0.folderPath = path; $0.branch = branch; $0.kind = kind }
            fetchWarnings[tabID] = warning
            persist()
            startAgent(tabID: tabID)
        }
    }

    /// Starts the tab's terminal. For an agent it first checks that the user's
    /// shell finds the command (S15), then types the command into the login shell.
    private func startAgent(tabID: UUID) {
        guard let tab = store.tab(tabID) else { return }
        guard let command = tab.agent.command else {
            startSurface(for: tab)
            return
        }
        tabPhases[tabID] = .launching(.starting(agent: tab.agent.displayName))
        let line = WorkNaming.commandLine(command: command, prompt: prompts[tabID] ?? "")
        Task { [weak self] in
            let availability = await Task.detached { AgentCommand.check(command) }.value
            guard let self, let tab = self.store.tab(tabID) else { return }
            // A check that timed out starts the command anyway: the shell reports a missing command itself.
            if availability == .missing {
                self.tabPhases[tabID] = .commandNotFound(command)
            } else {
                self.startSurface(for: tab, initialInput: line)
            }
        }
    }

    /// S15 "Try Again": the same command with the same prompt.
    func retryAgent(tabID: UUID) {
        startAgent(tabID: tabID)
    }

    // MARK: - S10 / rename

    func beginRename(tabID: UUID) {
        guard let tab = store.tab(tabID), !tab.isNewWork else { return }
        renamingProjectID = nil
        renamingTabID = tabID
    }

    /// "Rename Tab": the selected tab, unless it is the new-work tab.
    var canRenameActiveTab: Bool { activeTab.map { !$0.isNewWork } ?? false }

    func renameActiveTab() {
        guard let id = activeTab?.id else { return }
        beginRename(tabID: id)
    }

    /// Enter saves. The worktree and branch keep their names.
    func commitRename(tabID: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { store.updateTab(tabID) { $0.name = trimmed } }
        // A field that leaves after another rename began saves without ending that one.
        if renamingTabID == tabID { renamingTabID = nil }
        persist()
    }

    func cancelRename() {
        renamingTabID = nil
    }

    // MARK: - Project rename (decision 46)

    /// The row's name becomes a field. "Rename Project" shows the sidebar first.
    func beginRename(projectID: UUID) {
        guard store.projects.contains(where: { $0.id == projectID }) else { return }
        renamingTabID = nil
        if !sidebarVisible { toggleSidebar() }
        renamingProjectID = projectID
    }

    /// "Rename Project": the selected project.
    func renameSelectedProject() {
        guard let id = store.selectedProjectID else { return }
        beginRename(projectID: id)
    }

    /// Return saves. An empty name goes back to the folder's name; the folder
    /// on disk is never renamed.
    func commitRename(projectID: UUID, name: String) {
        store.renameProject(id: projectID, to: name)
        if renamingProjectID == projectID { renamingProjectID = nil }
        persist()
    }

    func cancelProjectRename() {
        renamingProjectID = nil
    }

    // MARK: - S18 / quit

    /// True when Ghostty says a process runs in any terminal of any project.
    var needsConfirmQuit: Bool {
        guard let app = runtime.app else { return false }
        return ghostty_app_needs_confirm_quit(app)
    }

    // MARK: - S11 / close

    /// Closes the tab, asking first when Ghostty says a process is running.
    func requestClose(tabID: UUID) {
        guard let tab = store.tab(tabID) else { return }
        if case .launching = phase(of: tab) { return }
        if let surface = surfaces[tabID]?.ghosttySurface, phase(of: tab) == .running,
           ghostty_surface_needs_confirm_quit(surface) {
            closeAlert = CloseTabAlert(tabID: tabID)
        } else {
            closeTab(tabID: tabID)
        }
    }

    /// Whether the tab's close button, Command-W and "Close Tab" close it (decision 35).
    func canClose(tabID: UUID) -> Bool {
        store.project(containingTab: tabID)?.canClose(tabID) ?? false
    }

    /// Whether "Close Tab" is enabled. With one tab, the focused tab is the selected one.
    var canCloseActiveTab: Bool { activeTab.map { canClose(tabID: $0.id) } ?? false }

    /// Ends the terminal and removes the tab. The worktree and branch stay on disk.
    func closeTab(tabID: UUID) {
        guard canClose(tabID: tabID) else { return }
        closeAlert = nil
        if renamingTabID == tabID { renamingTabID = nil }
        freeSurface(for: tabID)
        tabPhases.removeValue(forKey: tabID)
        drafts.removeValue(forKey: tabID)
        launchErrors.removeValue(forKey: tabID)
        fetchWarnings.removeValue(forKey: tabID)
        prompts.removeValue(forKey: tabID)
        store.closeTab(tabID)
        applySelection()
        persist()
    }

    // MARK: - S2 / adding a project

    func newProject() {
        presentPicker()
    }

    private func presentPicker() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.message = L10n.pickerMessage
        panel.prompt = L10n.pickerAdd
        panel.directoryURL = URL(fileURLWithPath: NSString(string: "~/Projects").expandingTildeInPath)

        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self?.addProject(folderPath: url.path)
            }
        }
    }

    func addProject(folderPath: String) {
        // S7 — warn when the folder is already in another project.
        if let existing = store.project(withFolder: folderPath) {
            duplicateAlert = DuplicateAlert(folder: folderPath, otherProjectID: existing.id)
            return
        }
        store.addProject(folderPath: folderPath)
        refreshRepositoryIfNewWork()
        applySelection()
        persist()
    }

    /// S7 — "Add Anyway" adds the duplicate project regardless.
    func addProjectAnyway() {
        guard let duplicate = duplicateAlert else { return }
        duplicateAlert = nil
        store.addProject(folderPath: duplicate.folder)
        refreshRepositoryIfNewWork()
        applySelection()
        persist()
    }

    func cancelDuplicate() {
        duplicateAlert = nil
    }

    // MARK: - S14 / removing a project

    func removeProject(id: UUID) {
        for tab in store.projects.first(where: { $0.id == id })?.tabs ?? [] {
            freeSurface(for: tab.id)
            tabPhases.removeValue(forKey: tab.id)
            drafts.removeValue(forKey: tab.id)
            launchErrors.removeValue(forKey: tab.id)
            fetchWarnings.removeValue(forKey: tab.id)
            prompts.removeValue(forKey: tab.id)
        }
        store.removeProject(id: id)
        applySelection()
        persist()
    }

    // MARK: - S12 / restart shell

    /// A new login shell in the tab's folder. Claude does not restart.
    func restartShell(tabID: UUID) {
        guard let tab = store.tab(tabID) else { return }
        freeSurface(for: tabID)
        tabPhases[tabID] = .running
        startSurface(for: tab)
    }

    // MARK: - S11 / locate folder

    func locateFolder(projectID: UUID) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = L10n.pickerMessage
        panel.prompt = L10n.pickerAdd

        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self?.relocate(projectID: projectID, to: url.path)
            }
        }
    }

    private func relocate(projectID: UUID, to path: String) {
        guard let index = store.projects.firstIndex(where: { $0.id == projectID }) else { return }
        store.projects[index].folderPath = path
        persist()
    }

    // MARK: - GhosttyRuntimeDelegate (S12)

    func ghosttyChildExited(tabID: UUID) {
        guard tabPhases[tabID] == .running else { return }
        tabPhases[tabID] = .exited
    }

    /// Ghostty's `new_tab`, `close_tab` and `goto_tab` from a focused terminal
    /// (Command-T, Command-W, Command-1 to 9 and Command-Shift-[ and ]) run the menu's commands.
    func ghosttyNewTab() { addTab() }
    func ghosttyCloseTab() { closeSelectedTab() }
    func ghosttyGotoTab(_ selection: TabSelection) { selectTab(selection) }

    // MARK: - Persistence

    func persist() {
        guard persistsStore else { return }
        try? ProjectPersistence.saveStore(store)
    }

    // MARK: - Edit actions (Copy / Paste / Select All)

    func performEditAction(_ action: String) {
        guard let id = activeTab?.id,
              let surfaceView = surfaces[id],
              let surface = surfaceView.ghosttySurface else { return }
        let length = UInt(action.lengthOfBytes(using: .utf8))
        action.withCString { cString in
            _ = ghostty_surface_binding_action(surface, cString, length)
        }
    }

    // MARK: - S12 / open configuration

    func openConfiguration() {
        // ghostty_config_open_path returns the path to the user's config file.
        let str = ghostty_config_open_path()
        guard str.len > 0, let ptr = str.ptr else { return }
        let path = String(cString: ptr)
        guard !path.isEmpty else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }
}
