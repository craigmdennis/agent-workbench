import Foundation

/// An agent other than Claude whose session Workbench resumes: one started from
/// its launch button, never one typed into a terminal (spec "Resume for OpenCode,
/// Pi and Codex").
enum ResumableAgent: String, Codable, Sendable {
    case opencode, pi, codex

    /// The agent a command names, by its last path component (`~/bin/pi`).
    init?(command: String) {
        self.init(rawValue: (command as NSString).lastPathComponent)
    }

    var brand: AgentBrand? { AgentBrand.forCommand(rawValue) }
    var displayName: String { brand?.name ?? rawValue }

    /// Variables for an OpenCode tab's shell, whose session is `sessionID`. OpenCode's own
    /// session tabs are off, and Workbench's plugin hands every other session to a new
    /// Workbench tab (`AgentHooks.openCodePlugin`): OpenCode restores a folder's saved tabs at
    /// start, so a resumed session opened beside other sessions in one Workbench tab.
    func environment(sessionID: String?, pluginFolder: URL) -> [(key: String, value: String)] {
        guard self == .opencode else { return [] }
        let config: [String: Any] = ["tabs": ["mode": "off"], "plugins": [pluginFolder.path]]
        let json =
            (try? JSONSerialization.data(withJSONObject: config, options: [.sortedKeys, .withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) }
        return [("OPENCODE_CLI_CONFIG_CONTENT", json ?? "")]
            + (sessionID.map { [("WORKBENCH_OPENCODE_SESSION", $0)] } ?? [])
    }

    /// The flag that starts a session with an ID Workbench chose. Codex has
    /// none: its `SessionStart` hook reports the ID.
    var sessionFlag: String? {
        switch self {
        case .opencode: "--session"
        case .pi: "--session-id"
        case .codex: nil
        }
    }

    /// A new session ID for `sessionFlag`. OpenCode refuses an ID that does not start with `ses`.
    func newSessionID() -> String? {
        switch self {
        case .pi: return UUID().uuidString.lowercased()
        case .opencode:
            let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
            return "ses_" + String((0..<26).map { _ in characters.randomElement()! })
        case .codex: return nil
        }
    }

    /// Whether `id` has this agent's form. The ID is typed into a shell, and
    /// Codex's comes from hook JSON that any process in the tab can send.
    func isValid(sessionID id: String) -> Bool {
        switch self {
        case .pi, .codex: UUID(uuidString: id) != nil
        case .opencode:
            id.hasPrefix("ses_") && (5...68).contains(id.count)
                && id.dropFirst(4).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        }
    }

    /// The line typed into the shell to resume session `id`, in the folder the tab started in.
    func resumeLine(sessionID id: String) -> String {
        switch self {
        case .opencode: "opencode --session \(id)\n"
        case .pi: "pi --session-id \(id)\n"
        case .codex: "codex resume \(id)\n"
        }
    }

    /// Words that already choose a session, or a subcommand's, in a launch line.
    private static let sessionOptions: Set<String> = [
        "--session", "-s", "--session-id", "--continue", "-c", "--resume", "-r", "--fork", "--no-session",
    ]

    /// A launch button's line when it starts a resumable agent's interactive
    /// session: the agent, the ID Workbench chose (nil for Codex), and the line
    /// with the session flag after the command word. Nil for any other line,
    /// one that runs a subcommand (`opencode run`), or one that already
    /// chooses a session. The saved button keeps its line.
    static func prepare(_ line: String) -> (agent: ResumableAgent, sessionID: String?, line: String)? {
        let words = line.split(whereSeparator: \.isWhitespace)
        guard let commandIndex = words.firstIndex(where: { !isAssignment($0) }),
            let agent = ResumableAgent(command: String(words[commandIndex]))
        else { return nil }
        let rest = words[(commandIndex + 1)...]
        if let next = rest.first, !next.hasPrefix("-"), !next.contains(WorkNaming.promptVariable) { return nil }
        let choosesSession = rest.contains { word in
            sessionOptions.contains(String(word.split(separator: "=", maxSplits: 1).first ?? word))
        }
        guard !choosesSession else { return nil }
        guard let flag = agent.sessionFlag, let id = agent.newSessionID() else { return (agent, nil, line) }
        let command = words[commandIndex]
        let typed = line[..<command.endIndex] + " \(flag) \(id)" + line[command.endIndex...]
        return (agent, id, String(typed))
    }

    private static func isAssignment(_ word: Substring) -> Bool {
        guard let equals = word.firstIndex(of: "="), equals != word.startIndex else { return false }
        return word[..<equals].allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
}

/// A tab's resumable agent and its session, when known. A Codex tab has no ID
/// until its `SessionStart` hook reports one. Claude's session stays in
/// `WorkTab.sessionID`, so the release build reads the store as before.
struct AgentSession: Codable, Equatable, Hashable, Sendable {
    var agent: ResumableAgent
    var id: String?
}
