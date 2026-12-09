import Foundation

/// What a tab's agent is doing, as the tab bar shows it (A1 to A3). A tab
/// with no status (A4) has no value.
enum AgentActivity: Equatable, Sendable {
    case working  // A1, A5
    case yourTurn  // A2
    case needsYou  // A3
}

/// The coding agent a tab runs. Claude and Codex report through Workbench's
/// hooks; any other agent through its terminal's bell, desktop notifications
/// and progress report, and is named by its process (copy answer 5).
enum AgentIdentity: Equatable, Hashable, Sendable {
    case claude, codex
    case other(String)

    /// The name the hook script sends: `claude` or `codex`.
    init?(hookName: String) {
        switch hookName {
        case "claude": self = .claude
        case "codex": self = .codex
        default: return nil
        }
    }

    var displayName: String {
        switch self {
        case .claude: L10n.agentClaude
        case .codex: L10n.agentCodex
        case .other(let name): name
        }
    }
}

/// One report from an agent or its terminal, read from a hook message
/// (`AgentHookEvent`) or a libghostty action.
enum AgentSignal: Equatable, Sendable {
    /// The agent started or resumed a session. It shows no status until a prompt.
    case sessionStarted
    case promptSubmitted
    /// A tool waits for permission. `requester` is the subagent that asked, if any.
    case needsPermission(tool: String?, requester: String?)
    /// A question, a plan to approve or an MCP server's input request.
    case needsAnswer(message: String?, requester: String?)
    /// A tool ended: the agent works again after a permission or a question.
    /// `loop` is set when the tool started or stopped a `/loop`.
    case toolFinished(requester: String?, loop: LoopChange? = nil)
    /// A subagent started or stopped (Claude's `SubagentStart`, `SubagentStop`).
    case subagentStarted(String)
    case subagentStopped(String)
    /// `Stop`, `StopFailure`, or a fallback agent's bell or desktop notification.
    case turnEnded(lastMessage: String?)
    /// The user interrupted the turn (Codex's `Interrupt`).
    case interrupted
    /// The agent's session ended, or its process exited.
    case sessionEnded
    /// The terminal's progress report (OSC 9;4) started or cleared.
    case progressStarted
    case progressCleared
}

/// A `/loop` starting or stopping, read from the tool that did it.
enum LoopChange: Equatable, Sendable {
    case jobCreated(String)
    case jobDeleted(String)
    case wakeupScheduled
    case wakeupStopped
}

/// What a transition asks the user to hear about, before the rule for when
/// to post it (`AgentNotificationRule`).
enum AgentNotice: Equatable, Sendable {
    case turnEnded(lastMessage: String?)  // N1
    case needsYou(message: String?, tool: String?)  // N2
}

/// A tab's agent and what it does.
struct AgentStatus: Equatable, Sendable {
    var agent: AgentIdentity
    /// The agent's process: its hooks' parent, or the terminal's foreground leader.
    var pid: pid_t
    /// Whether the agent reports through Workbench's hooks. Without them,
    /// the terminal's bell, notifications and progress report stand in.
    var hasHooks: Bool
    /// Nil until the first prompt or signal (A4).
    var activity: AgentActivity?
    /// When the agent last became busy: the start of its arc's turn (A1).
    var since: Date
    /// While needs you: the subagent that asked, or nil for the agent itself.
    var requester: String?
    /// Whether this turn's end has notified: a `Stop` that arrives after the
    /// progress report cleared still notifies, and only once.
    var turnNotified = false
    /// The subagents that started and have not stopped.
    var subagents: Set<String> = []
    /// The agent's `Stop` while subagents ran: the tab works on, and the
    /// turn ends when the last subagent stops.
    var deferredStop: AgentSignal?
    /// The recurring `CronCreate` jobs no `CronDelete` removed: `/loop` with an interval.
    var loopJobs: Set<String> = []
    /// `/loop` without an interval: the last turn scheduled its next wakeup.
    var wakeupScheduled = false
    /// The turn in progress called `ScheduleWakeup`.
    var wakeupThisTurn = false

    /// A loop runs in the session: the tab shows it.
    var isLooping: Bool { !loopJobs.isEmpty || wakeupScheduled }

    init(
        agent: AgentIdentity,
        pid: pid_t,
        hasHooks: Bool,
        activity: AgentActivity? = nil,
        since: Date = .now,
        requester: String? = nil
    ) {
        self.agent = agent
        self.pid = pid
        self.hasHooks = hasHooks
        self.activity = activity
        self.since = since
        self.requester = requester
    }
}

/// The transitions in `states.md`.
enum AgentStatusMachine {
    /// Applies `signal` to `status`. Returns the new status, nil when the
    /// agent is gone (A4), and the notice the transition asks for.
    static func apply(_ signal: AgentSignal, to status: AgentStatus, now: Date = .now) -> (AgentStatus?, AgentNotice?) {
        var next = status
        let before = status.activity
        switch signal {
        case .sessionStarted:
            return (next, nil)

        case .promptSubmitted:
            next.deferredStop = nil
            next.becomeWorking(now)
            return (next, nil)

        case .subagentStarted(let id):
            next.subagents.insert(id)
            return (next, nil)

        case .subagentStopped(let id):
            next.subagents.remove(id)
            guard next.subagents.isEmpty, let stop = next.deferredStop else { return (next, nil) }
            next.deferredStop = nil
            return apply(stop, to: next, now: now)

        case .needsPermission(let tool, let requester):
            next.activity = .needsYou
            next.requester = requester
            return (next, before == .needsYou ? nil : .needsYou(message: nil, tool: tool))

        case .needsAnswer(let message, let requester):
            next.activity = .needsYou
            next.requester = requester
            return (next, before == .needsYou ? nil : .needsYou(message: message, tool: nil))

        case .toolFinished(let requester, let loop):
            if let loop { next.apply(loop) }
            // Only the tool that asked ends needs you: another subagent's
            // tools run on while the question stays on screen.
            guard before == .needsYou, requester == status.requester else { return (next, nil) }
            next.becomeWorking(now)
            return (next, nil)

        case .turnEnded(let lastMessage):
            // A turn that ends while subagents run works on until the last
            // one stops. A subagent that needs you stays needs you.
            guard status.subagents.isEmpty else {
                next.deferredStop = signal
                if before != .needsYou { next.becomeWorking(now) }
                return (next, nil)
            }
            next.activity = .yourTurn
            // A dynamic loop goes on only while each turn schedules the next wakeup.
            // shortcut: a turn the user prompts mid-loop clears the glyph though its wakeup may still fire; read the wakeup's fire time if that matters.
            next.wakeupScheduled = status.wakeupThisTurn
            next.wakeupThisTurn = false
            // An agent with no hooks sends nothing between turns, so each of
            // its bells ends a turn; repeats replace one notification.
            guard !status.turnNotified || !status.hasHooks else { return (next, nil) }
            next.turnNotified = true
            return (next, .turnEnded(lastMessage: lastMessage))

        case .interrupted:
            guard before == .working || before == .needsYou else { return (next, nil) }
            next.activity = .yourTurn
            // The user ended the turn: a `Stop` after it does not notify.
            next.turnNotified = true
            return (next, nil)

        case .sessionEnded:
            return (nil, nil)

        case .progressStarted:
            // Claude's progress report resumes after a granted permission
            // (decision 99); an agent with no hooks works while it reports progress.
            guard before == .needsYou || (!status.hasHooks && before != .working) else { return (next, nil) }
            next.becomeWorking(now)
            return (next, nil)

        case .progressCleared:
            // Claude clears its progress report when it shows a permission
            // prompt, so a clear never ends needs you. Escape and a denied
            // permission fire no `Stop` (feasibility 2), but Claude sets its
            // progress report again for a moment and clears it, which ends the
            // turn here, from working. The user ended it, so it does not
            // notify. An agent with no hooks has ended its turn. While the
            // agent waits on its subagents, they still work.
            guard before == .working, status.deferredStop == nil else { return (next, nil) }
            next.activity = .yourTurn
            guard !status.hasHooks, !status.turnNotified else { return (next, nil) }
            next.turnNotified = true
            return (next, .turnEnded(lastMessage: nil))
        }
    }
}

extension AgentStatus {
    fileprivate mutating func apply(_ loop: LoopChange) {
        switch loop {
        case .jobCreated(let id): loopJobs.insert(id)
        case .jobDeleted(let id): loopJobs.remove(id)
        case .wakeupScheduled:
            wakeupScheduled = true
            wakeupThisTurn = true
        case .wakeupStopped:
            wakeupScheduled = false
            wakeupThisTurn = false
        }
    }

    fileprivate mutating func becomeWorking(_ now: Date) {
        if activity != .working {
            since = now
            turnNotified = false
        }
        activity = .working
        requester = nil
    }
}

/// When a notice becomes a macOS notification (decision 100).
enum AgentNotificationRule {
    /// N1 only while Workbench is not the active app; N2 whenever its tab is
    /// not the tab in focus: Workbench inactive, or another tab or window in front.
    static func shouldPost(_ notice: AgentNotice, appIsActive: Bool, tabInFocus: Bool) -> Bool {
        switch notice {
        case .turnEnded: !appIsActive
        case .needsYou: !(appIsActive && tabInFocus)
        }
    }
}

/// An agent's message as a notification shows it (copy answer 1): each run
/// of whitespace, newlines included, becomes one space, and Markdown's
/// emphasis and code marks go. macOS cuts the length.
enum AgentMessage {
    static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        var result = text.replacingOccurrences(of: "`", with: "")
        for mark in ["**", "__", "~~"] { result = result.replacingOccurrences(of: mark, with: "") }
        // A single `*` or `_` at a word's edge is emphasis; inside a word (snake_case) it stays.
        result = result.replacingOccurrences(
            of: #"(?<![\p{L}\p{N}])[*_]|[*_](?![\p{L}\p{N}])"#,
            with: "",
            options: .regularExpression
        )
        result = result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? nil : result
    }
}
