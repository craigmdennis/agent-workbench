import Foundation

/// Reads one hook's JSON, as Claude Code or Codex passes it to a hook on its
/// standard input, into the signal it means (feasibility question 2).
enum AgentHookEvent {
    /// The tools whose call waits for the user: a question, or a plan to approve.
    static let questionTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]
    /// The notifications that wait for the user: an MCP server asks for input.
    private static let inputNotifications: Set<String> = ["elicitation_dialog", "elicitation_url_dialog"]

    static func signal(from json: [String: Any]) -> AgentSignal? {
        let tool = json["tool_name"] as? String
        // A subagent's events carry its ID (Claude).
        let requester = json["agent_id"] as? String
        let event = json["hook_event_name"] as? String
        switch event {
        case "SessionStart":
            return .sessionStarted
        case "UserPromptSubmit":
            return .promptSubmitted
        case "PermissionRequest":
            return .needsPermission(tool: tool, requester: requester)
        case "PreToolUse":
            guard let tool, questionTools.contains(tool) else { return nil }
            return .needsAnswer(message: firstQuestion(json["tool_input"]), requester: requester)
        case "PostToolUse", "PostToolUseFailure":
            let loop =
                event == "PostToolUse"
                ? loopChange(tool: tool, input: json["tool_input"], response: json["tool_response"]) : nil
            return .toolFinished(requester: requester, loop: loop)
        case "Notification":
            guard let type = json["notification_type"] as? String, inputNotifications.contains(type) else { return nil }
            return .needsAnswer(message: json["message"] as? String, requester: requester)
        case "SubagentStart":
            return requester.map(AgentSignal.subagentStarted)
        case "SubagentStop":
            return requester.map(AgentSignal.subagentStopped)
        case "Stop", "StopFailure":
            // `StopFailure` puts the API error's text in the last message.
            return .turnEnded(lastMessage: json["last_assistant_message"] as? String)
        case "Interrupt":
            return .interrupted
        case "SessionEnd":
            // `/clear` ends one session and starts the next in the same agent.
            return json["reason"] as? String == "clear" ? nil : .sessionEnded
        default:
            return nil
        }
    }

    /// A `/loop` starting or stopping: a recurring `CronCreate` job (a loop
    /// with an interval), its `CronDelete`, or a `ScheduleWakeup` (a loop
    /// without one). A one-shot `CronCreate` is a reminder, not a loop.
    private static func loopChange(tool: String?, input: Any?, response: Any?) -> LoopChange? {
        let input = input as? [String: Any]
        let response = response as? [String: Any]
        switch tool {
        case "ScheduleWakeup":
            return input?["stop"] as? Bool == true ? .wakeupStopped : .wakeupScheduled
        case "CronCreate":
            guard response?["recurring"] as? Bool == true, let id = response?["id"] as? String else { return nil }
            return .jobCreated(id)
        case "CronDelete":
            return (input?["id"] as? String).map(LoopChange.jobDeleted)
        default:
            return nil
        }
    }

    /// The first question of an `AskUserQuestion` call.
    private static func firstQuestion(_ input: Any?) -> String? {
        let questions = (input as? [String: Any])?["questions"] as? [[String: Any]]
        return questions?.first?["question"] as? String
    }
}

/// One message from the hook script: a first line with the tab, the agent's
/// process and the agent's name, then the hook's JSON unchanged.
struct HookMessage: Sendable, Equatable {
    let tabID: UUID
    let pid: pid_t
    let agent: AgentIdentity
    let json: Data

    init?(_ data: Data) {
        guard let newline = data.firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        let fields = String(decoding: data[..<newline], as: UTF8.self).split(separator: " ")
        guard fields.count == 3, let tabID = UUID(uuidString: String(fields[0])),
            let pid = pid_t(fields[1]), pid > 1, let agent = AgentIdentity(hookName: String(fields[2]))
        else { return nil }
        self.tabID = tabID
        self.pid = pid
        self.agent = agent
        self.json = Data(data[data.index(after: newline)...])
    }

    var signal: AgentSignal? {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        return AgentHookEvent.signal(from: object)
    }

    /// The agent's current folder: `cwd` in every hook's JSON, from Claude
    /// Code and Codex (spec "Current folder and branch").
    var cwd: String? {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
            let cwd = object["cwd"] as? String, !cwd.isEmpty
        else { return nil }
        return cwd
    }
    /// The agent's session ID: `session_id` in every hook's JSON, from Claude Code and Codex.
    var sessionID: String? {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        return object["session_id"] as? String
    }
}

/// An agent's request for a new tab, sent by `workbench.sh open-tab`: a first
/// line with the asking tab and `open-tab`, then the handoff text unchanged.
struct OpenTabRequest: Sendable, Equatable {
    let tabID: UUID
    let text: String
    /// `open-agent <agent> [<session ID>]`, from Workbench's OpenCode plugin: a tab that runs
    /// the agent's session, or a new session with no ID. The text is empty.
    var agent: ResumableAgent?
    var sessionID: String?

    init?(_ data: Data) {
        guard let newline = data.firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        let fields = String(decoding: data[..<newline], as: UTF8.self).split(separator: " ")
        guard fields.count >= 2, let tabID = UUID(uuidString: String(fields[0])) else { return nil }
        self.tabID = tabID
        self.text = String(decoding: data[data.index(after: newline)...], as: UTF8.self)
        switch (fields[1], fields.count) {
        case ("open-tab", 2): break
        case ("open-agent", 3...4):
            guard let agent = ResumableAgent(rawValue: String(fields[2])) else { return nil }
            self.agent = agent
            self.sessionID = fields.count == 4 ? String(fields[3]) : nil
        default: return nil
        }
    }
}
