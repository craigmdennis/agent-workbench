import Foundation

/// Names for new work, worktree paths, and the shell line that starts an agent.
enum WorkNaming {
    /// The first words of `prompt` as a slug, such as `add-steer-button`;
    /// nil when the prompt has no letter or digit a branch name can hold.
    static func slug(from prompt: String, maxWords: Int = 5, maxLength: Int = 40) -> String? {
        let words =
            prompt
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) })
            .prefix(maxWords)
        var slug = words.joined(separator: "-")
        if slug.count > maxLength {
            slug = String(slug.prefix(maxLength))
            while slug.hasSuffix("-") { slug.removeLast() }
        }
        return slug.isEmpty ? nil : slug
    }

    /// The name of new work: the prompt's slug, or `terminal-N` / `claude-N`
    /// with no prompt. A name `isTaken` gets a number: `add-steer-button-2`.
    static func name(prompt: String, agent: TabAgent, isTaken: (String) -> Bool) -> String {
        if let slug = slug(from: prompt) { return unique(slug, isTaken: isTaken) }
        var n = 1
        while isTaken("\(agent.rawValue)-\(n)") { n += 1 }
        return "\(agent.rawValue)-\(n)"
    }

    /// The tab title for a worktree name: its words with no dashes, the first
    /// capitalised, so `image-paste-fix-2` is `Image paste fix 2` (issue 11).
    static func title(for name: String) -> String {
        let words = name.replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// `name`, or `name-2`, `name-3` and on when it `isTaken`.
    static func unique(_ name: String, isTaken: (String) -> Bool) -> String {
        guard isTaken(name) else { return name }
        var n = 2
        while isTaken("\(name)-\(n)") { n += 1 }
        return "\(name)-\(n)"
    }

    /// The folder in the repository's root that holds its worktrees. The
    /// repository's `info/exclude` ignores it (`Git.excludeWorktreeFolder`).
    static let worktreeFolder = ".worktree"

    /// `<repository root>/.worktree/<name>`.
    static func worktreePath(repositoryRoot: String, name: String) -> String {
        ((repositoryRoot as NSString).appendingPathComponent(worktreeFolder) as NSString).appendingPathComponent(name)
    }

    /// `<repo parent>/<repo>-worktrees`: where Workbench 0.1 put worktrees,
    /// which `WorktreeMigration` empties.
    static func legacyWorktreeFolder(repositoryRoot: String) -> String {
        let folder =
            repositoryRoot.hasSuffix("/") && repositoryRoot.count > 1
            ? String(repositoryRoot.dropLast()) : repositoryRoot
        let parent = (folder as NSString).deletingLastPathComponent
        let repo = (folder as NSString).lastPathComponent
        return (parent as NSString).appendingPathComponent("\(repo)-worktrees")
    }

    /// The line typed into the login shell to start `command`, with the
    /// session ID Workbench chose, when it chose one, and the prompt as its
    /// argument. The prompt itself is in the shell's `promptVariable`: a typed
    /// line over 1,024 bytes loses its end before the shell reads it (MAX_CANON).
    /// zsh and bash expand the argument before the empty assignment, so the
    /// agent and its tools get the variable empty, and unset it when the agent
    /// exits. fish assigns first, so it copies the prompt into a variable local
    /// to a block and erases `promptVariable` before the agent starts.
    /// The shell stays when the agent exits. The only agent with a command is
    /// Claude, which starts in auto mode (issue 5).
    static func commandLine(
        command: String,
        prompt: String,
        sessionID: String? = nil,
        shell: String = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
    ) -> String {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let auto = "\(command) \(autoMode)"
        let start = sessionID.map { "\(auto) --session-id \($0)" } ?? auto
        let v = promptVariable
        if trimmed.isEmpty { return "\(start)\n" }
        if (shell as NSString).lastPathComponent == "fish" {
            return "begin; set -l workbench_prompt $\(v); set -e \(v); \(start) \"$workbench_prompt\"; end\n"
        }
        return "\(v)= \(start) \"$\(v)\"; unset \(v)\n"
    }

    /// The line typed into the login shell to start a custom agent's `command`,
    /// which takes the prompt where it says `$WORKBENCH_PROMPT`. Every shell
    /// copies the prompt into a variable that is not exported and unsets
    /// `promptVariable` first, so no command of a compound line (`&&`, `;`)
    /// gets the prompt in its environment.
    static func customLine(
        command: String,
        shell: String = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
    ) -> String {
        let v = promptVariable
        let local = "workbench_prompt"
        let body = command.replacingOccurrences(of: "${\(v)", with: "${\(local)")
            .replacingOccurrences(of: "$\(v)", with: "$\(local)")
        if (shell as NSString).lastPathComponent == "fish" {
            return "begin; set -l \(local) $\(v); set -e \(v); \(body); end\n"
        }
        return "\(local)=$\(v); unset \(v); \(body); unset \(local)\n"
    }

    /// The line typed into the login shell to resume a Claude session. The
    /// ID is a UUID (`ClaudeSessions` lists no other), so it needs no quoting.
    static func resumeLine(sessionID: String) -> String {
        "claude \(autoMode) --resume \(sessionID)\n"
    }

    /// The shell variable that holds a new tab's prompt.
    static let promptVariable = "WORKBENCH_PROMPT"

    /// Claude's flag for auto mode, so a session never starts asking for every permission.
    static let autoMode = "--permission-mode auto"
}
