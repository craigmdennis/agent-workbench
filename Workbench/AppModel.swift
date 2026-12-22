import AppKit
import Foundation
import GhosttyKit
import SwiftUI

/// What a tab shows, beyond the live terminal. A tab with a folder and no entry runs.
enum TabPhase: Equatable {
    case newWork  // S1 to S4, S13
    case launching(LaunchProgress)  // S5
    case running  // S6, S7
    case exited  // S12: shell ended, output stays, "Restart Shell" below
    case missingFolder  // S17
    case commandNotFound(String)  // S15: the command name
    case failedToStart(String)  // the terminal could not start, with the error
    case document  // a Markdown tab: the rendered file, no terminal
}

/// The launch's current step. Each case is one step that runs: none is shown for a step that is skipped.
enum LaunchProgress: Equatable, Sendable {
    case naming  // Claude names the work from the prompt
    case fetching(remote: String)
    case worktree  // `git worktree add`
    case starting(agent: String)
}

/// What the Add modal's check found.
enum AddLauncherResult: Equatable {
    case added
    case notFound(String)  // the command name
    case invalid
    case duplicate
}

/// The prompt and checkbox of a new-work tab, kept while the user switches tabs.
struct NewWorkDraft: Equatable {
    var prompt = ""
    var createWorktree = true
}

/// The S11 alert on screen, for the tab it would close.
struct CloseTabAlert: Equatable {
    let tabID: UUID
}

/// What closing a tab does (S11): nothing while it launches, ask while its
/// terminal runs a process that closing would cut off, and otherwise close at
/// once. An agent waiting for the user loses nothing: its session resumes.
enum CloseRequest: Equatable {
    case ignore, ask, close

    init(isLaunching: Bool, isRunning: Bool, processRuns: Bool, agentIdle: Bool = false) {
        self = isLaunching ? .ignore : isRunning && processRuns && !agentIdle ? .ask : .close
    }
}

/// The seed used to construct an `AppModel` (from persistence or, in Debug,
/// from a `-state` fixture).
struct AppInitialState {
    var store: ProjectStore
    var configErrors: [String] = []  // fixtures: the Ghostty messages to show
    var commands: [UUID: String] = [:]  // per-tab command override (fixtures)
    var phases: [UUID: TabPhase] = [:]  // per-tab phase (fixtures)
    var launchErrors: [UUID: GitFailure] = [:]  // S13 fixtures
    var fetchWarnings: [UUID: FetchWarning] = [:]  // S14 fixtures
    var drafts: [UUID: NewWorkDraft] = [:]  // S2 to S4 fixtures
    var closeAlertTab: UUID? = nil  // S11 fixture
    var renamingTab: UUID? = nil  // S10 fixture
    var presentPicker: Bool = false
    var duplicateToPresent: DuplicateAlert? = nil
    var persistsStore = true  // fixtures never overwrite the user's store
    var removesMergedWork = true  // a unit test run never deletes the user's worktrees
    var sessions = ClaudeSessions.standard  // fixtures: a temporary session folder
    var closedWorkMessages: [String: ClosedWorkMessage] = [:]  // C4, C6 to C8 fixtures
    var agentStatus: [UUID: AgentStatus] = [:]  // A1 to A6, N1 to N4 fixtures
    var hookSocketPath = HookServer.defaultPath  // E1 fixture: a path the socket cannot take
    var codexHooksURL = CodexHooks.defaultURL  // fixtures: a temporary file, never the user's
    var asksNotificationPermission = true  // fixtures other than N4 never ask
    var stillArcs = false  // A5 fixture: Reduce Motion's still arc
    var scheduledSignals: [ScheduledSignal] = []  // N1 to N4 fixtures
    var scheduledNotifications: [AgentNotification] = []  // N3 fixture: a tab gone after a relaunch
    var worktreeSkips: [WorktreeMigration.Skip] = []  // worktrees the launch left in their old folder
    var sidebarVisible = true  // feedback F2 fixture: the sidebar hidden
    var feedback: FeedbackDraft? = nil  // feedback F3 to F7 fixtures: the sheet open
    var checkoutStates: [String: CheckoutState] = [:]  // W1 to W6 fixtures: checkouts that git does not read
    var gitHubUser: GitHubUser? = nil  // the stored GitHub profile; g2 fixture: a user with no avatar
    var refreshesGitHubUser = false  // only a launch from persistence asks GitHub, outside unit tests
    var signIn: SignInState? = nil  // g3 fixture: the sign-in sheet open

    static func fromPersistence() -> AppInitialState {
        var initial = AppInitialState(store: ProjectPersistence.loadStore())
        initial.gitHubUser = GitHubAccount.storedUser()
        initial.refreshesGitHubUser = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        // A unit test run hosts the app: it never writes the user's Codex hooks file or asks for permission.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            initial.codexHooksURL = FileManager.default.temporaryDirectory.appendingPathComponent(
                "WorkbenchTestCodex/hooks.json"
            )
            initial.asksNotificationPermission = false
            initial.removesMergedWork = false
        } else if !UserDefaults.standard.bool(forKey: WorktreeMigration.doneKey) {
            // Once, before any terminal starts. Each build has its own defaults and its own store.
            let loaded = initial.store
            initial.worktreeSkips = WorktreeMigration.run(store: &initial.store, sessions: initial.sessions)
            if initial.store != loaded { try? ProjectPersistence.saveStore(initial.store) }
            UserDefaults.standard.set(true, forKey: WorktreeMigration.doneKey)
        }
        return initial
    }
}

/// A fixture's agent signal, applied a few seconds after launch so the
/// design lead can switch to another app first (N1 to N4).
struct ScheduledSignal {
    static let delay: Duration = .seconds(5)
    let tabID: UUID
    let signal: AgentSignal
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
    var launchErrors: [UUID: GitFailure] = [:]
    /// Tabs an agent's open-tab request opened. While one launches, it shows
    /// only the progress, so its handoff text cannot be edited.
    var agentOpenedTabs: Set<UUID> = []
    var fetchWarnings: [UUID: FetchWarning] = [:]
    var configErrors: [String] = []
    var renamingTabID: UUID?
    /// The project whose sidebar row edits its name (decision 46).
    var renamingProjectID: UUID?
    var closeAlert: CloseTabAlert?
    /// Tabs whose merged-worktree check runs before they close; a second request waits for it.
    @ObservationIgnored private var closeChecks: Set<UUID> = []
    /// The window's colours, from the terminal's in the Ghostty configuration.
    let chrome: ChromePalette
    var duplicateAlert: DuplicateAlert?
    var isPresentingPicker = false
    /// Whether the projects sidebar shows.
    var sidebarVisible: Bool
    /// The Feedback sheet's opening text while the sheet shows (feedback S3 to S7).
    var feedbackDraft: FeedbackDraft?
    /// Whether the Settings sheet shows.
    var settingsShown = false
    /// The GitHub sign-in sheet's state while the sheet shows.
    var signIn: SignInState?
    /// The device flow behind the sign-in sheet. Cancelled when the sheet closes.
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private let refreshesGitHubUser: Bool
    /// The signed-in GitHub user, at the bottom of the sidebar.
    var gitHubUser: GitHubUser?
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
    /// Whether each project's repository has a commit, from the same refresh as its root.
    private(set) var repositoryHasCommits: [UUID: Bool] = [:]

    /// One surface per tab, created when the tab starts and kept alive until it closes.
    private(set) var surfaces: [UUID: TerminalSurface] = [:]

    /// Per project, its Closed work rows, newest first (C1, C2); nil until git answers.
    private(set) var closedWork: [UUID: [ClosedWorkItem]] = [:]
    /// Per row ID, what the row shows in place (C4, C6 to C8).
    var closedWorkMessages: [String: ClosedWorkMessage] = [:]
    /// Relaunched Claude tabs that offer Resume above the terminal (C10), with
    /// the session, whose recap the bar shows.
    private(set) var resumeOffers: [UUID: ClaudeSession] = [:]
    /// Per Markdown tab, a number that increases each time its file changes on disk.
    private(set) var markdownVersions: [UUID: Int] = [:]
    /// One watcher per folder that holds an open Markdown tab's file, keyed by the canonical folder.
    @ObservationIgnored private var markdownWatchers: [String: FolderWatcher] = [:]
    /// Claude's session files.
    let sessions: ClaudeSessions
    @ObservationIgnored private var closedWorkGeneration: [UUID: Int] = [:]

    // MARK: Agent status (A1 to A6, N1 to N4, E1)

    /// Each tab's agent and what it does; a tab with none shows no status (A4).
    private(set) var agentStatus: [UUID: AgentStatus]
    /// E1: why the hook socket could not start this launch.
    private(set) var hooksOffError: HookServerError?
    /// The worktrees this launch left in their old folder, and why.
    let worktreeSkips: [WorktreeMigration.Skip]
    /// A5 fixture: arcs stay still as with Reduce Motion.
    let stillArcs: Bool
    @ObservationIgnored private var hookServer: HookServer?
    @ObservationIgnored private var notifier: AgentNotifier?
    /// One process-exit watch per tab with an agent: its exit is A4.
    @ObservationIgnored private var agentExitWatches: [UUID: any DispatchSourceProcess] = [:]
    /// Each terminal's last progress report, so only a start or a clear counts.
    @ObservationIgnored private var progressShows: [UUID: Bool] = [:]
    private let hookSocketPath: String
    private let codexHooksURL: URL
    private let asksNotificationPermission: Bool
    private let scheduledSignals: [ScheduledSignal]
    private let scheduledNotifications: [AgentNotification]
    #if DEBUG
    /// The agent-status probe's log of hook messages and terminal signals.
    @ObservationIgnored var signalLog: ((String) -> Void)?
    #endif

    // MARK: Checkouts (spec "Checkout warnings")

    /// Each checkout's state, by its top folder.
    var checkoutStates: [String: CheckoutState] = [:]
    /// Whether GitHub can say a branch merged, from the last read that asked it.
    var gitHubAccess = GitHubAccess.unknown
    /// Dismissed warnings, by `CheckoutWarningKey`: the checkout's fingerprint at Dismiss.
    var dismissedWarnings: [String: String] = [:]
    /// Tabs whose Fix prompt is pasted, with the checkout's fingerprint then.
    var pastedFixes: [UUID: String] = [:]
    /// Fixtures: the states are preset, and git does not read them.
    let checkoutsArePreset: Bool
    @ObservationIgnored var checkoutReads: Set<String> = []
    @ObservationIgnored var checkoutTimer: Timer?

    /// Session-file watchers for `/rename`, by tab (decision 85).
    @ObservationIgnored private var titleWatchers: [UUID: (adoptSince: Date?, watcher: SessionTitleWatcher)] = [:]
    /// When each tab's terminal started this launch: sessions started after it are the tab's (decision 88).
    @ObservationIgnored private var terminalStarted: [UUID: Date] = [:]
    /// Tabs started with no prompt, which Claude names from the session's
    /// first prompts: the name given at launch and the prompts so far.
    @ObservationIgnored private var unnamedTabs: [UUID: (name: String, prompts: [String])] = [:]
    private let commands: [UUID: String]
    /// The line typed into a starting agent's shell: the launch with its prompt, or a resume.
    @ObservationIgnored var commandLines: [UUID: String] = [:]
    /// A starting agent's prompt, which its shell holds in `WorkNaming.promptVariable`.
    @ObservationIgnored private var launchPrompts: [UUID: String] = [:]
    /// A starting custom agent's command line, for its progress and S15. The tab
    /// itself is a Terminal tab, so a relaunch starts its shell (decision: custom agents).
    @ObservationIgnored private var customCommands: [UUID: String] = [:]
    /// The tabs whose header follows a launch: it shows its badges and notices in turn (`TabHeaderView`).
    @ObservationIgnored var headerReveals: Set<UUID> = []
    /// Until when a launching tab's terminal waits, so the new-work tab's motion ends first.
    @ObservationIgnored private var terminalHolds: [UUID: Date] = [:]
    private let presetPhases: [UUID: TabPhase]
    private let presentPickerOnStart: Bool
    private let duplicateOnStart: DuplicateAlert?
    private let closeAlertOnStart: UUID?
    private let feedbackOnStart: FeedbackDraft?
    private let signInOnStart: SignInState?
    private let renameOnStart: UUID?
    private let persistsStore: Bool
    private let testsAllowCleanup: Bool
    /// Whether merged worktrees are removed: off in a unit test run, and when the user turns the setting off.
    private var removesMergedWork: Bool {
        testsAllowCleanup && AppSettings.isOn(AppSettings.removeMergedWorktrees)
    }
    @ObservationIgnored private var didStart = false
    /// Whether `start` has run, so a Markdown file from Finder can open at once.
    var hasStarted: Bool { didStart }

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
        self.sidebarVisible = initial.sidebarVisible
        self.feedbackOnStart = initial.feedback
        self.signInOnStart = initial.signIn
        self.renameOnStart = initial.renamingTab
        self.persistsStore = initial.persistsStore
        self.testsAllowCleanup = initial.removesMergedWork
        self.sessions = initial.sessions
        self.closedWorkMessages = initial.closedWorkMessages
        self.agentStatus = initial.agentStatus
        self.hookSocketPath = initial.hookSocketPath
        self.codexHooksURL = initial.codexHooksURL
        self.asksNotificationPermission = initial.asksNotificationPermission
        self.stillArcs = initial.stillArcs
        self.scheduledSignals = initial.scheduledSignals
        self.scheduledNotifications = initial.scheduledNotifications
        self.worktreeSkips = initial.worktreeSkips
        self.checkoutStates = initial.checkoutStates
        self.checkoutsArePreset = !initial.checkoutStates.isEmpty
        self.gitHubUser = initial.gitHubUser
        self.refreshesGitHubUser = initial.refreshesGitHubUser
        let runtime = GhosttyRuntime()
        self.runtime = runtime
        self.chrome = ChromePalette.from(background: runtime.background, foreground: runtime.foreground)
        self.configErrors = initial.configErrors.isEmpty ? runtime.diagnostics : initial.configErrors
        runtime.delegate = self
        AppDelegate.model = self
        // The centre's delegate from the start, so banners and clicks reach Workbench.
        notifier = AgentNotifier(
            isInFocus: { [weak self] in self?.isInFocus(tabID: $0) ?? false },
            open: { [weak self] in self?.reveal(tabID: $0) }
        )
    }

    /// Starts every tab's terminal. Called once the window is up, so the
    /// renderer's display link can be created (creating it before the window
    /// exists fails on macOS and leaves the terminal black). A relaunched tab
    /// starts a new login shell in its folder; Claude does not restart (S16).
    func start() {
        guard !didStart else { return }
        didStart = true

        store.ensureTabs()
        startAgentHooks()
        for project in store.projects { refreshRepository(of: project) }
        for tab in store.allTabs where !tab.isNewWork && !tab.isMarkdown && presetPhases[tab.id] == nil {
            startSurface(for: tab)
        }
        offerResume()
        syncTitleWatchers()
        for file in AppDelegate.pendingMarkdownFiles { openMarkdown(file: file, fromTab: nil) }
        AppDelegate.pendingMarkdownFiles = []
        syncMarkdownWatchers()
        if let id = store.selectedProjectID {
            refreshClosedWork(of: id)
            refreshCheckouts(ofProject: id)
        }
        startCheckoutTimer()
        refreshGitHubUser()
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
            DispatchQueue.main.async { [weak self] in self?.presentCloseAlert(tabID: id) }
        }
        if let draft = feedbackOnStart {
            DispatchQueue.main.async { [weak self] in self?.feedbackDraft = draft }
        }
        if let state = signInOnStart {
            DispatchQueue.main.async { [weak self] in self?.signIn = state }
        }
        renamingTabID = renameOnStart
        #if DEBUG
        // `-renameProject YES` opens with the selected project's row in rename mode, for screenshots.
        if UserDefaults.standard.bool(forKey: "renameProject") { renamingProjectID = store.selectedProjectID }
        #endif
    }

    // MARK: - Tab state

    func phase(of tab: WorkTab) -> TabPhase {
        if tab.isMarkdown { return .document }
        return tabPhases[tab.id] ?? (tab.isNewWork ? .newWork : .running)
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

    /// Whether new work in the project can have a worktree: a git repository
    /// with a commit to start from. Until git answers, a repository is assumed to have one.
    func canCreateWorktree(_ project: Project) -> Bool {
        isRepository(project) && repositoryHasCommits[project.id] != false
    }

    /// Asks git again, off the main actor. Called when a new-work tab opens.
    func refreshRepository(of project: Project) {
        let id = project.id
        let folder = project.folderPath
        guard FileManager.default.fileExists(atPath: folder) else { return }
        Task { [weak self] in
            let (root, hasCommits) = await Task.detached { () -> (String, Bool) in
                let root = Git.repositoryRoot(of: folder) ?? ""
                return (root, !root.isEmpty && Git.hasCommits(in: root))
            }.value
            self?.repositoryRoots[id] = root
            self?.repositoryHasCommits[id] = hasCommits
        }
    }

    /// When the selected tab is a new-work tab: asks git again, and lists the
    /// project's Closed work.
    private func refreshRepositoryIfNewWork() {
        guard let project = store.selectedProject, project.selectedTab?.isNewWork == true else { return }
        refreshRepository(of: project)
        refreshClosedWork(of: project.id)
    }

    // MARK: - Surfaces

    /// Starts the tab's terminal in its folder: the login shell, with `initialInput` typed into it.
    private func startSurface(for tab: WorkTab, initialInput: String? = nil) {
        guard !tab.isMarkdown, let folder = tab.folderPath else { return }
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
            initialInput: initialInput,
            environment: AgentHooks.environment(
                tabID: tab.id,
                socketPath: hookSocketPath,
                folder: AgentHooks.defaultFolder
            )
                + (launchPrompts[tab.id].map { [(WorkNaming.promptVariable, $0)] } ?? [])
        )
        guard let surface else {
            tabPhases[tab.id] = .failedToStart("")
            return
        }
        surfaceView.ghosttySurface = surface
        terminalStarted[tab.id] = Date()
        // A tab that was launching slides into its header and terminal. Any other start has no motion.
        var motion: Animation?
        if case .launching = tabPhases[tab.id], !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            motion = Theme.Motion.launch
            headerReveals.insert(tab.id)
        }
        withAnimation(motion) {
            surfaces[tab.id] = surfaceView
            tabPhases[tab.id] = .running
        }
        applySelection()
        syncTitleWatchers()
    }

    private func freeSurface(for tabID: UUID) {
        terminalStarted[tabID] = nil
        endAgent(inTab: tabID)
        progressShows[tabID] = nil
        defer { syncTitleWatchers() }
        guard let surfaceView = surfaces.removeValue(forKey: tabID) else { return }
        if let surface = surfaceView.ghosttySurface {
            ghostty_surface_free(surface)
        }
        surfaceView.ghosttySurface = nil
    }

    /// Sets occlusion and focus on every surface to match the selection. The
    /// selected terminal becomes first responder; a selected non-terminal tab
    /// takes it from a hidden terminal, so typing never reaches one.
    func applySelection() {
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
            focusedProjectID != nil || focusedTabID != nil
        {
            return
        }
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
        refreshCheckouts(ofProject: projectID)
        applySelection()
        persist()
    }

    func select(tabID: UUID) {
        guard let project = store.project(containingTab: tabID) else { return }
        store.selectTab(tabID, in: project.id)
        notifier?.removeDelivered(forTab: tabID)
        renamingTabID = nil
        refreshRepositoryIfNewWork()
        refreshCheckouts(ofProject: project.id)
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

    /// A dragged tab dropped at `index` in its project's tab bar (issue 3).
    func moveTab(_ tabID: UUID, to index: Int) {
        store.moveTab(tabID, to: index)
        persist()
    }

    /// A dragged project dropped at `index` in the sidebar.
    func moveProject(_ projectID: UUID, to index: Int) {
        store.moveProject(projectID, to: index)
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

    /// The sidebar's Feedback button and Help > Send Feedback…: opens the
    /// Feedback sheet empty, with Bug selected (feedback S3).
    func presentFeedback() {
        if feedbackDraft == nil, !settingsShown, signIn == nil { feedbackDraft = FeedbackDraft() }
    }

    /// The sidebar's Settings button and Workbench > Settings…. One sheet shows at a time.
    func presentSettings() {
        if feedbackDraft == nil, signIn == nil { settingsShown = true }
    }

    // MARK: GitHub sign-in (spec "GitHub sign-in")

    /// Sign in to GitHub, and the sheet's Try Again: asks GitHub for a device
    /// code, shows it, and polls until the user allows or refuses the sign-in.
    func presentSignIn() {
        guard feedbackDraft == nil, !settingsShown else { return }
        signInTask?.cancel()
        var state = signIn ?? SignInState(code: nil, phase: .requesting)
        state.code = nil
        state.phase = .requesting
        signIn = state
        signInTask = Task { [weak self] in await self?.runSignIn() }
    }

    /// Cancel and Escape: stops the polling. Nothing is written afterwards.
    func cancelSignIn() {
        signInTask?.cancel()
        signInTask = nil
        signIn = nil
    }

    private func runSignIn() async {
        guard let code = try? await GitHubAccount.requestCode() else { return endSignIn(.unreachable) }
        guard !Task.isCancelled else { return }
        signIn?.code = code
        signIn?.phase = .waiting
        let answer = await GitHubAccount.waitForToken(
            interval: code.interval,
            poll: { await GitHubAccount.poll(code) },
            sleep: { try await Task.sleep(for: .seconds($0)) }
        )
        guard !Task.isCancelled else { return }
        switch answer {
        case .token(let token):
            // The profile first, so a failed request leaves no token without a user.
            guard let user = try? await GitHubAccount.fetchUser(token: token) else { return endSignIn(.unreachable) }
            guard !Task.isCancelled else { return }
            guard GitHubAccount.Keychain.standard.save(token: token) else { return endSignIn(.unreachable) }
            GitHubAccount.store(user)
            gitHubUser = user
            MergedPullRequests.shared.reset()
            gitHubAccess = .unknown
            signInTask = nil
            signIn = nil
            if let id = store.selectedProjectID { refreshCheckouts(ofProject: id) }
        case .expired: endSignIn(.expired)
        case .denied: endSignIn(.denied)
        default: endSignIn(.unreachable)
        }
    }

    private func endSignIn(_ phase: SignInState.Phase) {
        guard !Task.isCancelled else { return }
        signIn?.phase = phase
    }

    /// At launch, the profile again in the background (spec "Storage"). A refused
    /// token signs out; no network keeps the stored profile.
    private func refreshGitHubUser() {
        guard refreshesGitHubUser, let token = try? GitHubAccount.Keychain.standard.token() else { return }
        Task { [weak self] in
            do {
                let user = try await GitHubAccount.fetchUser(token: token)
                // A sign-in or a Log Out while the request was out wins.
                guard (try? GitHubAccount.Keychain.standard.token()) == token else { return }
                GitHubAccount.store(user)
                self?.gitHubUser = user
            } catch is GitHubAccount.Unauthorized {
                if (try? GitHubAccount.Keychain.standard.token()) == token { self?.signOut() }
            } catch {}
        }
    }

    /// Log Out, and a token GitHub refused: forgets the token and the profile.
    func signOut() {
        GitHubAccount.Keychain.standard.deleteToken()
        GitHubAccount.store(nil)
        gitHubUser = nil
        MergedPullRequests.shared.reset()
        gitHubAccess = .signedOut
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
            let window = view.window
        else { return false }
        return window.makeFirstResponder(view)
    }

    // MARK: - Launch (S5)

    /// Starts the new-work tab's work: names it, creates the worktree when
    /// asked, then starts the terminal in the folder.
    func launch(tabID: UUID, launcher: Launcher) {
        guard let project = store.project(containingTab: tabID),
            let tab = store.tab(tabID), phase(of: tab) == .newWork
        else { return }
        setAddedByFile(nil, project: project.id)
        let draft = draft(for: tabID)
        let prompt = draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let isRepository = isRepository(project)
        let useWorktree = canCreateWorktree(project) && draft.createWorktree
        let projectFolder = project.folderPath
        // The worktree is of the whole repository; the tab starts in the project's folder inside it.
        let repositoryRoot = repositoryRoots[project.id].flatMap { $0.isEmpty ? nil : $0 } ?? projectFolder
        let used = Set(project.tabs.filter { $0.id != tabID }.map(\.name))

        launchErrors[tabID] = nil
        // A custom agent's tab is a Terminal tab, so the release build reads the store.
        let agent: TabAgent = launcher == .claude ? .claude : .terminal
        // Claude starts with a session ID Workbench chooses, so Resume knows it.
        let sessionID = agent == .claude ? UUID().uuidString.lowercased() : nil
        // An agent starts with Workbench's request about the main checkout's
        // files before the prompt (spec "Checkout warnings"). The tab's name
        // still comes from the prompt alone.
        let agentPrompt = CheckoutWarningText.agentPrompt(
            prompt,
            main: isRepository ? checkoutState(for: repositoryRoot) : nil,
            createsWorktree: useWorktree,
            remote: Git.remote
        )
        if case .custom(let line) = launcher {
            customCommands[tabID] = line
            commandLines[tabID] = WorkNaming.customLine(command: line)
        } else {
            customCommands[tabID] = nil
            commandLines[tabID] = agent.command.map {
                WorkNaming.commandLine(command: $0, prompt: agentPrompt, sessionID: sessionID)
            }
        }
        launchPrompts[tabID] = agentPrompt
        store.updateTab(tabID) {
            $0.agent = agent
            $0.sessionID = sessionID
        }
        tabPhases[tabID] = .launching(
            !prompt.isEmpty ? .naming : useWorktree ? .worktree : .starting(agent: launcher.displayName)
        )

        Task { [weak self] in
            // Claude names the work from the prompt's intent; without a name
            // from Claude, the prompt's first words name it (issue 11).
            let intent = prompt.isEmpty ? nil : await Task.detached { IntentName.ask(prompt) }.value
            guard let self else { return }
            let name = WorkNaming.name(prompt: intent ?? prompt, agent: agent) { candidate in
                used.contains(WorkNaming.title(for: candidate))
                    || (useWorktree
                        && (Git.branchExists(candidate, in: projectFolder)
                            || FileManager.default.fileExists(
                                atPath: WorkNaming.worktreePath(repositoryRoot: repositoryRoot, name: candidate)
                            )))
            }
            self.store.updateTab(tabID) { $0.name = WorkNaming.title(for: name) }
            if prompt.isEmpty { self.unnamedTabs[tabID] = (WorkNaming.title(for: name), []) }
            let prepared = await Task.detached { () -> PreparedFolder in
                if useWorktree {
                    let created = Git.createWorktree(name: name, projectFolder: repositoryRoot) { step in
                        Task { @MainActor in
                            guard case .launching = self.tabPhases[tabID] else { return }
                            self.tabPhases[tabID] = .launching(step)
                        }
                    }
                    switch created {
                    case .success(let created):
                        let inside = Git.relativePath(of: projectFolder, in: repositoryRoot)
                        let path =
                            inside.isEmpty ? created.path : (created.path as NSString).appendingPathComponent(inside)
                        return .ready(
                            path: path,
                            branch: created.branch,
                            kind: .worktree,
                            warning: created.fetchWarning
                        )
                    case .failure(let failure):
                        return .failed(failure)
                    }
                }
                if isRepository {
                    return .ready(
                        path: projectFolder,
                        branch: Git.currentBranch(in: projectFolder),
                        kind: .mainCheckout,
                        warning: nil
                    )
                }
                return .ready(path: projectFolder, branch: nil, kind: .folder, warning: nil)
            }.value
            if let hold = self.terminalHolds.removeValue(forKey: tabID), hold > .now {
                try? await Task.sleep(for: .seconds(hold.timeIntervalSinceNow))
            }
            self.finishLaunch(tabID: tabID, prepared)
        }
    }

    /// The new-work tab asks the tab's terminal to wait `seconds` from now: its motion ends first.
    func holdTerminal(tabID: UUID, for seconds: TimeInterval) {
        terminalHolds[tabID] = .now + seconds
    }

    private func finishLaunch(tabID: UUID, _ prepared: PreparedFolder) {
        switch prepared {
        case .failed(let failure):
            // S13: back to the new-work tab, with the prompt kept, also for an agent's tab.
            agentOpenedTabs.remove(tabID)
            store.updateTab(tabID) { $0.name = "" }
            launchErrors[tabID] = failure
            // The worktree failed, so the option goes off: Claude and Terminal then start in the main checkout.
            drafts[tabID, default: NewWorkDraft()].createWorktree = false
            tabPhases[tabID] = .newWork
        case .ready(let path, let branch, let kind, let warning):
            store.updateTab(tabID) {
                $0.folderPath = path
                $0.branch = branch
                $0.kind = kind
            }
            fetchWarnings[tabID] = warning
            persist()
            startAgent(tabID: tabID)
        }
    }

    /// Starts the tab's terminal. For an agent it first checks that the user's
    /// shell finds the command (S15), then types the command into the login shell.
    func startAgent(tabID: UUID) {
        guard let tab = store.tab(tabID) else { return }
        let custom = customCommands[tabID]
        guard let command = custom.flatMap(Launcher.commandName(in:)) ?? tab.agent.command else {
            // A terminal tab types its line, if any, with no Return: Log in to GitHub.
            startSurface(for: tab, initialInput: custom == nil ? commandLines[tabID] : nil)
            return
        }
        tabPhases[tabID] = .launching(
            .starting(agent: custom.map { Launcher.custom($0).displayName } ?? tab.agent.displayName)
        )
        let line = commandLines[tabID] ?? WorkNaming.commandLine(command: command, prompt: "")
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

    /// An agent's open-tab request: a tab in the asking tab's project that
    /// starts Claude with the handoff text. Workbench switches to the new tab.
    /// Returns nil when the tab starts launching, or the reason it did not.
    func openTab(_ request: OpenTabRequest) -> String? {
        guard let project = store.project(containingTab: request.tabID) else {
            return "The tab that asked is no longer open in Workbench."
        }
        guard !request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "The handoff text is empty."
        }
        guard let tab = store.addNewWorkTab(to: project.id) else {
            return "The tab that asked is no longer open in Workbench."
        }
        drafts[tab.id] = NewWorkDraft(prompt: request.text, createWorktree: true)
        agentOpenedTabs.insert(tab.id)
        launch(tabID: tab.id, launcher: .claude)
        store.selectedProjectID = project.id
        select(tabID: tab.id)
        return nil
    }

    // MARK: - Launch buttons

    /// Adds a launch button for `command` once the user's login shell finds it.
    /// Exactly `claude` brings back the built-in Claude button.
    func addLauncher(command: String) async -> AddLauncherResult {
        let line = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let launcher: Launcher = line == "claude" ? .claude : .custom(line)
        guard !store.launchers.contains(launcher) else { return .duplicate }
        guard let name = Launcher.commandName(in: line) else { return .invalid }
        // A check that timed out adds nothing: the button would start a command the shell may not have.
        guard await Task.detached(operation: { AgentCommand.check(name) }).value == .found else {
            return .notFound(name)
        }
        guard store.addLauncher(launcher) else { return .duplicate }
        persist()
        return .added
    }

    /// The installed agents the Add modal offers, from one login-shell call.
    func installedAgentSuggestions() async -> [Launcher] {
        let names = ["claude"] + AgentBrand.all.map(\.command)
        let installed = await Task.detached { AgentCommand.installed(names) }.value
        return AgentBrand.suggestions(installed: installed, current: store.launchers)
    }

    /// An agent the shell just found: added with no second check.
    func addInstalled(_ launcher: Launcher) {
        guard store.addLauncher(launcher) else { return }
        persist()
    }

    func removeLauncher(_ launcher: Launcher) {
        store.removeLauncher(launcher)
        persist()
    }

    func moveLauncher(_ launcher: Launcher, to index: Int) {
        store.moveLauncher(launcher, to: index)
        persist()
    }

    /// S15 "Try Again": the same command with the same prompt.
    func retryAgent(tabID: UUID) {
        startAgent(tabID: tabID)
    }

    // MARK: - S10 / rename

    func beginRename(tabID: UUID) {
        guard let tab = store.tab(tabID), tab.canRename else { return }
        renamingProjectID = nil
        renamingTabID = tabID
    }

    /// "Rename Tab": the selected tab, unless it is the new-work tab or a Markdown tab.
    var canRenameActiveTab: Bool { activeTab?.canRename ?? false }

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

    /// Closes the tab, asking first when Ghostty says a process other than an idle
    /// agent is running, or when closing it lets the cleanup move a merged
    /// worktree to the Trash.
    func requestClose(tabID: UUID) {
        guard let tab = store.tab(tabID), !closeChecks.contains(tabID) else { return }
        var isLaunching = false
        if case .launching = phase(of: tab) { isLaunching = true }
        let processRuns = surfaces[tabID]?.ghosttySurface.map { ghostty_surface_needs_confirm_quit($0) } ?? false
        // An agent mid-turn, or asking for permission, is not idle.
        let agentIdle =
            processRuns && [nil, .yourTurn].contains(agentStatus[tabID]?.activity)
            && ForegroundProcess.agent(inTab: tabID) != nil
        let request = CloseRequest(
            isLaunching: isLaunching,
            isRunning: phase(of: tab) == .running,
            processRuns: processRuns,
            agentIdle: agentIdle
        )
        guard request != .ignore else { return }
        let asks = request == .ask
        // Only Workbench's own worktrees, in `.worktree`, are ever removed.
        guard removesMergedWork, let folder = tab.folderPath,
            folder.contains("/\(WorkNaming.worktreeFolder)/"),
            let project = cleanupProject(forTab: tabID), project.addedByFile != true
        else { return asks ? presentCloseAlert(tabID: tabID) : closeTab(tabID: tabID) }
        let context = ClosedWork.Context(
            projectFolder: project.folderPath,
            openFolders: store.allTabs.filter { $0.id != tabID }.compactMap(\.folderPath),
            stored: project.closedTabs,
            sessions: sessions
        )
        let kept = store.projects.flatMap { [$0.folderPath] + $0.closedTabs.map(\.folderPath) }
        closeChecks.insert(tabID)
        Task { [weak self] in
            let branch = await Task.detached {
                // Workbench and Workbench Beta keep separate stores: the other build's tabs count too.
                var check = context
                check.keptFolders =
                    kept + ProjectPersistence.folders(inStoreAt: ProjectPersistence.otherBuildProjectsURL)
                return ClosedWork.branchRemovedByClosing(folder: folder, context: check)
            }.value
            guard let self else { return }
            self.closeChecks.remove(tabID)
            guard self.store.tab(tabID) != nil else { return }
            if let branch {
                self.presentCloseAlert(tabID: tabID, mergedBranch: branch, processRuns: asks)
            } else if asks {
                self.presentCloseAlert(tabID: tabID)
            } else {
                self.closeTab(tabID: tabID)
            }
        }
    }

    /// S11: asks as a sheet on the window, as the quit alert does (S18). The
    /// SwiftUI `.alert` on the tab bar never presented, so a tab running a
    /// process could not close.
    private func presentCloseAlert(tabID: UUID, mergedBranch: String? = nil, processRuns: Bool = true) {
        guard closeAlert == nil,
            let window = surfaces[tabID]?.window ?? NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible)
        else { return }
        closeAlert = CloseTabAlert(tabID: tabID)
        let alert = NSAlert()
        // The title states what closing does; the body, where the work goes.
        if let mergedBranch {
            alert.messageText = L10n.closeAlertTitleMerged
            alert.informativeText = [
                L10n.closeBodyMergedWorktree(mergedBranch), processRuns ? L10n.closeBodyProcessStops : nil,
            ].compactMap { $0 }.joined(separator: " ")
        } else {
            alert.messageText = L10n.closeAlertTitle
            alert.informativeText = CloseAlertBody(tab: store.tab(tabID)).text
        }
        alert.addButton(withTitle: L10n.closeAlertClose)  // default
        alert.addButton(withTitle: L10n.cancel)
        alert.beginSheetModal(for: window) { [weak self] response in
            self?.closeAlert = nil
            if response == .alertFirstButtonReturn { self?.closeTab(tabID: tabID) }
        }
    }

    /// Whether the tab's close button, Command-W and "Close Tab" close it (decision 35).
    func canClose(tabID: UUID) -> Bool {
        store.project(containingTab: tabID)?.canClose(tabID) ?? false
    }

    /// Whether "Close Tab" is enabled. With one tab, the focused tab is the selected one.
    var canCloseActiveTab: Bool { activeTab.map { canClose(tabID: $0.id) } ?? false }

    /// Ends the terminal and removes the tab. The worktree and branch stay on
    /// disk, unless the branch is merged and the worktree has no changes
    /// (issue 10); a Claude tab in the main checkout or a folder leaves a Closed work row (C11).
    func closeTab(tabID: UUID) {
        guard canClose(tabID: tabID), let project = store.project(containingTab: tabID) else { return }
        let cleanup = cleanupProject(forTab: tabID) ?? project
        if let tab = store.tab(tabID), tab.agent == .claude, let sessionID = tab.sessionID,
            let folder = tab.folderPath, let kind = tab.kind, kind != .worktree,
            sessions.exists(id: sessionID, in: folder)
        {
            store.addClosedTab(
                ClosedTab(
                    name: tab.name,
                    folderPath: folder,
                    branch: tab.liveBranch,
                    kind: kind,
                    sessionID: sessionID,
                    claudeTitle: tab.claudeTitle,
                    lastFolderPath: tab.movedFrom == nil ? nil : tab.currentFolderPath
                ),
                to: project.id
            )
        }
        if let tab = store.tab(tabID), tab.kind == .worktree, let branch = tab.branch {
            store.restoreClosedWork(branch: branch, in: project.id)
        }
        closeAlert = nil
        if renamingTabID == tabID { renamingTabID = nil }
        freeSurface(for: tabID)
        tabPhases.removeValue(forKey: tabID)
        drafts.removeValue(forKey: tabID)
        agentOpenedTabs.remove(tabID)
        launchErrors.removeValue(forKey: tabID)
        fetchWarnings.removeValue(forKey: tabID)
        pastedFixes.removeValue(forKey: tabID)
        dismissedWarnings.removeValue(forKey: CheckoutWarningKey.tab(tabID))
        dismissedWarnings.removeValue(forKey: CheckoutWarningKey.gitHub(tabID))
        commandLines.removeValue(forKey: tabID)
        launchPrompts.removeValue(forKey: tabID)
        customCommands.removeValue(forKey: tabID)
        resumeOffers.removeValue(forKey: tabID)
        markdownVersions.removeValue(forKey: tabID)
        unnamedTabs.removeValue(forKey: tabID)
        store.closeTab(tabID)
        syncMarkdownWatchers()
        // Issue 10: the refresh moves a merged worktree with no changes to the Trash.
        refreshClosedWork(of: cleanup.id)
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
            setAddedByFile(nil, project: existing.id)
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
            agentOpenedTabs.remove(tab.id)
            launchErrors.removeValue(forKey: tab.id)
            fetchWarnings.removeValue(forKey: tab.id)
            commandLines.removeValue(forKey: tab.id)
            launchPrompts.removeValue(forKey: tab.id)
            customCommands.removeValue(forKey: tab.id)
            resumeOffers.removeValue(forKey: tab.id)
            markdownVersions.removeValue(forKey: tab.id)
        }
        store.removeProject(id: id)
        syncMarkdownWatchers()
        applySelection()
        persist()
    }

    // MARK: - Closed work (C1 to C5, C8, C9)

    /// Removes merged worktrees, then lists the project's Closed work again,
    /// off the main actor. The list may fill in after the tab shows; only the
    /// latest answer is kept.
    func refreshClosedWork(of projectID: UUID) {
        guard let project = store.projects.first(where: { $0.id == projectID }), project.addedByFile != true
        else { return }
        let context = ClosedWork.Context(
            projectFolder: project.folderPath,
            openFolders: store.allTabs.compactMap(\.folderPath),
            stored: project.closedTabs,
            removed: Set(project.removedWork),
            sessions: sessions
        )
        let generation = closedWorkGeneration[projectID, default: 0] + 1
        closedWorkGeneration[projectID] = generation
        let removesMerged = removesMergedWork
        let kept = store.projects.flatMap { [$0.folderPath] + $0.closedTabs.map(\.folderPath) }
        Task { [weak self] in
            let items = await Task.detached {
                if removesMerged {
                    // Workbench and Workbench Beta keep separate stores: the other build's tabs count too.
                    var cleanup = context
                    cleanup.keptFolders =
                        kept + ProjectPersistence.folders(inStoreAt: ProjectPersistence.otherBuildProjectsURL)
                    ClosedWork.removeMergedWorktrees(cleanup)
                }
                return ClosedWork.list(context)
            }.value
            guard let self, self.closedWorkGeneration[projectID] == generation else { return }
            self.closedWork[projectID] = items
        }
    }

    /// C3: the new-work tab becomes a Claude tab in the row's folder, running
    /// `claude --resume`. A session file gone since the list was read shows C8.
    func resume(_ item: ClosedWorkItem, into tabID: UUID) {
        guard let session = item.session, let folder = item.folderPath else { return }
        let sessions = sessions
        let sessionFolder = item.sessionFolder ?? folder
        closedWorkMessages[item.id] = .busy
        Task { [weak self] in
            let exists = await Task.detached { sessions.exists(id: session.id, in: sessionFolder) }.value
            guard let self else { return }
            guard exists else {
                self.closedWorkMessages[item.id] = .resumeFailed(session.id)
                return
            }
            self.openTab(
                tabID,
                for: item,
                folder: folder,
                agent: .claude,
                sessionID: session.id,
                line: WorkNaming.resumeLine(sessionID: session.id)
            )
        }
    }

    /// C4: the new-work tab becomes a terminal in the row's folder. A branch
    /// row first gets a worktree for its branch, with no fetch.
    func open(_ item: ClosedWorkItem, into tabID: UUID) {
        if let folder = item.folderPath, item.kind != .missingWorktree {
            openTab(tabID, for: item, folder: folder, agent: .terminal, sessionID: nil, line: nil)
            return
        }
        guard let branch = item.branch, let project = store.project(containingTab: tabID) else { return }
        let projectFolder = project.folderPath
        closedWorkMessages[item.id] = .creatingWorktree
        Task { [weak self] in
            let result = await Task.detached { () -> Result<String, GitFailure> in
                guard let root = Git.repositoryRoot(of: projectFolder) else { return .failure(GitFailure(message: "")) }
                let inside = Git.relativePath(of: projectFolder, in: root)
                return ClosedWork.addWorktree(branch: branch, root: root).map {
                    inside.isEmpty ? $0 : ($0 as NSString).appendingPathComponent(inside)
                }
            }.value
            guard let self else { return }
            switch result {
            case .failure(let failure):
                self.closedWorkMessages[item.id] = .worktreeFailed(failure.message)
            case .success(let folder):
                self.openTab(tabID, for: item, folder: folder, agent: .terminal, sessionID: nil, line: nil)
            }
        }
    }

    /// Turns the new-work tab into a running tab for the row, named after it.
    private func openTab(
        _ tabID: UUID,
        for item: ClosedWorkItem,
        folder: String,
        agent: TabAgent,
        sessionID: String?,
        line: String?
    ) {
        guard let project = store.project(containingTab: tabID), let tab = store.tab(tabID),
            phase(of: tab) == .newWork
        else { return }
        let used = Set(project.tabs.filter { $0.id != tabID }.map(\.name))
        let name = WorkNaming.unique(item.name, isTaken: used.contains)
        let kind: FolderKind =
            switch item.kind {
            case .mainCheckout: item.storedKind ?? .mainCheckout
            case .folder: .folder
            case .worktree, .branch, .missingWorktree: .worktree
            }
        closedWorkMessages[item.id] = nil
        if let stored = item.storedSessionID { store.removeClosedTab(sessionID: stored, from: project.id) }
        store.updateTab(tabID) {
            $0.name = name
            $0.folderPath = folder
            $0.branch = item.branch
            $0.kind = kind
            $0.agent = agent
            $0.sessionID = sessionID
            // The row's name already holds the session's `/rename` title, if any.
            $0.claudeTitle = sessionID == nil ? nil : item.session?.customTitle
        }
        commandLines[tabID] = line
        launchPrompts[tabID] = nil
        customCommands[tabID] = nil
        persist()
        startAgent(tabID: tabID)
        refreshClosedWork(of: project.id)
    }

    /// C5 Remove. Workbench's own work is deleted from disk, after a
    /// confirmation when changes or unmerged commits would be lost. Any other
    /// row leaves the list and stays off it after a relaunch, and nothing on
    /// disk changes (decision 63).
    func remove(_ item: ClosedWorkItem, from projectID: UUID) {
        guard item.isOwnWork, let folder = store.projects.first(where: { $0.id == projectID })?.folderPath else {
            store.removeClosedWork(item, from: projectID)
            closedWorkMessages[item.id] = nil
            persist()
            refreshClosedWork(of: projectID)
            return
        }
        closedWorkMessages[item.id] = .busy
        Task { [weak self] in
            let loss = await Task.detached {
                Git.repositoryRoot(of: folder).map { ClosedWork.loss(of: item, root: $0) }
            }.value
            guard let self else { return }
            if loss?.isEmpty ?? true {
                self.confirmDelete(item, from: projectID)
            } else if let loss {
                self.closedWorkMessages[item.id] = .confirmDelete(loss)
            }
        }
    }

    /// Deletes the row's work: the worktree folder to the Trash, then the branch.
    func confirmDelete(_ item: ClosedWorkItem, from projectID: UUID) {
        guard let folder = store.projects.first(where: { $0.id == projectID })?.folderPath else { return }
        closedWorkMessages[item.id] = .busy
        Task { [weak self] in
            let result = await Task.detached { () -> Result<Void, GitFailure> in
                guard let root = Git.repositoryRoot(of: folder) else { return .failure(GitFailure(message: "")) }
                return ClosedWork.delete(item, root: root)
            }.value
            guard let self else { return }
            switch result {
            case .success:
                self.closedWorkMessages[item.id] = nil
                self.refreshClosedWork(of: projectID)
            case .failure(let failure):
                self.closedWorkMessages[item.id] = .deleteFailed(failure.message)
            }
        }
    }

    func cancelDelete(_ item: ClosedWorkItem) {
        closedWorkMessages[item.id] = nil
    }

    // MARK: - C10 / relaunched Claude tabs

    /// Each relaunched Claude tab whose session file is still there offers
    /// Resume above its terminal. A worktree tab with no stored ID takes the
    /// newest session in its folder.
    private func offerResume() {
        let tabs = store.allTabs.filter { $0.agent == .claude && !$0.isNewWork && presetPhases[$0.id] == nil }
            .map { ($0.id, $0.folderPath ?? "", $0.sessionID, $0.kind) }
        let sessions = sessions
        Task { [weak self] in
            let offers = await Task.detached { () -> [UUID: ClaudeSession] in
                var offers: [UUID: ClaudeSession] = [:]
                for (id, folder, sessionID, kind) in tabs {
                    // A session with no prompt, as after `/clear`, holds nothing to resume.
                    if let sessionID, let session = sessions.session(id: sessionID, in: folder) {
                        if session.firstPrompt != nil { offers[id] = session }
                    } else if sessionID == nil, kind == .worktree, let newest = sessions.newest(in: folder) {
                        offers[id] = newest
                    }
                }
                return offers
            }.value
            self?.resumeOffers = offers
        }
    }

    /// Whether the selected tab offers Resume (C10), for the menu item.
    var canResumeActiveTab: Bool { activeTab.map { resumeOffers[$0.id] != nil && phase(of: $0) == .running } ?? false }

    func resumeActiveTab() {
        guard let id = activeTab?.id else { return }
        resumeSession(tabID: id)
    }

    /// C10 Resume: types `claude --resume <id>` into the tab's shell, and the bar goes.
    func resumeSession(tabID: UUID) {
        guard let sessionID = resumeOffers[tabID]?.id, let surface = surfaces[tabID]?.ghosttySurface else { return }
        // Ghostty's `text:` action writes to the shell; `\n` is Zig string syntax for Return.
        let action = "text:" + WorkNaming.resumeLine(sessionID: sessionID).replacingOccurrences(of: "\n", with: "\\n")
        _ = action.withCString { ghostty_surface_binding_action(surface, $0, UInt(action.utf8.count)) }
        resumeOffers[tabID] = nil
        store.updateTab(tabID) { $0.sessionID = sessionID }
        persist()
    }

    // MARK: - S12 / restart shell

    /// A new login shell in the tab's folder. Claude does not restart.
    func restartShell(tabID: UUID) {
        guard let tab = store.tab(tabID), !tab.isMarkdown else { return }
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

    /// A terminal tab's current folder is the shell's. A Claude tab's comes
    /// from its hooks, and its shell stays where the tab started.
    func ghosttyWorkingDirectory(tabID: UUID, path: String) {
        guard let tab = store.tab(tabID), tab.agent == .terminal, agentStatus[tabID]?.hasHooks != true else { return }
        noteFolder(Self.folderPath(fromWorkingDirectory: path), forTab: tabID)
    }

    func ghosttyOpenMarkdown(tabID: UUID, file: URL) {
        // The setting sends the file to its app, which asks first, as any file a link opens does.
        guard AppSettings.isOn(AppSettings.markdownLinksInWorkbench) else {
            return LinkConfirmation.perform(.open(file), confirm: true, window: NSApp.keyWindow)
        }
        openMarkdown(file: file, fromTab: tabID)
    }

    func markdownClickFolders(tabID: UUID) -> [String] {
        guard let tab = store.tab(tabID), tab.agent != .terminal || agentStatus[tabID] != nil else { return [] }
        return [tab.liveFolderPath, tab.folderPath].compactMap { $0 }
    }

    /// Opens `file` in a Markdown tab: in the project of `tabID` when a tab's link was
    /// clicked, otherwise the project whose folder holds the file, otherwise the selected
    /// project. With no project, the file's folder becomes one. A tab already open on the
    /// file is selected.
    func openMarkdown(file: URL, fromTab tabID: UUID?) {
        var project =
            tabID.flatMap(store.project(containingTab:)) ?? store.project(containingPath: file.path)
            ?? store.selectedProject
        if project == nil {
            store.addProject(folderPath: file.deletingLastPathComponent().path)
            project = store.selectedProject
            if let id = project?.id { setAddedByFile(true, project: id) }
        }
        guard let project, let tab = store.openMarkdownTab(file: file.path, in: project.id) else { return }
        store.selectedProjectID = project.id
        select(tabID: tab.id)
        syncMarkdownWatchers()
    }

    private func setAddedByFile(_ value: Bool?, project id: UUID) {
        guard let index = store.projects.firstIndex(where: { $0.id == id }) else { return }
        store.projects[index].addedByFile = value
    }

    /// Keeps one `FolderWatcher` for each folder that holds an open Markdown tab's file.
    func syncMarkdownWatchers() {
        let folders = Set(
            store.allTabs.compactMap { $0.markdownFile }.map {
                (FolderWatcher.canonical($0) as NSString).deletingLastPathComponent
            }
        )
        for folder in markdownWatchers.keys where !folders.contains(folder) {
            markdownWatchers.removeValue(forKey: folder)?.stop()
        }
        for folder in folders where markdownWatchers[folder] == nil {
            markdownWatchers[folder] = FolderWatcher(folder: URL(fileURLWithPath: folder)) { [weak self] paths in
                Task { @MainActor in self?.markdownFilesChanged(paths) }
            }
        }
    }

    private func markdownFilesChanged(_ paths: Set<String>) {
        let changed = store.allTabs.filter {
            $0.markdownFile.map { paths.contains(FolderWatcher.canonical($0)) } ?? false
        }
        for tab in changed { markdownVersions[tab.id, default: 0] += 1 }
    }

    /// A link clicked in a Markdown tab. Its text can differ from its target, as an OSC 8
    /// link's can, so it follows the same rules and asks first.
    func openDocumentLink(_ url: URL, fromTab tabID: UUID) {
        let action = Self.documentLinkAction(url, document: store.tab(tabID)?.markdownFile ?? "")
        if case .preview(let file) = action { return openMarkdown(file: file, fromTab: tabID) }
        LinkConfirmation.perform(
            action,
            confirm: GhosttyRuntime.linkNeedsConfirmation(action, osc8: true),
            window: NSApp.keyWindow
        )
    }

    /// A heading link in `document`, which MarkdownUI resolves to the document's folder
    /// or the document itself, does nothing: Markdown tabs do not scroll to headings.
    nonisolated static func documentLinkAction(_ url: URL, document: String) -> GhosttyRuntime.LinkAction {
        if url.isFileURL, url.fragment != nil {
            let file = WorkTab.resolved(document)
            let target = WorkTab.resolved(url.path)
            if target == file || target == (file as NSString).deletingLastPathComponent { return .ignore }
        }
        return GhosttyRuntime.linkAction(url.absoluteString)
    }

    /// The project whose cleanup can remove the tab's worktree: the tab's own, or, for a
    /// Markdown tab on a file outside it, the project that holds the file.
    func cleanupProject(forTab tabID: UUID) -> Project? {
        guard let own = store.project(containingTab: tabID) else { return nil }
        guard let folder = store.tab(tabID)?.folderPath else { return own }
        let target = WorkTab.resolved(folder)
        let ownFolder = WorkTab.resolved(own.folderPath)
        if target == ownFolder || target.hasPrefix(ownFolder + "/") { return own }
        return store.project(containingPath: folder) ?? own
    }

    func ghosttyChildExited(tabID: UUID) {
        guard tabPhases[tabID] == .running else { return }
        tabPhases[tabID] = .exited
    }

    /// Ghostty's `new_tab`, `close_tab` and `goto_tab` from a focused terminal
    /// (Command-T, Command-W, Command-1 to 9 and Command-Shift-[ and ]) run the menu's commands.
    func ghosttyNewTab() { addTab() }
    func ghosttyCloseTab() { closeSelectedTab() }
    func ghosttyGotoTab(_ selection: TabSelection) { selectTab(selection) }

    /// A new terminal is not in the window when `startSurface` selects it, so
    /// it takes the keyboard here, once SwiftUI has added it (issue 4).
    func terminalDidMoveToWindow() { applySelection() }

    /// A terminal's bell, desktop notification or progress report. An agent
    /// with hooks reports its own turns, so only its progress report counts:
    /// Escape and a denied permission send no `Stop` (feasibility 2). A tab
    /// with no known agent counts the signal when its foreground process is one.
    func ghosttyTerminalSignal(tabID: UUID, _ signal: TerminalSignal) {
        #if DEBUG
        signalLog?("terminal \(signal)")
        #endif
        let agentSignal: AgentSignal
        switch signal {
        case .bell, .notification:
            agentSignal = .turnEnded(lastMessage: nil)
        case .progress(let active):
            guard progressShows[tabID] != active else { return }
            progressShows[tabID] = active
            agentSignal = active ? .progressStarted : .progressCleared
        }
        if let status = agentStatus[tabID] {
            if status.hasHooks, case .turnEnded = agentSignal { return }
            apply(agentSignal, toTab: tabID)
            return
        }
        guard store.tab(tabID) != nil, let found = ForegroundProcess.agent(inTab: tabID) else { return }
        beginAgent(AgentStatus(agent: found.agent, pid: found.pid, hasHooks: false), inTab: tabID)
        apply(agentSignal, toTab: tabID)
    }

    // MARK: - Agent status (A1 to A6, N1 to N4, E1)

    /// Writes the hooks, adds Codex's entries, and opens the socket (E1 when it cannot).
    private func startAgentHooks() {
        do {
            try AgentHooks.install(in: AgentHooks.defaultFolder)
        } catch {
            hooksOffError = HookServerError(detail: error.localizedDescription)
        }
        let codexHooksURL = codexHooksURL
        Task.detached(priority: .utility) { CodexHooks.install(at: codexHooksURL) }
        switch HookServer.start(
            path: hookSocketPath,
            onMessage: { [weak self] in self?.receiveHook($0) },
            onOpenTab: { [weak self] request in
                // Not `self?.openTab(request) ?? …`: nil is also openTab's success.
                guard let self else { return "Workbench is closing." }
                return self.openTab(request)
            }
        ) {
        case .success(let server): hookServer = server
        case .failure(let error): hooksOffError = hooksOffError ?? error
        }
        // Coming back to Workbench shows the selected tab: its notifications go.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let tab = self.activeTab else { return }
                self.notifier?.removeDelivered(forTab: tab.id)
            }
        }
        // Fixtures' agents: Workbench's own process stands in for each.
        for (tabID, status) in agentStatus { beginAgent(status, inTab: tabID) }
        startFixtureSignals()
    }

    /// Quit: the socket's file and folder go.
    func stopAgentHooks() {
        hookServer?.stop()
        hookServer = nil
    }

    /// One hook message. The tab's agent is the first process in its
    /// terminal's foreground group that sends one; another process's hooks,
    /// such as a `claude -p` the agent runs, are ignored while it lives.
    private func receiveHook(_ message: HookMessage) {
        #if DEBUG
        signalLog?(
            "hook \(message.agent) pid \(message.pid) foreground=\(ForegroundProcess.isForeground(message.pid)) "
                + String(decoding: message.json.prefix(300), as: UTF8.self).replacingOccurrences(of: "\n", with: " ")
        )
        #endif
        guard store.tab(message.tabID) != nil, let signal = message.signal else { return }
        if let current = agentStatus[message.tabID], current.pid == message.pid {
            agentStatus[message.tabID]?.hasHooks = true
        } else {
            if let current = agentStatus[message.tabID], kill(current.pid, 0) == 0 { return }
            guard ForegroundProcess.isForeground(message.pid) else { return }
            beginAgent(AgentStatus(agent: message.agent, pid: message.pid, hasHooks: true), inTab: message.tabID)
        }
        apply(signal, toTab: message.tabID)
        // Every hook gives the agent's current folder; its branch is read again (spec "Current folder and branch").
        if let cwd = message.cwd {
            noteFolder(cwd, forTab: message.tabID)
        } else {
            refreshCheckout(forTab: message.tabID)
        }
    }

    /// An agent starts in a tab: its exit is watched, and macOS asks for
    /// notification permission the first time (N4).
    private func beginAgent(_ status: AgentStatus, inTab tabID: UUID) {
        agentStatus[tabID] = status
        if asksNotificationPermission { notifier?.requestPermission() }
        agentExitWatches[tabID]?.cancel()
        let pid = status.pid
        let watch = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        watch.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.agentExited(pid, inTab: tabID) }
        }
        agentExitWatches[tabID] = watch
        watch.resume()
        // Gone before the watch started.
        if kill(pid, 0) != 0 && errno == ESRCH { agentExited(pid, inTab: tabID) }
    }

    private func agentExited(_ pid: pid_t, inTab tabID: UUID) {
        guard agentStatus[tabID]?.pid == pid else { return }
        endAgent(inTab: tabID)
    }

    /// The tab shows no status (A4).
    private func endAgent(inTab tabID: UUID) {
        agentStatus[tabID] = nil
        agentExitWatches.removeValue(forKey: tabID)?.cancel()
    }

    /// Applies a signal to the tab's agent, and posts the notification the
    /// transition asks for when the rule allows it.
    func apply(_ signal: AgentSignal, toTab tabID: UUID) {
        guard let status = agentStatus[tabID] else { return }
        let (next, notice) = AgentStatusMachine.apply(signal, to: status)
        if next == nil {
            endAgent(inTab: tabID)
        } else {
            agentStatus[tabID] = next
        }
        guard let notice, let tab = store.tab(tabID), let project = store.project(containingTab: tabID),
            AgentNotificationRule.shouldPost(notice, appIsActive: NSApp.isActive, tabInFocus: isInFocus(tabID: tabID))
        else { return }
        notifier?.post(
            AgentNotification(notice, tabID: tabID, tabName: tab.name, projectName: project.name, agent: status.agent)
        )
    }

    /// Whether the user looks at the tab now: Workbench is active, a window
    /// of it is in front, and the tab is the one it shows.
    func isInFocus(tabID: UUID) -> Bool {
        NSApp.isActive && NSApp.keyWindow != nil && activeTab?.id == tabID
    }

    /// N3: a clicked notification brings Workbench forward with the tab
    /// selected in its window. A tab that is gone only brings Workbench forward.
    func reveal(tabID: UUID?) {
        NSApp.activate()
        NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        guard let tabID, let project = store.project(containingTab: tabID) else { return }
        if store.selectedProjectID != project.id { select(projectID: project.id) }
        select(tabID: tabID)
    }

    /// N1 to N4 fixtures: each scheduled signal a few seconds after launch.
    private func startFixtureSignals() {
        guard !scheduledSignals.isEmpty || !scheduledNotifications.isEmpty else { return }
        Task { [weak self] in
            try? await Task.sleep(for: ScheduledSignal.delay)
            guard let self else { return }
            for scheduled in self.scheduledSignals { self.apply(scheduled.signal, toTab: scheduled.tabID) }
            for notification in self.scheduledNotifications { self.notifier?.post(notification) }
        }
    }

    // MARK: - Persistence

    func persist() {
        syncTitleWatchers()
        guard persistsStore else { return }
        try? ProjectPersistence.saveStore(store)
    }

    // MARK: - Claude's /rename (decision 85)

    /// One watcher per tab with a running terminal, on the folder Claude writes
    /// the tab's sessions to (decision 88). It follows the tab's own session;
    /// when the tab is the only open tab in its folder, it also follows a
    /// session started there since the terminal started, as a `claude` typed by
    /// hand, so its `/rename` names the tab. A tab that closes drops its watcher.
    private func syncTitleWatchers() {
        let running = store.allTabs.filter { surfaces[$0.id] != nil && $0.folderPath != nil }
        let directories = Dictionary(
            uniqueKeysWithValues: running.map { ($0.id, sessions.directory(for: $0.folderPath!)) }
        )
        let tabsPerDirectory = Dictionary(grouping: directories.values, by: \.path).mapValues(\.count)
        var wanted: [UUID: (directory: URL, adoptSince: Date?)] = [:]
        for tab in running {
            guard let directory = directories[tab.id] else { continue }
            wanted[tab.id] = (directory, tabsPerDirectory[directory.path] == 1 ? terminalStarted[tab.id] : nil)
        }
        for (id, entry) in titleWatchers
        where wanted[id]?.directory != entry.watcher.directory || wanted[id]?.adoptSince != entry.adoptSince {
            entry.watcher.stop()
            titleWatchers[id] = nil
        }
        for tab in running {
            guard let (directory, adoptSince) = wanted[tab.id] else { continue }
            if let entry = titleWatchers[tab.id] {
                entry.watcher.prefer(tab.sessionID)
                continue
            }
            let id = tab.id
            let watcher = SessionTitleWatcher(
                directory: directory,
                preferredID: tab.sessionID,
                adoptSince: adoptSince,
                onSession: { [weak self] session in
                    Task { @MainActor in self?.adoptSession(session, forTab: id) }
                },
                onPrompt: { [weak self] prompt in
                    Task { @MainActor in self?.nameFromPrompt(prompt, tab: id) }
                },
                onTitle: { [weak self] title in
                    Task { @MainActor in self?.applyClaudeTitle(title, toTab: id) }
                }
            )
            titleWatchers[id] = (adoptSince, watcher)
        }
    }

    /// A Claude tab follows a session started by hand in its folder, or the
    /// new session after `/clear`, so Resume and Closed work use it. The
    /// session it replaces is listed under Closed work: each session is its
    /// own piece of work. A terminal tab only takes its `/rename`.
    private func adoptSession(_ sessionID: String, forTab tabID: UUID) {
        guard let tab = store.tab(tabID), tab.agent == .claude, tab.sessionID != sessionID else { return }
        // Issue 15: a new session instead of Resume ends the offer, and the offered session is the one replaced.
        let replaced = resumeOffers[tabID]?.id ?? tab.sessionID
        resumeOffers[tabID] = nil
        // Closed work leaves out a replaced session with no prompt in it.
        if let replaced, replaced != sessionID, let project = store.project(containingTab: tabID),
            let folder = tab.folderPath, let kind = tab.kind, sessions.exists(id: replaced, in: folder)
        {
            store.addClosedTab(
                ClosedTab(
                    name: tab.name,
                    folderPath: folder,
                    branch: tab.branch,
                    kind: kind,
                    sessionID: replaced,
                    claudeTitle: tab.claudeTitle
                ),
                to: project.id
            )
            refreshClosedWork(of: project.id)
        }
        store.updateTab(tabID) { $0.sessionID = sessionID }
        persist()
    }

    /// A tab started with no prompt takes a name from its session's first
    /// prompts: once they hold a few words, or after the third. The name
    /// stays when the user or Claude renamed the tab first.
    private func nameFromPrompt(_ prompt: String, tab tabID: UUID) {
        guard var entry = unnamedTabs[tabID] else { return }
        entry.prompts.append(prompt)
        let text = entry.prompts.joined(separator: "\n\n")
        guard
            text.split(whereSeparator: \.isWhitespace).count >= 6
                || entry.prompts.count >= SessionTitleWatcher.reportedPrompts
        else {
            unnamedTabs[tabID] = entry
            return
        }
        unnamedTabs[tabID] = nil
        Task { [weak self] in
            guard let intent = await Task.detached(operation: { IntentName.ask(text) }).value,
                let self, let tab = self.store.tab(tabID), tab.name == entry.name, tab.claudeTitle == nil,
                let project = self.store.project(containingTab: tabID)
            else { return }
            let used = Set(project.tabs.filter { $0.id != tabID }.map(\.name))
            // A taken name gets a number after a space, never a dash: `Fix tab drag 2`.
            var name = intent
            var n = 2
            while used.contains(name) {
                name = "\(intent) \(n)"
                n += 1
            }
            self.store.updateTab(tabID) { $0.name = name }
            self.persist()
        }
    }

    /// The tab takes the title as a Workbench rename would, stored and shown.
    /// A Workbench rename does not write to Claude's session file.
    func applyClaudeTitle(_ title: String, toTab tabID: UUID) {
        guard store.applyClaudeTitle(title, toTab: tabID) else { return }
        persist()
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
