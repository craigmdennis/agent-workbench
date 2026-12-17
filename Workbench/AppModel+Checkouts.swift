import AppKit
import Foundation
import GhosttyKit

/// The keys Dismiss stores a warning under.
enum CheckoutWarningKey {
    static func tab(_ id: UUID) -> String { "tab:\(id.uuidString)" }
    /// A tab's notice that `gh` cannot answer.
    static func gitHub(_ id: UUID) -> String { "gh:\(id.uuidString)" }
}

/// The agent a Fix button pastes into: its name, and its mark when it has one.
struct FixAgent: Equatable {
    let name: String
    let agent: TabAgent?
}

// MARK: - Current folder and branch, checkout warnings (spec)

extension AppModel {
    /// How often the selected project's checkouts are read again, besides each hook.
    static let checkoutInterval: TimeInterval = 10

    // MARK: Reading

    /// The checkout that contains `folder`: the state whose top folder is the
    /// longest that holds it.
    func checkoutState(for folder: String?) -> CheckoutState? {
        guard let folder else { return nil }
        let target = WorkTab.resolved(folder)
        return checkoutStates.values
            .filter {
                let top = WorkTab.resolved($0.path)
                return target == top || target.hasPrefix(top + "/")
            }
            .max { $0.path.count < $1.path.count }
    }

    func checkoutState(of tab: WorkTab) -> CheckoutState? { checkoutState(for: tab.liveFolderPath) }

    /// Reads the tab's current folder again, and updates its branch and kind.
    func refreshCheckout(forTab tabID: UUID) {
        guard let tab = store.tab(tabID), let folder = tab.liveFolderPath,
            store.project(containingTab: tabID)?.addedByFile != true
        else { return }
        // Any text printed in a terminal can carry OSC 7, and git runs commands
        // that a repository's own config names. So a terminal tab's folder is
        // read with git only in its start folder or inside its project's repository.
        if tab.agent == .terminal, !readsGit(folder, tab: tab) {
            guard tab.currentBranch != nil || tab.currentKind != .folder else { return }
            store.updateTab(tabID) {
                $0.currentBranch = nil
                $0.currentKind = .folder
            }
            persist()
            return
        }
        readCheckout(folder) { [weak self] state, head in
            guard let self, let tab = self.store.tab(tabID) else { return }
            let kind: FolderKind = state?.folderKind ?? .folder
            let branch = state == nil ? nil : head
            guard tab.currentBranch != branch || tab.currentKind != kind else { return }
            self.store.updateTab(tabID) {
                $0.currentBranch = branch
                $0.currentKind = kind
            }
            self.persist()
        }
    }

    /// The project's open tabs and its main checkout.
    func refreshCheckouts(ofProject projectID: UUID) {
        guard let project = store.projects.first(where: { $0.id == projectID }), project.addedByFile != true
        else { return }
        for tab in project.tabs where !tab.isNewWork && !tab.isMarkdown { refreshCheckout(forTab: tab.id) }
        let root = repositoryRoots[projectID].flatMap { $0.isEmpty ? nil : $0 } ?? project.folderPath
        readCheckout(root) { _, _ in }
    }

    /// While Workbench is active, the selected project's checkouts every few seconds.
    func startCheckoutTimer() {
        guard !checkoutsArePreset, checkoutTimer == nil else { return }
        checkoutTimer = Timer.scheduledTimer(withTimeInterval: Self.checkoutInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, NSApp.isActive, let id = self.store.selectedProjectID else { return }
                self.refreshCheckouts(ofProject: id)
            }
        }
    }

    /// Whether `folder` is the tab's start folder, or inside its project's
    /// folder or repository.
    func readsGit(_ folder: String, tab: WorkTab) -> Bool {
        guard !tab.isMarkdown else { return false }
        let target = WorkTab.resolved(folder)
        guard target != tab.folderPath.map(WorkTab.resolved) else { return true }
        guard let project = store.project(containingTab: tab.id) else { return false }
        let roots = [project.folderPath, repositoryRoots[project.id] ?? ""].filter { !$0.isEmpty }.map(WorkTab.resolved)
        return roots.contains { target == $0 || target.hasPrefix($0 + "/") }
    }

    /// Reads one folder off the main actor. A read already running for the folder is not repeated.
    private func readCheckout(_ folder: String, then done: @escaping (CheckoutState?, String?) -> Void) {
        guard !checkoutsArePreset else {
            done(checkoutState(for: folder), checkoutState(for: folder)?.branch)
            return
        }
        guard !checkoutReads.contains(folder), FileManager.default.fileExists(atPath: folder) else { return }
        checkoutReads.insert(folder)
        Task { [weak self] in
            let (state, head) = await Task.detached { () -> (CheckoutState?, String?) in
                let state = Checkouts.read(folder: folder)
                // A detached HEAD shows its commit's short hash in place of a branch.
                return (state, state.flatMap { $0.branch ?? Git.currentBranch(in: $0.path) })
            }.value
            guard let self else { return }
            self.checkoutReads.remove(folder)
            let access = MergedPullRequests.shared.access
            if self.gitHubAccess != access { self.gitHubAccess = access }
            if let state, self.checkoutStates[state.path] != state { self.checkoutStates[state.path] = state }
            done(state, head)
        }
    }

    // MARK: Current folder

    /// The agent or the shell reported a folder. The tab records it as its
    /// current folder when it differs from the folder it started in.
    func noteFolder(_ path: String, forTab tabID: UUID) {
        guard let tab = store.tab(tabID), let start = tab.folderPath else { return }
        let current: String? = WorkTab.resolved(path) == WorkTab.resolved(start) ? nil : path
        if tab.currentFolderPath != current {
            store.updateTab(tabID) { $0.currentFolderPath = current }
            persist()
        }
        refreshCheckout(forTab: tabID)
    }

    /// A `file://host/path` from OSC 7, or a plain path.
    nonisolated static func folderPath(fromWorkingDirectory text: String) -> String {
        guard let url = URL(string: text), url.isFileURL else { return text }
        return url.path
    }

    // MARK: Warnings

    /// The tab's warning, unless it was dismissed for the checkout's current state.
    func checkoutWarning(for tab: WorkTab) -> CheckoutWarningText? {
        guard runsAgent(tab), let state = checkoutState(of: tab),
            dismissedWarnings[CheckoutWarningKey.tab(tab.id)] != state.fingerprint
        else { return nil }
        return CheckoutWarningText(state: state, agent: fixAgent(for: tab)?.name)
    }

    /// The project's main checkout, as last read.
    private func mainCheckout(of project: Project) -> CheckoutState? {
        checkoutState(for: repositoryRoots[project.id].flatMap { $0.isEmpty ? nil : $0 } ?? project.folderPath)
    }

    /// The new-work tab's warning when work in the main checkout starts beside its files.
    func mainCheckoutNotice(for project: Project) -> (title: String, body: String)? {
        CheckoutWarningText.newWork(main: mainCheckout(of: project))
    }

    /// The hint when a new worktree leaves the main checkout's files behind.
    func newWorktreeHint(for project: Project) -> String? {
        CheckoutWarningText.newWorktreeHint(main: mainCheckout(of: project))
    }

    /// The new-work tab's notice that no merge can be found: `gh` is missing or signed out.
    var gitHubNotice: (title: String, body: String, logIn: Bool)? { CheckoutWarningText.gitHub(gitHubAccess) }

    /// The same notice in a tab's header, when the tab's checkout is on a branch
    /// other than the default branch: there a merge warning could be missing.
    /// Dismiss hides it until `gh`'s state changes.
    func gitHubNotice(for tab: WorkTab) -> (title: String, body: String, logIn: Bool)? {
        guard runsAgent(tab), let state = checkoutState(of: tab), let branch = state.branch,
            branch != state.defaultBranch,
            dismissedWarnings[CheckoutWarningKey.gitHub(tab.id)] != "\(gitHubAccess)"
        else { return nil }
        return gitHubNotice
    }

    /// Log in to GitHub: a new terminal tab in the project's folder, with
    /// `gh auth login` pasted and no Return. In a project that opening a file added, the tab
    /// is in the home folder, since a shell's prompt can run git.
    func logInToGitHub(projectID: UUID) {
        guard let project = store.projects.first(where: { $0.id == projectID }),
            let tab = store.addNewWorkTab(to: projectID)
        else { return }
        let used = Set(project.tabs.map(\.name))
        store.updateTab(tab.id) {
            $0.name = WorkNaming.unique(L10n.gitHubLogInTab, isTaken: used.contains)
            let staysOut = project.addedByFile == true
            $0.folderPath = staysOut ? NSHomeDirectory() : project.folderPath
            $0.kind = !staysOut && isRepository(project) ? .mainCheckout : .folder
            $0.agent = .terminal
        }
        commandLines[tab.id] = CheckoutWarningText.gitHubLogIn
        renamingTabID = nil
        applySelection()
        persist()
        startAgent(tabID: tab.id)
        refreshCheckout(forTab: tab.id)
    }

    /// The notice's Log in to GitHub button, when it offers one.
    func logInButton(_ offered: Bool, projectID: UUID?) -> CheckoutWarningView.Run? {
        guard offered, let projectID, let project = store.projects.first(where: { $0.id == projectID }) else {
            return nil
        }
        return CheckoutWarningView.Run(
            title: L10n.gitHubLogIn,
            help: L10n.gitHubLogInTooltip((project.folderPath as NSString).abbreviatingWithTildeInPath)
        ) {
            [weak self] in self?.logInToGitHub(projectID: projectID)
        }
    }

    func dismissGitHubNotice(tabID: UUID) {
        dismissedWarnings[CheckoutWarningKey.gitHub(tabID)] = "\(gitHubAccess)"
    }

    /// Whether the tab is an agent session: an agent tab, or a terminal tab
    /// where an agent runs. Checkout warnings show only in agent sessions.
    func runsAgent(_ tab: WorkTab) -> Bool { tab.agent != .terminal || agentStatus[tab.id] != nil }

    /// An agent session in the project's main checkout, other than `tabID`.
    func agentInMainCheckout(of projectID: UUID, excluding tabID: UUID) -> WorkTab? {
        store.projects.first { $0.id == projectID }?.tabs
            .first { $0.id != tabID && $0.liveKind == .mainCheckout && runsAgent($0) }
    }

    /// The agent running in the tab, which Fix pastes into. None while no agent runs.
    func fixAgent(for tab: WorkTab) -> FixAgent? {
        guard let status = agentStatus[tab.id] else { return nil }
        return FixAgent(name: status.agent.displayName, agent: status.agent == .claude ? .claude : nil)
    }

    /// Whether Fix waits: the agent needs an answer, and pasted text would go into it.
    func fixWaits(tabID: UUID) -> Bool { agentStatus[tabID]?.activity == .needsYou }

    /// Whether the tab's Fix prompt is pasted for the checkout's current state.
    func fixIsPasted(tabID: UUID) -> Bool {
        guard let tab = store.tab(tabID), let state = checkoutState(of: tab) else { return false }
        return pastedFixes[tabID] == state.fingerprint
    }

    /// Fix: pastes the prompt into the agent's input and sends no Return.
    func pasteFix(tabID: UUID) {
        guard let tab = store.tab(tabID), let state = checkoutState(of: tab), !fixWaits(tabID: tabID),
            let text = CheckoutWarningText(state: state, agent: fixAgent(for: tab)?.name)
        else { return }
        paste(text.prompt, into: tabID)
        pastedFixes[tabID] = state.fingerprint
    }

    func dismissWarning(key: String, folder: String?) {
        guard let state = checkoutState(for: folder) else { return }
        dismissedWarnings[key] = state.fingerprint
    }

    /// Types `text` into the tab's terminal, as a paste would, and gives it the keyboard.
    private func paste(_ text: String, into tabID: UUID) {
        guard let view = surfaces[tabID], let surface = view.ghosttySurface else { return }
        text.withCString { ghostty_surface_text(surface, $0, UInt(text.utf8.count)) }
        view.window?.makeFirstResponder(view)
    }
}
