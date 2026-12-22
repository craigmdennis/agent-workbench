import Foundation

/// A pull request that merged a branch, from GitHub.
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
    /// The pull request that merged `branch`, when GitHub finds one.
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

/// Reads checkouts with git and GitHub. Every function runs a process or waits
/// for GitHub: call them off the main actor.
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

/// Whether Workbench can ask GitHub which pull request merged a branch.
enum GitHubAccess: Equatable, Sendable {
    /// Not asked yet, or the last answer said nothing about access, such as a
    /// repository that is not on GitHub or no network.
    case unknown
    case ready
    /// No token, or GitHub refused the token.
    case signedOut
}

/// A repository on github.com.
struct GitHubRepository: Equatable, Sendable {
    let owner: String
    let name: String

    /// The owner and name from an https, scp-style or ssh github.com remote URL.
    static func parse(remoteURL: String) -> GitHubRepository? {
        let prefixes = ["https://github.com/", "git@github.com:", "ssh://git@github.com/"]
        guard let prefix = prefixes.first(where: remoteURL.hasPrefix) else { return nil }
        var path = remoteURL.dropFirst(prefix.count)
        if path.hasSuffix(".git") { path = path.dropLast(4) }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return GitHubRepository(owner: String(parts[0]), name: String(parts[1]))
    }

    /// The repository that `gh pr list` asks: the remote `gh repo set-default`
    /// marked with `gh-resolved`, else the first of `upstream`, `github` and
    /// `origin`. A fork's pull requests merge into the upstream repository.
    static func resolve(in repository: String) -> GitHubRepository? {
        let marked = Git.run(["config", "--get-regexp", #"^remote\..*\.gh-resolved$"#], in: repository)
        for line in marked.output.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 1)
            guard fields.count == 2 else { continue }
            let value = String(fields[1])
            if value != "base" {
                let parts = value.split(separator: "/")
                if parts.count == 2 { return GitHubRepository(owner: String(parts[0]), name: String(parts[1])) }
                continue
            }
            let remote = fields[0].dropFirst("remote.".count).dropLast(".gh-resolved".count)
            return url(of: String(remote), in: repository).flatMap(parse(remoteURL:))
        }
        let remotes = Set(Git.run(["remote"], in: repository).output.split(separator: "\n").map(String.init))
        guard let remote = ["upstream", "github", "origin"].first(where: remotes.contains) else { return nil }
        return url(of: remote, in: repository).flatMap(parse(remoteURL:))
    }

    private static func url(of remote: String, in repository: String) -> String? {
        let result = Git.run(["remote", "get-url", remote], in: repository)
        return result.succeeded ? result.output : nil
    }
}

/// The merged pull request for a branch, from GitHub's GraphQL API with
/// Workbench's own token. A merged pull request stays merged, so a found one is
/// kept; a branch with none is asked again after `retryAfter`. Signed out,
/// nothing merges.
final class MergedPullRequests: @unchecked Sendable {
    static let shared = MergedPullRequests()

    static let query = """
        query($owner: String!, $name: String!, $branch: String!) {
          repository(owner: $owner, name: $name) {
            pullRequests(headRefName: $branch, states: MERGED, first: 1,
                         orderBy: {field: CREATED_AT, direction: DESC}) {
              nodes { number mergedAt headRefOid }
            }
          }
        }
        """

    let retryAfter: TimeInterval
    private let token: @Sendable () throws -> String?
    private let send: @Sendable (URLRequest) -> (status: Int, data: Data)?
    private let unauthorized: @Sendable (String) -> Void
    private let lock = NSLock()
    private var found: [String: MergedPullRequest] = [:]
    /// When a branch with no merged pull request was asked, and whether GitHub answered.
    private var missing: [String: (asked: Date, answered: Bool)] = [:]
    private var lastAccess = GitHubAccess.unknown

    init(
        token: @escaping @Sendable () throws -> String? = { try GitHubAccount.Keychain.standard.token() },
        send: @escaping @Sendable (URLRequest) -> (status: Int, data: Data)? = MergedPullRequests.sendWaiting,
        unauthorized: @escaping @Sendable (String) -> Void = {
            GitHubAccount.Keychain.standard.deleteToken(ifEqualTo: $0)
        },
        retryAfter: TimeInterval = 60
    ) {
        self.token = token
        self.send = send
        self.unauthorized = unauthorized
        self.retryAfter = retryAfter
    }

    /// What the last ask found out about access.
    var access: GitHubAccess { lock.withLock { lastAccess } }

    /// Forgets every answer, after a sign-in or a sign-out.
    func reset() {
        lock.withLock {
            found = [:]
            missing = [:]
            lastAccess = .unknown
        }
    }

    func merged(branch: String, repository: String) -> MergedPullRequest? {
        lookup(branch: branch, repository: repository).pullRequest
    }

    /// The merged pull request, and whether GitHub answered: false signed out,
    /// with no network, or for a repository that is not on github.com.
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
        let (result, answered, access) = ask(branch: branch, repository: repository)
        lock.lock()
        if let result { found[key] = result } else { missing[key] = (Date(), answered) }
        if let access { lastAccess = access }
        lock.unlock()
        return (result, answered)
    }

    private func ask(
        branch: String,
        repository: String
    ) -> (pullRequest: MergedPullRequest?, answered: Bool, access: GitHubAccess?) {
        guard let target = GitHubRepository.resolve(in: repository) else { return (nil, false, nil) }
        let read: String?
        do { read = try token() } catch {
            // A Keychain that does not answer says nothing about the sign-in.
            return (nil, false, nil)
        }
        guard let token = read else { return (nil, false, .signedOut) }
        var request = URLRequest(url: URL(string: "https://api.github.com/graphql")!)
        request.httpMethod = "POST"
        request.setValue("bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Workbench", forHTTPHeaderField: "User-Agent")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "query": Self.query,
            "variables": ["owner": target.owner, "name": target.name, "branch": branch],
        ])
        guard let reply = send(request) else { return (nil, false, nil) }
        if reply.status == 401 { unauthorized(token) }
        return Self.answer(status: reply.status, data: reply.data)
    }

    /// The pull request, whether GitHub answered, and what the answer says about
    /// access (nil when it says nothing). An organization that restricts OAuth
    /// apps answers 200 with errors and no repository: not answered.
    static func answer(
        status: Int,
        data: Data
    ) -> (pullRequest: MergedPullRequest?, answered: Bool, access: GitHubAccess?) {
        if status == 401 { return (nil, false, .signedOut) }
        guard status == 200,
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let repository = (object["data"] as? [String: Any])?["repository"] as? [String: Any],
            let nodes = (repository["pullRequests"] as? [String: Any])?["nodes"] as? [[String: Any]]
        else { return (nil, false, nil) }
        guard let first = nodes.first else { return (nil, true, .ready) }
        guard let number = first["number"] as? Int,
            let text = first["mergedAt"] as? String,
            let date = ISO8601DateFormatter().date(from: text),
            let head = first["headRefOid"] as? String
        else { return (nil, false, nil) }
        return (MergedPullRequest(number: number, mergedAt: date, headCommit: head), true, .ready)
    }

    /// Sends a request and waits for it on this background thread, for at most
    /// 15 seconds. Nil on a timeout, an error, or no network.
    static func sendWaiting(_ request: URLRequest) -> (status: Int, data: Data)? {
        let box = Reply()
        let done = DispatchSemaphore(value: 0)
        var request = request
        request.timeoutInterval = 15
        let task = GitHubAccount.session.dataTask(with: request) { data, response, _ in
            if let data, let status = (response as? HTTPURLResponse)?.statusCode { box.value = (status, data) }
            done.signal()
        }
        task.resume()
        guard done.wait(timeout: .now() + 15) == .success else {
            task.cancel()
            return nil
        }
        return box.value
    }

    private final class Reply: @unchecked Sendable {
        var value: (status: Int, data: Data)?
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

    /// The notice when GitHub cannot say a branch merged, so no checkout
    /// warning can show. Only signed out: the button opens the sign-in.
    static func gitHub(_ access: GitHubAccess) -> (title: String, body: String, signIn: Bool)? {
        switch access {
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
