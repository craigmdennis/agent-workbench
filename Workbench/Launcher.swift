import Foundation

/// A launch button on the new-work tab: Claude, Terminal, or a command line
/// the user added. The list and its order are the whole app's (`ProjectStore.launchers`).
enum Launcher: Codable, Hashable, Sendable {
    case claude, terminal
    /// A command line, with `"$WORKBENCH_PROMPT"` where the agent takes its prompt.
    case custom(String)

    /// The buttons a store saved before custom agents shows: the order Workbench always had.
    static let defaults: [Launcher] = [.claude, .terminal]

    /// The command the user's shell must find for `line`: its first word after
    /// any `NAME=value` words. Nil when that word is missing or holds shell
    /// syntax, so nothing a user types runs in the check (only `[A-Za-z0-9._~/+@-]`).
    static func commandName(in line: String) -> String? {
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let word = words.first(where: { !isAssignment($0) }) else { return nil }
        let allowed = CharacterSet(
            charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._~/+@-"
        )
        return word.unicodeScalars.allSatisfy(allowed.contains) ? word : nil
    }

    private static func isAssignment(_ word: String) -> Bool {
        guard let equals = word.firstIndex(of: "="), equals != word.startIndex else { return false }
        return word[..<equals].allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    /// The button's title: the agent's brand name, else its command, else the whole line.
    var displayName: String {
        switch self {
        case .claude: L10n.agentClaude
        case .terminal: L10n.agentTerminal
        case .custom(let line):
            Self.commandName(in: line).map { AgentBrand.forCommand($0)?.name ?? $0 } ?? line
        }
    }

    /// The custom agent's brand, when Workbench has its logo.
    var brand: AgentBrand? {
        guard case .custom(let line) = self, let name = Self.commandName(in: line) else { return nil }
        return AgentBrand.forCommand(name)
    }
}

/// An agent's name and the asset of its logo (Lobe Icons, MIT,
/// `Workbench/Resources/LobeIconsLicense.txt`).
struct AgentBrand: Equatable, Sendable {
    let name: String
    let logo: String
    /// The executable the shell looks for.
    let command: String
    /// The command the Add modal offers: it starts the agent's interactive session with the prompt.
    /// Nil for an agent that takes no prompt argument in that session, which the modal does not offer.
    let line: String?

    /// The brand for a command name, or a path ending in one (`~/bin/pi`).
    static func forCommand(_ name: String) -> AgentBrand? {
        let name = (name as NSString).lastPathComponent
        return all.first { $0.command == name }
    }

    /// The launchers the Add modal lists: Claude, then the known agents in table order,
    /// that the shell finds and that have no launch button. A custom button counts for its
    /// agent whatever flags its command uses.
    static func suggestions(installed: Set<String>, current: [Launcher]) -> [Launcher] {
        let present = Set(
            current.compactMap { launcher -> String? in
                if launcher == .claude { return "claude" }
                guard case .custom(let line) = launcher else { return nil }
                return Launcher.commandName(in: line).map { ($0 as NSString).lastPathComponent }
            }
        )
        let claude: [Launcher] = installed.contains("claude") && !present.contains("claude") ? [.claude] : []
        return claude
            + all.filter { installed.contains($0.command) && !present.contains($0.command) }
            .compactMap { $0.line.map(Launcher.custom) }
    }

    private static func brand(_ name: String, _ logo: String, _ command: String, _ line: String?) -> AgentBrand {
        AgentBrand(name: name, logo: logo, command: command, line: line)
    }

    /// The known agents, in the order the Add modal lists them. Each line is the agent's
    /// documented way to start its interactive session with a first message.
    static let all: [AgentBrand] = [
        brand("Codex", "logo-codex", "codex", #"codex "$WORKBENCH_PROMPT""#),
        brand("OpenCode", "logo-opencode", "opencode", #"opencode --prompt "$WORKBENCH_PROMPT""#),
        brand("Pi", "logo-pi", "pi", #"pi -- "$WORKBENCH_PROMPT""#),
        brand("Gemini", "logo-geminicli", "gemini", #"gemini -i "$WORKBENCH_PROMPT""#),
        brand("Goose", "logo-goose", "goose", #"goose run -s -t "$WORKBENCH_PROMPT""#),
        // Amp reads its first message only from standard input, so its command does not start with `amp`.
        brand("Amp", "logo-amp", "amp", nil),
        brand("Cursor", "logo-cursor", "cursor-agent", #"cursor-agent "$WORKBENCH_PROMPT""#),
        brand("Qwen Code", "logo-qwen", "qwen", #"qwen -i "$WORKBENCH_PROMPT""#),
        brand("Copilot", "logo-githubcopilot", "copilot", #"copilot -i "$WORKBENCH_PROMPT""#),
        brand("Kiro", "logo-kiro", "kiro-cli", #"kiro-cli chat "$WORKBENCH_PROMPT""#),
    ]
}

extension ProjectStore {
    /// `launchers` is optional on disk: a store saved before custom agents
    /// decodes, and the release build ignores the key.
    enum CodingKeys: String, CodingKey { case projects, selectedProjectID, launchers }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            projects: try container.decode([Project].self, forKey: .projects),
            selectedProjectID: try container.decodeIfPresent(UUID.self, forKey: .selectedProjectID)
        )
        // A launcher this build does not know is dropped: one bad entry must not
        // fail the whole store, which `ProjectPersistence.loadStore` would replace with an empty one.
        guard let saved = try? container.decodeIfPresent([Lenient].self, forKey: .launchers) else {
            launchers = Launcher.defaults
            return
        }
        launchers = saved.compactMap(\.launcher)
        if !launchers.contains(.terminal) { launchers.append(.terminal) }
    }

    /// One saved launcher, or nil when this build cannot decode it.
    private struct Lenient: Decodable {
        let launcher: Launcher?
        init(from decoder: Decoder) throws { launcher = try? Launcher(from: decoder) }
    }

    /// Adds a launch button at the end. False when the list already has it.
    mutating func addLauncher(_ launcher: Launcher) -> Bool {
        guard !launchers.contains(launcher) else { return false }
        launchers.append(launcher)
        return true
    }

    /// Removes a launch button. Terminal stays, so Return always starts something.
    mutating func removeLauncher(_ launcher: Launcher) {
        guard launcher != .terminal else { return }
        launchers.removeAll { $0 == launcher }
    }

    mutating func moveLauncher(_ launcher: Launcher, to index: Int) {
        guard let from = launchers.firstIndex(of: launcher) else { return }
        launchers.remove(at: from)
        launchers.insert(launcher, at: min(max(index, 0), launchers.count))
    }
}
