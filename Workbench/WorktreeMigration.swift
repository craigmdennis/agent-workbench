import Foundation

/// Moves the worktrees Workbench 0.1 made beside a repository, in
/// `<repo>-worktrees/`, into the repository's `.worktree/` folder, with their
/// Claude sessions and the store's tab paths. It runs once per build, at a
/// launch, before any terminal starts. The other build's store follows a
/// worktree this build moved.
enum WorktreeMigration {
    /// The defaults key set once the migration has run.
    static let doneKey = "worktreeMigrationDone"

    struct Skip: Equatable, Sendable {
        enum Reason: Equatable, Sendable {
            /// The new path is taken.
            case exists(String)
            /// The move could not run: git's message, or why `.worktree` cannot hold worktrees.
            case failed(String)
        }
        let path: String
        let reason: Reason
    }

    /// Moves every worktree in a legacy folder of the store's repositories,
    /// and points the store's tabs at the new paths. Returns the worktrees it left.
    static func run(store: inout ProjectStore, sessions: ClaudeSessions) -> [Skip] {
        let fm = FileManager.default
        var projectRoots: [(project: String, root: String)] = []
        for project in store.projects {
            if let root = Git.repositoryRoot(of: project.folderPath) { projectRoots.append((project.folderPath, root)) }
        }
        let roots = Array(Set(projectRoots.map(\.root)))
        var skips: [Skip] = []

        for root in roots {
            let legacy = WorkNaming.legacyWorktreeFolder(repositoryRoot: root)
            guard fm.fileExists(atPath: legacy) else { continue }
            let worktrees = ClosedWork.worktreeList(in: root).dropFirst()
                .filter {
                    !$0.isMissing && (resolved($0.path) as NSString).deletingLastPathComponent == resolved(legacy)
                }
            if !worktrees.isEmpty, let refusal = Git.worktreeFolderRefusal(in: root) {
                skips += worktrees.map { Skip(path: $0.path, reason: .failed(refusal.message)) }
                continue
            }
            if !worktrees.isEmpty { Git.excludeWorktreeFolder(in: root) }
            // A tab's folder can be the project's folder inside the worktree.
            let insides = Set(
                [""] + projectRoots.filter { $0.root == root }.map { Git.relativePath(of: $0.project, in: root) }
            )

            for worktree in worktrees {
                let target = WorkNaming.worktreePath(
                    repositoryRoot: root,
                    name: (worktree.path as NSString).lastPathComponent
                )
                guard !fm.fileExists(atPath: target) else {
                    skips.append(Skip(path: worktree.path, reason: .exists(target)))
                    continue
                }
                // Claude names a session folder after the path, so the old names are taken before the move.
                let moves = insides.map { inside in
                    (from: sessions.directory(for: join(worktree.path, inside)), to: join(target, inside))
                }
                try? fm.createDirectory(
                    atPath: (target as NSString).deletingLastPathComponent,
                    withIntermediateDirectories: true
                )
                let moved = Git.run(["worktree", "move", worktree.path, target], in: root)
                guard moved.succeeded else {
                    skips.append(Skip(path: worktree.path, reason: .failed(moved.error)))
                    continue
                }
                for move in moves { merge(move.from, into: sessions.directory(for: move.to)) }
            }
            // Finder's .DS_Store does not keep the legacy folder.
            if let rest = try? fm.contentsOfDirectory(atPath: legacy), rest.allSatisfy({ $0 == ".DS_Store" }) {
                try? fm.removeItem(atPath: legacy)
            }
        }

        for p in store.projects.indices {
            for t in store.projects[p].tabs.indices {
                if let path = store.projects[p].tabs[t].folderPath, let new = relocated(path, roots: roots) {
                    store.projects[p].tabs[t].folderPath = new
                }
            }
            for c in store.projects[p].closedTabs.indices {
                if let new = relocated(store.projects[p].closedTabs[c].folderPath, roots: roots) {
                    store.projects[p].closedTabs[c].folderPath = new
                }
            }
        }
        return skips
    }

    /// The new path for a stored path in a legacy worktree, once that
    /// worktree is in `.worktree/` (this build or the other moved it).
    static func relocated(_ path: String, roots: [String]) -> String? {
        let fm = FileManager.default
        // git reports real paths; a stored path can go through a symlink.
        let path = ClaudeSessions.realPath(path)
        for root in roots {
            let legacy = WorkNaming.legacyWorktreeFolder(repositoryRoot: root)
            guard path.hasPrefix(legacy + "/") else { continue }
            let rest = String(path.dropFirst(legacy.count + 1))
            let name = String(rest.prefix { $0 != "/" })
            let worktree = WorkNaming.worktreePath(repositoryRoot: root, name: name)
            if !fm.fileExists(atPath: (legacy as NSString).appendingPathComponent(name)),
                fm.fileExists(atPath: worktree)
            {
                // The rest is empty or starts with "/".
                return worktree + rest.dropFirst(name.count)
            }
        }
        return nil
    }

    /// Moves `source` to `destination`, or its files into `destination` when
    /// that folder exists. A file already in `destination` stays, and keeps
    /// `source` from being deleted.
    static func merge(_ source: URL, into destination: URL) {
        let fm = FileManager.default
        guard source.standardizedFileURL != destination.standardizedFileURL, fm.fileExists(atPath: source.path) else {
            return
        }
        guard fm.fileExists(atPath: destination.path) else {
            try? fm.moveItem(at: source, to: destination)
            return
        }
        for item in (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? [] {
            let target = destination.appendingPathComponent(item.lastPathComponent)
            if !fm.fileExists(atPath: target.path) { try? fm.moveItem(at: item, to: target) }
        }
        if (try? fm.contentsOfDirectory(atPath: source.path))?.isEmpty == true { try? fm.removeItem(at: source) }
    }

    private static func join(_ folder: String, _ inside: String) -> String {
        inside.isEmpty ? folder : (folder as NSString).appendingPathComponent(inside)
    }

    private static func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }
}
