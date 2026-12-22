import Foundation

/// A Claude tab closed in the main checkout or in a folder with no git
/// repository: Workbench stores it as a Closed work row (decision 59).
struct ClosedTab: Codable, Equatable, Hashable, Sendable {
    var name: String
    var folderPath: String
    var branch: String?
    var kind: FolderKind
    var sessionID: String
    /// The session's last `/rename` title the tab had taken (decision 85).
    var claudeTitle: String?
    /// Where the agent last worked, when it moved from `folderPath`: Resume
    /// opens it. The session's file stays under `folderPath`.
    var lastFolderPath: String?
}

/// One Closed work row (C2).
struct ClosedWorkItem: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// A worktree with no open tab.
        case worktree
        /// A local branch with no worktree and commits the default branch lacks.
        case branch
        /// C9: a branch whose worktree folder was deleted outside Workbench.
        case missingWorktree
        /// Stored rows (decision 59).
        case mainCheckout, folder
    }

    let kind: Kind
    let name: String
    /// Where a tab opens: the worktree, or the project's folder inside it; the
    /// main checkout; the folder. nil for a branch with no worktree.
    var folderPath: String?
    /// The worktree's own folder.
    var worktreePath: String?
    var branch: String?
    var session: ClaudeSession?
    var lastCommit: Date?
    /// The stored row's session, which Remove forgets.
    var storedSessionID: String?
    /// Where the stored row's tab ran. A worktree's session that a new
    /// session replaced is stored too (issue 15), and opens as a worktree tab.
    var storedKind: FolderKind?
    /// Where the session's file is, when the row opens in another folder: the
    /// folder the tab started in. `claude --resume` finds a session from any folder.
    var sessionFolder: String?
    /// Workbench's own work: a worktree in the repository's `.worktree`
    /// folder, or a branch row. Its Remove deletes the work from disk.
    var isOwnWork = false
    /// Own work whose branch, or detached worktree, holds commits the default
    /// branch lacks: its Remove deletes commits the Trash cannot restore.
    var hasUnmergedCommits = false

    /// Stable across a refresh and a relaunch: the key Remove stores (C5).
    var id: String {
        switch kind {
        case .mainCheckout, .folder: "session:\(storedSessionID ?? "")"
        case .worktree, .branch, .missingWorktree: "branch:\(branch ?? worktreePath ?? name)"
        }
    }

    /// When the session last ran, or else the last commit.
    var date: Date? { session?.lastRun ?? lastCommit }

    /// The meta line's time, naming its event (rule 12): Claude's last run, or
    /// else the last commit. nil with neither.
    var timeText: String? {
        if let session { return L10n.lastRan(session.lastRun) }
        return lastCommit.map(L10n.committed)
    }

    var timeAccessibilityLabel: String? {
        if let session { return L10n.lastRanAccessible(session.lastRun) }
        return lastCommit.map(L10n.committedAccessible)
    }
}

/// What a row shows in place, under its lines (C4, C8). One at a time: the
/// latest replaces the earlier.
enum ClosedWorkMessage: Equatable, Sendable {
    /// Resuming: the row's buttons wait.
    case busy
    /// C4: creating a worktree for a branch row.
    case creatingWorktree
    /// C4: git's message.
    case worktreeFailed(String)
    /// C8: the session ID whose file is gone.
    case resumeFailed(String)
    /// Remove on Workbench's own work that would lose changes or commits.
    case confirmDelete(ClosedWork.Loss)
    /// The delete failed: git's message, or empty.
    case deleteFailed(String)

    var isBusy: Bool { self == .busy || self == .creatingWorktree }
}

/// The C11 alert body: where the closed tab's work goes.
enum CloseAlertBody: CaseIterable {
    case worktreeClaude, worktreeShell, sharedClaude, mainCheckoutShell, folderShell

    init(tab: WorkTab?) {
        self.init(kind: tab?.kind, agent: tab?.agent ?? .terminal)
    }

    init(kind: FolderKind?, agent: TabAgent) {
        switch (kind, agent) {
        case (.worktree, .claude): self = .worktreeClaude
        case (.worktree, _): self = .worktreeShell
        case (_, .claude): self = .sharedClaude
        case (.mainCheckout, _): self = .mainCheckoutShell
        default: self = .folderShell
        }
    }

    var text: String {
        switch self {
        case .worktreeClaude: L10n.closeBodyWorktreeClaude
        case .worktreeShell: L10n.closeBodyWorktreeShell
        case .sharedClaude: L10n.closeBodySharedClaude
        case .mainCheckoutShell: L10n.closeBodyMainShell
        case .folderShell: L10n.closeBodyFolderShell
        }
    }
}

/// Closed work from git and Claude's session files (decisions 58, 59). Every
/// function runs git or reads the disk: call them off the main actor. Remove
/// deletes Workbench's own work (`delete`) and only hides any other row
/// (decision 63); `removeMergedWorktrees` moves Workbench's merged worktrees
/// with no changes to the Trash (issue 10).
enum ClosedWork {

    /// What the listing needs from the app.
    struct Context: Sendable {
        let projectFolder: String
        /// The folders of every open tab.
        let openFolders: [String]
        let stored: [ClosedTab]
        /// The IDs of rows the user removed (C5).
        var removed: Set<String> = []
        let sessions: ClaudeSessions
        /// Folders automatic cleanup never removes, nor a worktree holding
        /// one: every project's folder and stored rows, and every folder the
        /// other Workbench build's store names.
        var keptFolders: [String] = []
        /// Finds a squash-merged or rebase-merged branch (`isSquashOrRebaseMerged`).
        var pullRequests = MergedPullRequests.shared
    }

    /// Every row, newest first: worktrees with no open tab, branches with no
    /// worktree that the default branch lacks, and the stored rows. The
    /// default branch, the main checkout and removed rows are never listed.
    static func list(_ context: Context) -> [ClosedWorkItem] {
        var items: [ClosedWorkItem] = context.stored.compactMap { stored in
            let session = context.sessions.session(id: stored.sessionID, in: stored.folderPath)
            // A session with no prompt, such as the one `/clear` leaves, holds no work.
            if let session, session.firstPrompt == nil { return nil }
            // A `/rename` after the tab closed names the row (decision 85).
            let name = ClaudeTitle.resolve(latest: session?.customTitle, seen: stored.claudeTitle, name: stored.name)
                .name
            // Resume opens the folder the agent last worked in (spec "Current folder and branch").
            return ClosedWorkItem(
                kind: stored.kind == .folder ? .folder : .mainCheckout,
                name: name,
                folderPath: stored.lastFolderPath ?? stored.folderPath,
                branch: stored.branch,
                session: session,
                storedSessionID: stored.sessionID,
                storedKind: stored.kind,
                sessionFolder: stored.folderPath
            )
        }
        if let root = Git.repositoryRoot(of: context.projectFolder) {
            let gitRows = gitItems(root: root, context: context).filter { !context.removed.contains($0.id) }
            // A worktree row with the same session lists it once, as the worktree row.
            let gitSessions = Set(gitRows.compactMap(\.session?.id))
            items = items.filter { $0.session.map { !gitSessions.contains($0.id) } ?? true } + gitRows
        }
        // Newest first; rows with no date last, in listing order.
        return items.enumerated().sorted { a, b in
            switch (a.element.date, b.element.date) {
            case let (x?, y?) where x != y: x > y
            case (_?, nil): true
            case (nil, _?): false
            default: a.offset < b.offset
            }
        }.map(\.element)
    }

    private static func gitItems(root: String, context: Context) -> [ClosedWorkItem] {
        let defaultBranch = Git.defaultBranch(in: root)
        let inside = Git.relativePath(of: context.projectFolder, in: root)
        let open = context.openFolders.map(resolved)
        let commitDates = branchCommitDates(in: root)
        let worktrees = worktreeList(in: root)
        var items: [ClosedWorkItem] = []

        // The first entry is the main checkout.
        for worktree in worktrees.dropFirst() where worktree.branch != defaultBranch {
            let path = resolved(worktree.path)
            guard !open.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) else { continue }
            let name = (worktree.path as NSString).lastPathComponent
            let own = isOwnWorktree(worktree.path, root: root)
            if worktree.isMissing {
                // C9. A missing worktree with no branch has nothing left to open.
                guard let branch = worktree.branch else { continue }
                items.append(
                    ClosedWorkItem(
                        kind: .missingWorktree,
                        name: name,
                        worktreePath: worktree.path,
                        branch: branch,
                        lastCommit: commitDates[branch],
                        isOwnWork: own,
                        hasUnmergedCommits: own
                            && hasUnmergedCommits(
                                branch: branch,
                                folder: nil,
                                defaultBranch: defaultBranch,
                                root: root,
                                pullRequests: context.pullRequests
                            )
                    )
                )
                continue
            }
            let folder = inside.isEmpty ? worktree.path : (worktree.path as NSString).appendingPathComponent(inside)
            let lastCommit = worktree.branch.flatMap { commitDates[$0] } ?? headDate(in: worktree.path)
            let session = context.sessions.newest(in: folder)
            // The session's `/rename` title names the row (decision 85).
            items.append(
                ClosedWorkItem(
                    kind: .worktree,
                    name: session?.customTitle ?? name,
                    folderPath: folder,
                    worktreePath: worktree.path,
                    branch: worktree.branch,
                    session: session,
                    lastCommit: lastCommit,
                    isOwnWork: own,
                    hasUnmergedCommits: own
                        && hasUnmergedCommits(
                            branch: worktree.branch,
                            folder: worktree.path,
                            defaultBranch: defaultBranch,
                            root: root,
                            pullRequests: context.pullRequests
                        )
                )
            )
        }

        if let defaultBranch, let base = baseRef(defaultBranch, in: root) {
            let checkedOut = Set(worktrees.compactMap(\.branch))
            let unmerged = Git.run(
                ["for-each-ref", "--no-merged=\(base)", "--format=%(refname:short)", "refs/heads"],
                in: root
            )
            for branch in unmerged.output.split(separator: "\n").map(String.init)
            where !checkedOut.contains(branch) && branch != defaultBranch
                && !isSquashOrRebaseMerged(branch, into: defaultBranch, root: root, pullRequests: context.pullRequests)
            {
                items.append(
                    ClosedWorkItem(
                        kind: .branch,
                        name: branch,
                        branch: branch,
                        lastCommit: commitDates[branch],
                        isOwnWork: true,
                        hasUnmergedCommits: true
                    )
                )
            }
        }
        return items
    }

    // MARK: - git

    struct Worktree: Equatable, Sendable {
        let path: String
        let branch: String?
        /// git reports it `prunable`: its folder is gone.
        let isMissing: Bool
    }

    /// `git worktree list --porcelain`, the main checkout first.
    static func worktreeList(in root: String) -> [Worktree] {
        let output = Git.run(["worktree", "list", "--porcelain"], in: root).output
        return output.components(separatedBy: "\n\n").compactMap { block in
            var path: String?
            var branch: String?
            var missing = false
            for line in block.split(separator: "\n") {
                if line.hasPrefix("worktree ") { path = String(line.dropFirst("worktree ".count)) }
                if line.hasPrefix("branch refs/heads/") { branch = String(line.dropFirst("branch refs/heads/".count)) }
                if line.hasPrefix("prunable") { missing = true }
            }
            // git marks a missing folder prunable; check the disk too, before git notices.
            return path.map {
                Worktree(path: $0, branch: branch, isMissing: missing || !FileManager.default.fileExists(atPath: $0))
            }
        }
    }

    /// Whether Workbench made the worktree: its folder is directly inside
    /// `<root>/.worktree`. The folder itself may be gone.
    static func isOwnWorktree(_ path: String, root: String) -> Bool {
        let folder = (root as NSString).appendingPathComponent(WorkNaming.worktreeFolder)
        return resolved((path as NSString).deletingLastPathComponent) == resolved(folder)
    }

    /// Whether the default branch, local or on the remote, contains the branch's
    /// tip, or a squash or rebase merge took it (`isSquashOrRebaseMerged`).
    static func isMerged(_ branch: String, into base: String, root: String, pullRequests: MergedPullRequests) -> Bool {
        baseRefs(base).contains {
            Git.run(["merge-base", "--is-ancestor", "refs/heads/\(branch)", $0], in: root).succeeded
        } || isSquashOrRebaseMerged(branch, into: base, root: root, pullRequests: pullRequests)
    }

    /// Whether a squash or rebase merge took the branch. Both leave the branch's own
    /// commits off the default branch. When GitHub answers, the branch's tip must be the
    /// head commit of its merged pull request; otherwise git compares patches
    /// (`hasPatches`). Either way, a commit after the merge leaves the branch unmerged.
    static func isSquashOrRebaseMerged(
        _ branch: String,
        into base: String,
        root: String,
        pullRequests: MergedPullRequests
    ) -> Bool {
        let answer = pullRequests.lookup(branch: branch, repository: root)
        guard answer.answered else { return hasPatches(of: branch, on: base, root: root) }
        guard let head = answer.pullRequest?.headCommit else { return false }
        let tip = Git.run(["rev-parse", "--verify", "--quiet", "refs/heads/\(branch)"], in: root)
        return tip.succeeded && tip.output == head
    }

    /// Whether the default branch, local or on the remote, holds the patch of each of
    /// the branch's commits (a rebase merge), or of all of them in one commit (a squash
    /// merge). The squash check follows git-delete-squashed: a temporary commit with the
    /// branch's tree on the merge base, compared with `git cherry`. git deletes the
    /// temporary commit at its next garbage collection.
    private static func hasPatches(of branch: String, on base: String, root: String) -> Bool {
        let tip = "refs/heads/\(branch)"
        return baseRefs(base).contains { upstream in
            // `git cherry` marks a commit `-` when upstream has one with the same patch.
            let commits = Git.run(["cherry", upstream, tip], in: root)
            guard commits.succeeded else { return false }
            if !commits.output.isEmpty, !commits.output.split(separator: "\n").contains(where: { $0.hasPrefix("+") }) {
                return true
            }
            let mergeBase = Git.run(["merge-base", upstream, tip], in: root)
            guard mergeBase.succeeded else { return false }
            // An identity of its own: `commit-tree` fails with none configured.
            let squash = Git.run(
                [
                    "-c", "user.name=Workbench", "-c", "user.email=workbench@localhost",
                    "commit-tree", "\(tip)^{tree}", "-p", mergeBase.output, "-m", "Workbench squash check",
                ],
                in: root
            )
            guard squash.succeeded else { return false }
            let squashed = Git.run(["cherry", upstream, squash.output], in: root)
            return squashed.succeeded && squashed.output.hasPrefix("-")
        }
    }

    /// The default branch on the remote, then the local one.
    private static func baseRefs(_ base: String) -> [String] {
        ["refs/remotes/\(Git.remote)/\(base)", "refs/heads/\(base)"]
    }

    /// A branch the default branch does not contain, or a detached worktree's
    /// commits on no branch. Unknown counts as unmerged.
    private static func hasUnmergedCommits(
        branch: String?,
        folder: String?,
        defaultBranch: String?,
        root: String,
        pullRequests: MergedPullRequests
    ) -> Bool {
        if let branch {
            return !(defaultBranch.map { isMerged(branch, into: $0, root: root, pullRequests: pullRequests) } ?? false)
        }
        guard let folder else { return false }
        let count = Git.run(["rev-list", "--count", "HEAD", "--not", "--branches", "--remotes"], in: folder)
        return !(count.succeeded && Int(count.output) == 0)
    }

    /// The ref unmerged work is counted against: the local default branch, or
    /// the remote's when there is no local one.
    static func baseRef(_ defaultBranch: String, in root: String) -> String? {
        for ref in ["refs/heads/\(defaultBranch)", "refs/remotes/\(Git.remote)/\(defaultBranch)"]
        where Git.run(["rev-parse", "--verify", "--quiet", ref], in: root).succeeded {
            return ref
        }
        return nil
    }

    private static func branchCommitDates(in root: String) -> [String: Date] {
        let result = Git.run(
            ["for-each-ref", "--format=%(refname:short)%09%(authordate:unix)", "refs/heads"],
            in: root
        )
        var dates: [String: Date] = [:]
        for line in result.output.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            if parts.count == 2, let seconds = TimeInterval(parts[1]) {
                dates[String(parts[0])] = Date(timeIntervalSince1970: seconds)
            }
        }
        return dates
    }

    private static func headDate(in folder: String) -> Date? {
        TimeInterval(Git.run(["log", "-1", "--format=%at"], in: folder).output).map(Date.init(timeIntervalSince1970:))
    }

    private static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    // MARK: - Removing finished work (issue 10)

    /// After its tab closes, moves a worktree to the Trash and deletes its
    /// branch when nothing would be lost: the worktree is on `branch`, has no
    /// changed or untracked file, and the branch is merged into the default
    /// branch, local or on the remote, by any merge method. Ignored files, such
    /// as local settings or notes, stay in the Trash. Returns whether it removed
    /// the worktree.
    @discardableResult
    static func removeIfMerged(
        folder: String,
        branch: String,
        root: String,
        pullRequests: MergedPullRequests = .shared,
        trash: (URL) -> Bool = moveToTrash
    ) -> Bool {
        guard mergedBranch(ofWorktree: folder, root: root, pullRequests: pullRequests) == branch,
            let worktree = Git.repositoryRoot(of: folder),
            trash(URL(fileURLWithPath: worktree))
        else { return false }
        _ = Git.run(["worktree", "prune"], in: root)
        // -D: the merge check above found the branch merged, which `git branch -d`
        // misses after a squash or rebase merge, or when only the remote's copy has it.
        _ = Git.run(["branch", "-D", branch], in: root)
        return true
    }

    /// The branch of the worktree that holds `folder`, when `removeIfMerged` would
    /// remove it: a worktree other than the main checkout, on a branch other than the
    /// default branch, with no change, and merged into the default branch.
    static func mergedBranch(ofWorktree folder: String, root: String, pullRequests: MergedPullRequests) -> String? {
        guard let worktree = Git.repositoryRoot(of: folder), resolved(worktree) != resolved(root),
            let branch = Git.currentBranch(in: worktree),
            let base = Git.defaultBranch(in: root), base != branch
        else { return nil }
        let status = Git.run(["status", "--porcelain"], in: worktree)
        guard status.succeeded, status.output.isEmpty,
            isMerged(branch, into: base, root: root, pullRequests: pullRequests)
        else { return nil }
        return branch
    }

    /// Moves a folder to the Trash. Returns whether it moved.
    static func moveToTrash(_ url: URL) -> Bool {
        (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil
    }

    /// A worktree younger than this is never removed automatically: a tab may
    /// still be starting in it.
    static let minimumCleanupAge: TimeInterval = 600

    /// At every Closed work refresh: `removeIfMerged` on each of Workbench's
    /// own worktrees at least `minimumAge` old, with no open tab, stored row
    /// (issue 15) or kept folder in it. Rows the user hid are included.
    /// Returns whether it removed any.
    @discardableResult
    static func removeMergedWorktrees(
        _ context: Context,
        minimumAge: TimeInterval = minimumCleanupAge,
        trash: (URL) -> Bool = moveToTrash
    ) -> Bool {
        guard let root = Git.repositoryRoot(of: context.projectFolder) else { return false }
        let defaultBranch = Git.defaultBranch(in: root)
        let kept = keptFolders(context)
        var removed = false
        for worktree in worktreeList(in: root).dropFirst() where !worktree.isMissing {
            guard
                let branch = cleanupCandidate(
                    worktree,
                    root: root,
                    defaultBranch: defaultBranch,
                    kept: kept,
                    minimumAge: minimumAge
                )
            else { continue }
            if removeIfMerged(
                folder: worktree.path,
                branch: branch,
                root: root,
                pullRequests: context.pullRequests,
                trash: trash
            ) {
                removed = true
            }
        }
        return removed
    }

    /// The branch `removeMergedWorktrees` would remove, worktree and all, once the tab
    /// in `folder` closes. `context.openFolders` leaves out the closing tab's folder.
    /// Reads git and moves nothing.
    static func branchRemovedByClosing(
        folder: String,
        context: Context,
        minimumAge: TimeInterval = minimumCleanupAge
    ) -> String? {
        guard let root = Git.repositoryRoot(of: context.projectFolder) else { return nil }
        let target = resolved(folder)
        guard
            let worktree = worktreeList(in: root).dropFirst().first(where: {
                let path = resolved($0.path)
                return !$0.isMissing && (target == path || target.hasPrefix(path + "/"))
            }),
            let branch = cleanupCandidate(
                worktree,
                root: root,
                defaultBranch: Git.defaultBranch(in: root),
                kept: keptFolders(context),
                minimumAge: minimumAge
            )
        else { return nil }
        return mergedBranch(ofWorktree: worktree.path, root: root, pullRequests: context.pullRequests) == branch
            ? branch : nil
    }

    private static func keptFolders(_ context: Context) -> [String] {
        (context.openFolders + context.stored.map(\.folderPath) + context.keptFolders).map(resolved)
    }

    /// The worktree's branch, when the cleanup may consider it: Workbench's own
    /// worktree on a branch other than the default, at least `minimumAge` old, with
    /// no kept folder in it.
    private static func cleanupCandidate(
        _ worktree: Worktree,
        root: String,
        defaultBranch: String?,
        kept: [String],
        minimumAge: TimeInterval
    ) -> String? {
        guard let branch = worktree.branch, branch != defaultBranch, isOwnWorktree(worktree.path, root: root)
        else { return nil }
        let path = resolved(worktree.path)
        guard !kept.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) else { return nil }
        let created = (try? FileManager.default.attributesOfItem(atPath: path))?[.creationDate] as? Date
        guard let created, Date().timeIntervalSince(created) >= minimumAge else { return nil }
        return branch
    }

    // MARK: - Deleting own work

    /// What deleting a row's work loses.
    struct Loss: Equatable, Sendable {
        /// Changed and untracked files in the worktree.
        var changedFiles: Int
        /// Commits on the branch that the default branch, local or on the remote, lacks.
        var unmergedCommits: Int
        /// git could not read the worktree or the branch: what is lost is unknown.
        var isUnreadable = false

        var isEmpty: Bool { changedFiles == 0 && unmergedCommits == 0 && !isUnreadable }
    }

    static func loss(of item: ClosedWorkItem, root: String, pullRequests: MergedPullRequests = .shared) -> Loss {
        var loss = Loss(changedFiles: 0, unmergedCommits: 0)
        let folder = item.worktreePath.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
        if let folder {
            let status = Git.run(["status", "--porcelain"], in: folder)
            if status.succeeded {
                loss.changedFiles = status.output.split(separator: "\n").count
            } else {
                loss.isUnreadable = true
            }
        }
        // A branch's commits the default branch lacks; a detached worktree's commits on no branch.
        var count: GitResult?
        if let branch = item.branch {
            let bases =
                Git.defaultBranch(in: root).map { ["refs/heads/\($0)", "refs/remotes/\(Git.remote)/\($0)"] } ?? []
            let existing = bases.filter { Git.run(["rev-parse", "--verify", "--quiet", $0], in: root).succeeded }
            count = Git.run(["rev-list", "--count", "refs/heads/\(branch)", "--not"] + existing, in: root)
        } else if let folder {
            count = Git.run(["rev-list", "--count", "HEAD", "--not", "--branches", "--remotes"], in: folder)
        }
        if let count {
            if count.succeeded, let commits = Int(count.output) {
                loss.unmergedCommits = commits
            } else {
                loss.isUnreadable = true
            }
        }
        if let branch = item.branch, loss.unmergedCommits > 0, let base = Git.defaultBranch(in: root),
            isSquashOrRebaseMerged(branch, into: base, root: root, pullRequests: pullRequests)
        {
            loss.unmergedCommits = 0
        }
        return loss
    }

    /// Deletes a row's work: the worktree folder goes to the Trash, git
    /// forgets the worktree, and the branch is deleted.
    static func delete(
        _ item: ClosedWorkItem,
        root: String,
        trash: (URL) -> Bool = moveToTrash
    ) -> Result<Void, GitFailure> {
        if let path = item.worktreePath, FileManager.default.fileExists(atPath: path),
            !trash(URL(fileURLWithPath: path))
        {
            return .failure(GitFailure(message: ""))
        }
        _ = Git.run(["worktree", "prune"], in: root)
        if let branch = item.branch {
            let result = Git.run(["branch", "-D", branch], in: root)
            guard result.succeeded else { return .failure(GitFailure(message: result.error)) }
        }
        return .success(())
    }

    // MARK: - Open on a branch row (C4, C9)

    /// A worktree for an existing local branch, at
    /// `<repository root>/.worktree/<branch>`, with no fetch. A worktree
    /// git still lists for a deleted folder is forgotten first (C9).
    static func addWorktree(branch: String, root: String) -> Result<String, GitFailure> {
        if let refusal = Git.worktreeFolderRefusal(in: root) { return .failure(refusal) }
        _ = Git.run(["worktree", "prune"], in: root)
        let path = WorkNaming.worktreePath(repositoryRoot: root, name: branch.replacingOccurrences(of: "/", with: "-"))
        Git.excludeWorktreeFolder(in: root)
        let result = Git.run(["worktree", "add", path, branch], in: root)
        return result.succeeded ? .success(path) : .failure(GitFailure(message: result.error))
    }
}
