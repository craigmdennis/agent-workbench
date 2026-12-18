import Foundation

struct GitResult: Sendable {
    let status: Int32
    let output: String
    let error: String
    var succeeded: Bool { status == 0 }
}

/// The fetch before a worktree failed, so it starts from the local branch (S14).
struct FetchWarning: Equatable, Sendable {
    let remote: String
    let defaultBranch: String
}

struct CreatedWorktree: Equatable, Sendable {
    let path: String
    let branch: String
    let fetchWarning: FetchWarning?
}

/// git through the command line (`/usr/bin/git`), which the app already needs for the user's own work.
enum Git {
    static let remote = "origin"

    private final class Box: @unchecked Sendable { var data = Data() }

    /// Runs git in `directory`. Never prompts: a credential prompt would hang with no terminal.
    static func run(_ arguments: [String], in directory: String, timeout: TimeInterval = 30) -> GitResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: directory)
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_TERMINAL_PROMPT"] = "0"
        if environment["GIT_SSH_COMMAND"] == nil { environment["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes" }
        process.environment = environment
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        do { try process.run() } catch {
            return GitResult(status: -1, output: "", error: error.localizedDescription)
        }
        let errBox = Box()
        let group = DispatchGroup()
        group.enter()
        // A thread of its own: with many git calls blocking at once (Closed
        // work, the tests), a global-queue block could wait for a thread that
        // never came, and `group.wait()` hung.
        let reader = Thread {
            errBox.data = err.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        // The caller waits for it, so it runs at the caller's priority.
        reader.qualityOfService = Thread.current.qualityOfService
        reader.start()
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if process.isRunning { process.terminate() }
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        return GitResult(
            status: process.terminationStatus,
            output: String(decoding: outData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
            error: String(decoding: errBox.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    /// The root of the repository that contains `folder` (S3): the folder itself
    /// or a folder above it. nil when `folder` is in no repository.
    static func repositoryRoot(of folder: String) -> String? {
        let result = run(["rev-parse", "--show-toplevel"], in: folder)
        return result.succeeded && !result.output.isEmpty ? result.output : nil
    }

    /// Whether the repository has a commit: a worktree needs one to start from. `HEAD^{commit}`
    /// would read the commit, and a partial clone fetches a missing one with a command that its
    /// own configuration names.
    static func hasCommits(in folder: String) -> Bool {
        run(["rev-parse", "--verify", "--quiet", "HEAD"], in: folder).succeeded
    }

    /// `folder` relative to `root`, with no leading slash; empty when they are the same folder.
    static func relativePath(of folder: String, in root: String) -> String {
        let folder = URL(fileURLWithPath: folder).resolvingSymlinksInPath().path
        let root = URL(fileURLWithPath: root).resolvingSymlinksInPath().path
        guard folder.hasPrefix(root + "/") else { return "" }
        return String(folder.dropFirst(root.count + 1))
    }

    static func currentBranch(in folder: String) -> String? {
        let result = run(["branch", "--show-current"], in: folder)
        if result.succeeded, !result.output.isEmpty { return result.output }
        let head = run(["rev-parse", "--short", "HEAD"], in: folder)
        return head.succeeded && !head.output.isEmpty ? head.output : nil
    }

    static func hasRemote(in folder: String) -> Bool {
        run(["remote", "get-url", remote], in: folder).succeeded
    }

    static func branchExists(_ name: String, in folder: String) -> Bool {
        run(["rev-parse", "--verify", "--quiet", "refs/heads/\(name)"], in: folder).succeeded
    }

    /// The repository's default branch: what `origin/HEAD` names, else `main` or
    /// `master`, else the checked-out branch.
    static func defaultBranch(in folder: String) -> String? {
        let head = run(["symbolic-ref", "--short", "refs/remotes/\(remote)/HEAD"], in: folder)
        if head.succeeded, head.output.hasPrefix("\(remote)/") {
            return String(head.output.dropFirst(remote.count + 1))
        }
        for name in ["main", "master"] where branchExists(name, in: folder) { return name }
        return currentBranch(in: folder)
    }

    /// Adds `/.worktree/` to the repository's `info/exclude`, which every
    /// worktree shares and no commit carries. Returns whether the line is there.
    @discardableResult
    static func excludeWorktreeFolder(in root: String) -> Bool {
        let common = run(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: root)
        guard common.succeeded, !common.output.isEmpty else { return false }
        let info = URL(fileURLWithPath: common.output).appendingPathComponent("info", isDirectory: true)
        let exclude = info.appendingPathComponent("exclude")
        let line = "/\(WorkNaming.worktreeFolder)/"
        let existing = (try? String(contentsOf: exclude, encoding: .utf8)) ?? ""
        if existing.split(separator: "\n").contains(where: { $0.trimmingCharacters(in: .whitespaces) == line }) {
            return true
        }
        try? FileManager.default.createDirectory(at: info, withIntermediateDirectories: true)
        let text = existing + (existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n") + line + "\n"
        return (try? text.write(to: exclude, atomically: true, encoding: .utf8)) != nil
    }

    /// nil when `<root>/.worktree` can hold worktrees: absent, or a real folder
    /// git does not track. Otherwise the refusal: a link there, which a
    /// repository can commit, would put worktrees wherever it points.
    static func worktreeFolderRefusal(in root: String) -> GitFailure? {
        let folder = (root as NSString).appendingPathComponent(WorkNaming.worktreeFolder)
        var info = stat()
        let isOther = lstat(folder, &info) == 0 && (info.st_mode & S_IFMT) != S_IFDIR
        let tracked = run(["ls-files", "--", WorkNaming.worktreeFolder], in: root)
        guard isOther || !tracked.succeeded || !tracked.output.isEmpty else { return nil }
        return GitFailure(message: L10n.worktreeFolderUnsafe(folder))
    }

    /// `git worktree add -b <name> <repository root>/.worktree/<name>` from
    /// `origin/<default>` after a fetch, or from the local default branch when
    /// the fetch fails. Failure returns git's own message (S13).
    static func createWorktree(
        name: String,
        projectFolder: String,
        progress: (LaunchProgress) -> Void = { _ in }
    ) -> Result<CreatedWorktree, GitFailure> {
        guard let base = defaultBranch(in: projectFolder) else {
            return .failure(GitFailure(message: ""))
        }
        if let refusal = worktreeFolderRefusal(in: projectFolder) { return .failure(refusal) }
        var start = base
        var warning: FetchWarning?
        if hasRemote(in: projectFolder) {
            progress(.fetching(remote: remote))
            if run(["fetch", remote], in: projectFolder, timeout: 60).succeeded {
                let remoteRef = "\(remote)/\(base)"
                if run(["rev-parse", "--verify", "--quiet", "refs/remotes/\(remoteRef)"], in: projectFolder).succeeded {
                    start = remoteRef
                }
            } else {
                warning = FetchWarning(remote: remote, defaultBranch: base)
            }
        }
        progress(.worktree)
        // A new repository's branch has no commit yet, and git's "invalid reference" does not say so.
        guard run(["rev-parse", "--verify", "--quiet", "\(start)^{commit}"], in: projectFolder).succeeded else {
            return .failure(GitFailure(message: "", noCommits: true))
        }
        let path = WorkNaming.worktreePath(repositoryRoot: projectFolder, name: name)
        excludeWorktreeFolder(in: projectFolder)
        // --no-track: the new branch must not pull from, or push to, the default branch.
        let result = run(["worktree", "add", "--no-track", "-b", name, path, start], in: projectFolder)
        guard result.succeeded else { return .failure(GitFailure(message: result.error)) }
        return .success(CreatedWorktree(path: path, branch: name, fetchWarning: warning))
    }
}

struct GitFailure: Error, Equatable, Sendable {
    /// git's message; empty when git returned none.
    let message: String
    /// The repository has no commit for a worktree to start from.
    var noCommits = false
}

/// Finds an agent's command the way the user's own shell does (S15).
enum AgentCommand {
    enum Availability: Equatable, Sendable {
        case found, missing
        /// The shell did not answer in time. The caller starts the command anyway; the shell reports a missing command itself.
        case timedOut
    }

    /// Whether the user's login shell finds `command`: it reads the PATH the
    /// user's profile sets (`claude` lives in `~/.local/bin`), and an alias or
    /// function counts as found, as it does when typed.
    static func check(
        _ command: String,
        shell: String = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh",
        timeout: TimeInterval = 10
    ) -> Availability {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-l", "-i", "-c", "command -v \(command)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return .missing }
        let timedOut = Box()
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if process.isRunning {
                timedOut.value = true
                process.terminate()
            }
        }
        process.waitUntilExit()
        if timedOut.value { return .timedOut }
        return process.terminationStatus == 0 ? .found : .missing
    }

    /// The names, of those given, that the user's login shell finds, from one shell call.
    /// The names come from Workbench's own table, never from the user. A shell that does
    /// not answer in time finds none.
    static func installed(
        _ names: [String],
        shell: String = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh",
        timeout: TimeInterval = 10
    ) -> Set<String> {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: shell)
        let script = names.map { "command -v \($0) >/dev/null 2>&1 && echo \($0)" }.joined(separator: "; ")
        process.arguments = ["-l", "-i", "-c", script + "; true"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        let timedOut = Box()
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if process.isRunning {
                timedOut.value = true
                process.terminate()
            }
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if timedOut.value { return [] }
        let found = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
        // A profile can print to standard output too: keep only the names asked about.
        return Set(found).intersection(names)
    }

    private final class Box: @unchecked Sendable { var value = false }
}
