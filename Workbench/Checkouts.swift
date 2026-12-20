import Foundation

/// A pull request that merged a branch, from `gh`.
struct MergedPullRequest: Equatable, Sendable {
    let number: Int
    let mergedAt: Date
    /// The pull request's head commit (`headRefOid`). A squash or rebase merge
    /// leaves the branch's own commits off the default branch, so a branch at
    /// this commit is merged.
    let headCommit: String
}

/// What git reports for one checkout: the main checkout or a worktree (spec
/// "Checkout warnings"). Read off the main actor with `Checkouts.read`.
struct CheckoutState: Equatable, Sendable {
    /// The checkout's top folder, as git reports it.
    let path: String
    /// The checked-out branch; nil with no branch checked out (a detached HEAD).
    let branch: String?
    /// The repository's original folder, as opposed to one of its worktrees.
    let isMainCheckout: Bool
    /// Changed and untracked files, from `git status --porcelain`.
    let uncommittedCount: Int
    /// The repository's default branch (`Git.defaultBranch`).
    let defaultBranch: String?
    /// The pull request that merged `branch`, when `gh` finds one.
    let merged: MergedPullRequest?

    /// The warning the state shows, if any. A branch that has not merged needs
    /// none: a pull request carries its commits.
    var warning: CheckoutWarningKind? {
        guard let branch, branch != defaultBranch, merged != nil else { return nil }
        if uncommittedCount > 0 { return .uncommittedFiles }
        return isMainCheckout ? .mergedBranch : nil
    }

    /// What Dismiss and Fix remember: a warning shows again once this changes.
    var fingerprint: String {
        "\(path)|\(branch ?? "")|\(uncommittedCount)|\(merged?.number ?? 0)"
    }

    /// The kind of folder for the tab header.
    var folderKind: FolderKind { isMainCheckout ? .mainCheckout : .worktree }
}

/// The two warning states (spec "Checkout warnings").
enum CheckoutWarningKind: Equatable, Sendable {
    /// Uncommitted files on a branch that has merged.
    case uncommittedFiles
    /// The main checkout on a branch that has merged, with no uncommitted files.
    case mergedBranch
}

/// Reads checkouts with git and `gh`. Every function runs a process: call
/// them off the main actor.
enum Checkouts {
    /// The checkout that contains `folder`, or nil when it is in no repository.
    static func read(folder: String, pullRequests: MergedPullRequests = .shared) -> CheckoutState? {
        let dirs = Git.run(
            ["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-dir", "--git-common-dir"],
            in: folder
        )
        let lines = dirs.output.split(separator: "\n").map(String.init)
        guard dirs.succeeded, lines.count == 3 else { return nil }
        let top = lines[0]
        let isMain = resolved(lines[1]) == resolved(lines[2])
        let branchResult = Git.run(["branch", "--show-current"], in: top)
        let branch = branchResult.succeeded && !branchResult.output.isEmpty ? branchResult.output : nil
        let status = Git.run(["status", "--porcelain"], in: top)
        let count = status.succeeded ? status.output.split(separator: "\n").count : 0
        let defaultBranch = Git.defaultBranch(in: top)
        let merged = branch.flatMap { $0 == defaultBranch ? nil : pullRequests.merged(branch: $0, repository: top) }
        return CheckoutState(
            path: top,
            branch: branch,
            isMainCheckout: isMain,
            uncommittedCount: count,
            defaultBranch: defaultBranch,
            merged: merged
        )
    }

    private static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }
}

/// Whether `gh` can say which pull request merged a branch.
enum GitHubAccess: Equatable, Sendable {
    /// Not asked yet, or the last answer said nothing about access, such as a
    /// repository that is not on GitHub or no network.
    case unknown
    case ready
    /// No `gh` in any of `MergedPullRequests.candidates`.
    case notInstalled
    /// `gh` exited with its authentication-required code, or GitHub refused the token.
    case signedOut
}

/// The merged pull request for a branch, through the `gh` command and its own
/// login. A merged pull request stays merged, so a found one is kept; a branch
/// with none is asked again after `retryAfter`. With no `gh`, nothing merges.
final class MergedPullRequests: @unchecked Sendable {
    static let shared = MergedPullRequests()

    /// Where Homebrew and the installer put `gh`. A GUI app has no shell PATH.
    static let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
    /// `gh`'s exit code when a command needs a login (`gh help exit-codes`).
    static let authenticationRequired: Int32 = 4
    let retryAfter: TimeInterval
    /// Looked up on every ask, so a `gh` installed while Workbench runs is found.
    private let locate: @Sendable () -> String?
    private let lock = NSLock()
    private var found: [String: MergedPullRequest] = [:]
    /// When a branch with no merged pull request was asked, and whether `gh` answered.
    private var missing: [String: (asked: Date, answered: Bool)] = [:]
    private var lastAccess = GitHubAccess.unknown

    init(
        locate: @escaping @Sendable () -> String? = {
            candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
        },
        retryAfter: TimeInterval = 60
    ) {
        self.locate = locate
        self.retryAfter = retryAfter
    }

    /// What the last ask found out about `gh`.
    var access: GitHubAccess { lock.withLock { lastAccess } }

    func merged(branch: String, repository: String) -> MergedPullRequest? {
        lookup(branch: branch, repository: repository).pullRequest
    }

    /// The merged pull request, and whether `gh` answered: false with no `gh`,
    /// no login, no network, or a repository that is not on GitHub.
    func lookup(branch: String, repository: String) -> (pullRequest: MergedPullRequest?, answered: Bool) {
        let key = repository + "\n" + branch
        lock.lock()
        if let hit = found[key] {
            lock.unlock()
            return (hit, true)
        }
        if let miss = missing[key], Date().timeIntervalSince(miss.asked) < retryAfter {
            lock.unlock()
            return (nil, miss.answered)
        }
        lock.unlock()
        let (result, access, answered) =
            locate().map { ask($0, branch: branch, repository: repository) } ?? (nil, .notInstalled, false)
        lock.lock()
        if let result { found[key] = result } else { missing[key] = (Date(), answered) }
        if let access { lastAccess = access }
        lock.unlock()
        return (result, answered)
    }

    /// The pull request, what the answer says about access (nil when it says
    /// nothing), and whether `gh` answered.
    private func ask(
        _ gh: String,
        branch: String,
        repository: String
    ) -> (MergedPullRequest?, GitHubAccess?, Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gh)
        process.arguments = [
            "pr", "list", "--head", branch, "--state", "merged", "--json", "number,mergedAt,headRefOid", "--limit", "1",
        ]
        process.currentDirectoryURL = URL(fileURLWithPath: repository)
        var environment = ProcessInfo.processInfo.environment
        environment["GH_PROMPT_DISABLED"] = "1"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        do { try process.run() } catch { return (nil, .notInstalled, false) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) { if process.isRunning { process.terminate() } }
        // gh writes little to standard error, so reading the two in turn cannot fill a pipe.
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let error = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (
            process.terminationStatus == 0 ? Self.parse(data) : nil,
            Self.access(status: process.terminationStatus, error: error),
            process.terminationStatus == 0
        )
    }

    /// Access from `gh`'s exit code and standard error. An expired token exits 1 with GitHub's HTTP 401.
    static func access(status: Int32, error: String) -> GitHubAccess? {
        if status == 0 { return .ready }
        if status == authenticationRequired || error.contains("HTTP 401") { return .signedOut }
        return nil
    }

    /// The first pull request in `gh pr list --json number,mergedAt,headRefOid` output.
    static func parse(_ data: Data) -> MergedPullRequest? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
            let first = list.first, let number = first["number"] as? Int,
            let text = first["mergedAt"] as? String,
            let date = ISO8601DateFormatter().date(from: text),
            let head = first["headRefOid"] as? String
        else { return nil }
        return MergedPullRequest(number: number, mergedAt: date, headCommit: head)
    }
}

/// The text of a checkout warning (spec "Checkout warnings"). The title states
/// the impact; under it, the cause, then what to do. The default branch is
/// "the default branch (main)", and the folder is named by its path.
struct CheckoutWarningText: Equatable, Sendable {
    let kind: CheckoutWarningKind
    let title: String
    let body: String
    /// What Fix pastes into the agent's input. It asks the agent to propose and wait.
    let prompt: String

    /// `agent` is the name of the agent Fix pastes into, or nil when the tab has none.
    init?(state: CheckoutState, agent: String?, now: Date = Date()) {
        guard let kind = state.warning, let branch = state.branch, let merged = state.merged else { return nil }
        let base = state.defaultBranch ?? "main"
        let folder = (state.path as NSString).abbreviatingWithTildeInPath
        let date = Self.mergeDate(merged.mergedAt, now: now)
        let files = L10n.uncommittedFiles(state.uncommittedCount)
        self.kind = kind
        switch kind {
        case .uncommittedFiles:
            title = L10n.checkoutFilesTitle(files)
            body =
                L10n.checkoutFilesCause(
                    folder: folder,
                    files: files,
                    branch: branch,
                    pullRequest: merged.number,
                    date: date
                )
                + " " + L10n.checkoutFilesAction(count: state.uncommittedCount, defaultBranch: base)
            prompt = L10n.checkoutPromptFiles(
                branch: branch,
                pullRequest: merged.number,
                files: files,
                defaultBranch: base
            )
        case .mergedBranch:
            title = L10n.checkoutMergedTitle(branch)
            body =
                L10n.checkoutMergedCause(pullRequest: merged.number, date: date, folder: folder, defaultBranch: base)
                + " "
                + (agent.map { L10n.checkoutMergedFix(agent: $0, defaultBranch: base) }
                    ?? L10n.checkoutMergedAsk(defaultBranch: base))
            prompt = L10n.checkoutPromptMerged(
                branch: branch,
                pullRequest: merged.number,
                remote: Git.remote,
                defaultBranch: base
            )
        }
    }

    /// "28 November", with the year when it is not this year's.
    static func mergeDate(_ date: Date, now: Date = Date(), locale: Locale = .current) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = locale
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        formatter.setLocalizedDateFormatFromTemplate(sameYear ? "dMMMM" : "dMMMMy")
        return formatter.string(from: date)
    }

    /// What Log in to GitHub pastes into a new terminal tab.
    static let gitHubLogIn = "gh auth login"

    /// The notice when `gh` cannot say a branch merged, so no checkout warning
    /// can show. `logIn` is false while there is no `gh` to log in with.
    static func gitHub(_ access: GitHubAccess) -> (title: String, body: String, logIn: Bool)? {
        switch access {
        case .notInstalled: (L10n.gitHubNoticeTitle, L10n.gitHubNotInstalled, false)
        case .signedOut: (L10n.gitHubNoticeTitle, L10n.gitHubSignedOut, true)
        case .unknown, .ready: nil
        }
    }

    // MARK: Starting work beside the main checkout's files

    /// The main checkout is on a branch other than the default branch and has
    /// uncommitted files: the state that a new agent session starts beside.
    private static func filesOffDefault(
        _ state: CheckoutState?
    ) -> (state: CheckoutState, branch: String, base: String)? {
        guard let state, state.isMainCheckout, state.uncommittedCount > 0, let branch = state.branch,
            let base = state.defaultBranch, branch != base
        else { return nil }
        return (state, branch, base)
    }

    /// The new-work tab's warning when the work would start in that main
    /// checkout: Claude is asked about the files before the prompt.
    static func newWork(main: CheckoutState?, now: Date = Date()) -> (title: String, body: String)? {
        guard let (state, branch, base) = filesOffDefault(main) else { return nil }
        let folder = (state.path as NSString).abbreviatingWithTildeInPath
        let which =
            state.merged.map { L10n.branchMerged(pullRequest: $0.number, date: mergeDate($0.mergedAt, now: now)) }
            ?? L10n.branchOther(base)
        return (
            L10n.newWorkAgentFilesTitle(state.uncommittedCount),
            L10n.newWorkAgentFilesBody(folder: folder, count: state.uncommittedCount, branch: branch, which: which)
        )
    }

    /// The hint under "Create a new worktree" when the new worktree leaves those files behind.
    static func newWorktreeHint(main: CheckoutState?) -> String? {
        guard let (state, branch, base) = filesOffDefault(main) else { return nil }
        return L10n.newWorktreeKeepsFiles(
            folder: (state.path as NSString).abbreviatingWithTildeInPath,
            count: state.uncommittedCount,
            branch: branch,
            defaultBranch: base
        )
    }

    /// The prompt an agent starts with. In the main checkout, Workbench's own
    /// request about the files comes before the user's prompt. In a new
    /// worktree, a note about the files the main checkout keeps does.
    static func agentPrompt(_ prompt: String, main: CheckoutState?, createsWorktree: Bool, remote: String) -> String {
        guard let (state, branch, base) = filesOffDefault(main) else { return prompt }
        let files = L10n.uncommittedFiles(state.uncommittedCount)
        if createsWorktree {
            guard !prompt.isEmpty else { return prompt }
            let folder = (state.path as NSString).abbreviatingWithTildeInPath
            return L10n.agentWorktreeNote(folder: folder, files: files, branch: branch) + " " + prompt
        }
        let which = state.merged.map { L10n.branchMergedForAgent($0.number) } ?? L10n.branchOther("\(remote)/\(base)")
        return prompt.isEmpty
            ? L10n.agentFilesRequest(branch: branch, which: which, files: files)
            : L10n.agentFilesRequest(branch: branch, which: which, files: files, task: prompt)
    }
}
