import Foundation
import Testing

@testable import Workbench

/// The transitions in `states.md`, the hook events of each agent, and when a
/// notification posts (decision 100).
struct AgentStatusTests {
    private let start = Date(timeIntervalSince1970: 1_000)
    private let later = Date(timeIntervalSince1970: 2_000)

    private func status(_ activity: AgentActivity?, hooks: Bool = true, requester: String? = nil) -> AgentStatus {
        AgentStatus(agent: .claude, pid: 42, hasHooks: hooks, activity: activity, since: start, requester: requester)
    }

    private func apply(_ signal: AgentSignal, to status: AgentStatus) -> (AgentActivity??, AgentNotice?) {
        let (next, notice) = AgentStatusMachine.apply(signal, to: status, now: later)
        return (next.map(\.activity), notice)
    }

    // MARK: - Transitions

    @Test func `A started agent shows no status until a prompt`() {
        let (activity, notice) = apply(.sessionStarted, to: status(nil))
        #expect(activity == .some(nil))
        #expect(notice == nil)
    }

    @Test(arguments: [AgentActivity?.none, .yourTurn])
    func `A prompt sets working and starts the arc's turn`(_ from: AgentActivity?) throws {
        let (next, notice) = AgentStatusMachine.apply(.promptSubmitted, to: status(from), now: later)
        #expect(next?.activity == .working)
        #expect(next?.since == later)
        #expect(notice == nil)
    }

    @Test func `A prompt while working keeps the arc's phase`() {
        let (next, _) = AgentStatusMachine.apply(.promptSubmitted, to: status(.working), now: later)
        #expect(next?.since == start)
    }

    @Test func `Stop ends the turn and notifies with the last message`() {
        let (activity, notice) = apply(.turnEnded(lastMessage: "Done."), to: status(.working))
        #expect(activity == .yourTurn)
        #expect(notice == .turnEnded(lastMessage: "Done."))
    }

    @Test func `A permission request needs you and names the tool`() {
        let (activity, notice) = apply(.needsPermission(tool: "Bash", requester: nil), to: status(.working))
        #expect(activity == .needsYou)
        #expect(notice == .needsYou(message: nil, tool: "Bash"))
    }

    @Test func `A question needs you with its text`() {
        let (activity, notice) = apply(.needsAnswer(message: "Which branch?", requester: nil), to: status(.working))
        #expect(activity == .needsYou)
        #expect(notice == .needsYou(message: "Which branch?", tool: nil))
    }

    @Test func `A second request while needs you does not notify again`() {
        let (activity, notice) = apply(.needsPermission(tool: "Edit", requester: nil), to: status(.needsYou))
        #expect(activity == .needsYou)
        #expect(notice == nil)
    }

    @Test func `The tool that asked ends needs you`() {
        let (next, notice) = AgentStatusMachine.apply(.toolFinished(requester: nil), to: status(.needsYou), now: later)
        #expect(next?.activity == .working)
        #expect(next?.since == later)
        #expect(notice == nil)
    }

    @Test func `Another subagent's tool leaves needs you`() {
        let (activity, _) = apply(.toolFinished(requester: "sub-2"), to: status(.needsYou, requester: "sub-1"))
        #expect(activity == .needsYou)
        let (resumed, _) = apply(.toolFinished(requester: "sub-1"), to: status(.needsYou, requester: "sub-1"))
        #expect(resumed == .working)
    }

    @Test func `The progress report resuming ends needs you`() {
        let (activity, _) = apply(.progressStarted, to: status(.needsYou))
        #expect(activity == .working)
    }

    /// Decision 99: only the agent's own signals leave needs you; no signal stands for a key press.
    @Test(arguments: [
        AgentSignal.sessionStarted, .toolFinished(requester: "other"), .needsAnswer(message: nil, requester: nil),
    ])
    func `Needs you stays until the agent works again`(_ signal: AgentSignal) {
        #expect(apply(signal, to: status(.needsYou)).0 == .needsYou)
    }

    @Test func `Escape clears the progress report: your turn, no notification`() {
        let (activity, notice) = apply(.progressCleared, to: status(.working))
        #expect(activity == .yourTurn)
        #expect(notice == nil)
    }

    /// Checked with Claude Code 2.1.329: the progress report clears as the
    /// permission prompt shows, in the same millisecond as `PermissionRequest`.
    @Test func `The progress report clearing at a permission prompt leaves needs you`() {
        #expect(apply(.progressCleared, to: status(.needsYou)).0 == .needsYou)
    }

    /// Checked with Claude Code 2.1.329: a denial sets the progress report
    /// for a moment and clears it, and sends no hook.
    @Test func `A denied permission ends the turn without a notification`() throws {
        let (resumed, _) = AgentStatusMachine.apply(.progressStarted, to: status(.needsYou), now: later)
        #expect(resumed?.activity == .working)
        let (ended, notice) = AgentStatusMachine.apply(.progressCleared, to: try #require(resumed), now: later)
        #expect(ended?.activity == .yourTurn)
        #expect(notice == nil)
    }

    @Test func `A Stop after the progress report cleared still notifies, once`() {
        let (cleared, _) = AgentStatusMachine.apply(.progressCleared, to: status(.working), now: later)
        let (stopped, notice) = AgentStatusMachine.apply(.turnEnded(lastMessage: "Done."), to: cleared!, now: later)
        #expect(stopped?.activity == .yourTurn)
        #expect(notice == .turnEnded(lastMessage: "Done."))
        let (_, again) = AgentStatusMachine.apply(.turnEnded(lastMessage: "Done."), to: stopped!, now: later)
        #expect(again == nil)
    }

    @Test func `An interrupt is your turn and its Stop does not notify`() {
        let (interrupted, notice) = AgentStatusMachine.apply(.interrupted, to: status(.working), now: later)
        #expect(interrupted?.activity == .yourTurn)
        #expect(notice == nil)
        #expect(AgentStatusMachine.apply(.turnEnded(lastMessage: nil), to: interrupted!, now: later).1 == nil)
    }

    @Test(arguments: [AgentActivity.working, .yourTurn, .needsYou])
    func `The session ending is no status`(_ from: AgentActivity) {
        #expect(AgentStatusMachine.apply(.sessionEnded, to: status(from)).0 == nil)
    }

    @Test func `A new prompt after your turn notifies at the next Stop`() throws {
        var ended = status(.yourTurn)
        ended.turnNotified = true
        let working = try #require(AgentStatusMachine.apply(.promptSubmitted, to: ended, now: later).0)
        #expect(AgentStatusMachine.apply(.turnEnded(lastMessage: nil), to: working).1 == .turnEnded(lastMessage: nil))
    }

    @Test func `A Stop while subagents run works on until the last one stops, then notifies`() throws {
        var running = status(.working)
        running.subagents = ["a1", "a2"]
        let (stopped, notice) = AgentStatusMachine.apply(.turnEnded(lastMessage: "Done."), to: running, now: later)
        #expect(stopped?.activity == .working)
        #expect(notice == nil)
        // The progress report clears as the agent idles: its subagents still work.
        let (cleared, _) = AgentStatusMachine.apply(.progressCleared, to: try #require(stopped), now: later)
        #expect(cleared?.activity == .working)
        let (one, _) = AgentStatusMachine.apply(.subagentStopped("a1"), to: try #require(cleared), now: later)
        #expect(one?.activity == .working)
        let (last, ended) = AgentStatusMachine.apply(.subagentStopped("a2"), to: try #require(one), now: later)
        #expect(last?.activity == .yourTurn)
        #expect(ended == .turnEnded(lastMessage: "Done."))
    }

    @Test func `A subagent that stops during the turn leaves it working`() throws {
        let (started, _) = AgentStatusMachine.apply(.subagentStarted("a1"), to: status(.working), now: later)
        let (stopped, notice) = AgentStatusMachine.apply(.subagentStopped("a1"), to: try #require(started), now: later)
        #expect(stopped?.activity == .working)
        #expect(stopped?.subagents.isEmpty == true)
        #expect(notice == nil)
    }

    @Test func `A prompt while subagents run drops the waiting Stop`() throws {
        var waiting = status(.working)
        waiting.subagents = ["a1"]
        waiting.deferredStop = .turnEnded(lastMessage: nil)
        let (prompted, _) = AgentStatusMachine.apply(.promptSubmitted, to: waiting, now: later)
        let (stopped, notice) = AgentStatusMachine.apply(.subagentStopped("a1"), to: try #require(prompted), now: later)
        #expect(stopped?.activity == .working)
        #expect(notice == nil)
    }

    // MARK: - Agents with no hooks

    @Test func `A fallback bell ends each turn and notifies each time`() {
        let (first, notice) = AgentStatusMachine.apply(.turnEnded(lastMessage: nil), to: status(nil, hooks: false))
        #expect(first?.activity == .yourTurn)
        #expect(notice == .turnEnded(lastMessage: nil))
        #expect(AgentStatusMachine.apply(.turnEnded(lastMessage: nil), to: first!).1 == .turnEnded(lastMessage: nil))
    }

    @Test func `A fallback agent works while it reports progress`() {
        let (working, _) = AgentStatusMachine.apply(.progressStarted, to: status(.yourTurn, hooks: false))
        #expect(working?.activity == .working)
        let (ended, notice) = AgentStatusMachine.apply(.progressCleared, to: working!)
        #expect(ended?.activity == .yourTurn)
        #expect(notice == .turnEnded(lastMessage: nil))
    }

    @Test func `An agent with hooks does not start working from progress alone`() {
        #expect(apply(.progressStarted, to: status(.yourTurn)).0 == .yourTurn)
    }

    // MARK: - Hook events, per agent

    private func signal(_ json: String) -> AgentSignal? {
        let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        return object.flatMap(AgentHookEvent.signal)
    }

    @Test func `Claude's events map to signals`() {
        #expect(signal(#"{"hook_event_name":"SessionStart","source":"startup"}"#) == .sessionStarted)
        #expect(signal(#"{"hook_event_name":"UserPromptSubmit","prompt":"hi"}"#) == .promptSubmitted)
        #expect(
            signal(#"{"hook_event_name":"PermissionRequest","tool_name":"Bash"}"#)
                == .needsPermission(tool: "Bash", requester: nil)
        )
        #expect(
            signal(#"{"hook_event_name":"PermissionRequest","tool_name":"Edit","agent_id":"a1"}"#)
                == .needsPermission(tool: "Edit", requester: "a1")
        )
        #expect(
            signal(
                #"{"hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Which branch?"}]}}"#
            )
                == .needsAnswer(message: "Which branch?", requester: nil)
        )
        #expect(
            signal(#"{"hook_event_name":"PreToolUse","tool_name":"ExitPlanMode","tool_input":{}}"#)
                == .needsAnswer(message: nil, requester: nil)
        )
        #expect(signal(#"{"hook_event_name":"PreToolUse","tool_name":"Bash"}"#) == nil)
        #expect(signal(#"{"hook_event_name":"PostToolUse","tool_name":"Bash"}"#) == .toolFinished(requester: nil))
        #expect(
            signal(#"{"hook_event_name":"PostToolUseFailure","tool_name":"Bash","agent_id":"a1"}"#)
                == .toolFinished(requester: "a1")
        )
        #expect(
            signal(#"{"hook_event_name":"Notification","notification_type":"elicitation_dialog","message":"Sign in"}"#)
                == .needsAnswer(message: "Sign in", requester: nil)
        )
        #expect(
            signal(#"{"hook_event_name":"Notification","notification_type":"permission_prompt","message":"x"}"#) == nil
        )
        #expect(signal(#"{"hook_event_name":"Notification","notification_type":"idle_prompt"}"#) == nil)
        #expect(
            signal(#"{"hook_event_name":"Stop","last_assistant_message":"Done."}"#) == .turnEnded(lastMessage: "Done.")
        )
        #expect(
            signal(#"{"hook_event_name":"StopFailure","error":"rate_limit","last_assistant_message":"Rate limited"}"#)
                == .turnEnded(lastMessage: "Rate limited")
        )
        #expect(
            signal(#"{"hook_event_name":"SubagentStart","agent_id":"a1","agent_type":"Explore"}"#)
                == .subagentStarted("a1")
        )
        #expect(signal(#"{"hook_event_name":"SubagentStop","agent_id":"a1"}"#) == .subagentStopped("a1"))
        #expect(signal(#"{"hook_event_name":"SubagentStop"}"#) == nil)
        #expect(signal(#"{"hook_event_name":"SessionEnd","reason":"prompt_input_exit"}"#) == .sessionEnded)
        #expect(signal(#"{"hook_event_name":"SessionEnd","reason":"clear"}"#) == nil)
    }

    @Test func `Claude's loop tools map to loop changes`() {
        #expect(
            signal(
                #"{"hook_event_name":"PostToolUse","tool_name":"CronCreate","tool_input":{"cron":"*/5 * * * *","prompt":"x"},"tool_response":{"id":"78dec945","recurring":true}}"#
            )
                == .toolFinished(requester: nil, loop: .jobCreated("78dec945"))
        )
        #expect(
            signal(
                #"{"hook_event_name":"PostToolUse","tool_name":"CronCreate","tool_response":{"id":"r1","recurring":false}}"#
            )
                == .toolFinished(requester: nil)
        )
        #expect(
            signal(#"{"hook_event_name":"PostToolUse","tool_name":"CronDelete","tool_input":{"id":"78dec945"}}"#)
                == .toolFinished(requester: nil, loop: .jobDeleted("78dec945"))
        )
        #expect(
            signal(
                #"{"hook_event_name":"PostToolUse","tool_name":"ScheduleWakeup","tool_input":{"delaySeconds":1200}}"#
            )
                == .toolFinished(requester: nil, loop: .wakeupScheduled)
        )
        #expect(
            signal(#"{"hook_event_name":"PostToolUse","tool_name":"ScheduleWakeup","tool_input":{"stop":true}}"#)
                == .toolFinished(requester: nil, loop: .wakeupStopped)
        )
        #expect(
            signal(#"{"hook_event_name":"PostToolUseFailure","tool_name":"ScheduleWakeup","tool_input":{}}"#)
                == .toolFinished(requester: nil)
        )
    }

    @Test func `A cron loop runs until its job is deleted`() throws {
        let created = try #require(
            AgentStatusMachine.apply(.toolFinished(requester: nil, loop: .jobCreated("j")), to: status(.working)).0
        )
        let ended = try #require(AgentStatusMachine.apply(.turnEnded(lastMessage: nil), to: created).0)
        #expect(ended.isLooping)
        let deleted = try #require(
            AgentStatusMachine.apply(.toolFinished(requester: nil, loop: .jobDeleted("j")), to: ended).0
        )
        #expect(!deleted.isLooping)
    }

    @Test func `A wakeup loop runs while each turn schedules the next`() throws {
        var current = status(.working)
        current = try #require(
            AgentStatusMachine.apply(.toolFinished(requester: nil, loop: .wakeupScheduled), to: current).0
        )
        current = try #require(AgentStatusMachine.apply(.turnEnded(lastMessage: nil), to: current).0)
        #expect(current.isLooping)
        // The wakeup fires; the turn works and schedules again.
        current = try #require(AgentStatusMachine.apply(.promptSubmitted, to: current).0)
        #expect(current.isLooping)
        current = try #require(
            AgentStatusMachine.apply(.toolFinished(requester: nil, loop: .wakeupScheduled), to: current).0
        )
        current = try #require(AgentStatusMachine.apply(.turnEnded(lastMessage: nil), to: current).0)
        #expect(current.isLooping)
        // A turn that schedules nothing ends the loop.
        current = try #require(AgentStatusMachine.apply(.turnEnded(lastMessage: nil), to: current).0)
        #expect(!current.isLooping)
        // `stop: true` ends it at once.
        current = try #require(
            AgentStatusMachine.apply(.toolFinished(requester: nil, loop: .wakeupScheduled), to: current).0
        )
        current = try #require(
            AgentStatusMachine.apply(.toolFinished(requester: nil, loop: .wakeupStopped), to: current).0
        )
        #expect(!current.isLooping)
    }

    @Test func `Codex's events map to signals`() {
        #expect(signal(#"{"hook_event_name":"UserPromptSubmit","prompt":"hi"}"#) == .promptSubmitted)
        #expect(
            signal(#"{"hook_event_name":"PermissionRequest","tool_name":"shell"}"#)
                == .needsPermission(tool: "shell", requester: nil)
        )
        #expect(signal(#"{"hook_event_name":"PostToolUse","tool_name":"shell"}"#) == .toolFinished(requester: nil))
        #expect(
            signal(#"{"hook_event_name":"Stop","last_assistant_message":"Done."}"#) == .turnEnded(lastMessage: "Done.")
        )
        #expect(signal(#"{"hook_event_name":"Interrupt"}"#) == .interrupted)
    }

    @Test func `A hook message reads its first line`() throws {
        let tab = UUID()
        let message = try #require(
            HookMessage(Data("\(tab.uuidString) 4242 codex\n{\"hook_event_name\":\"Stop\"}".utf8))
        )
        #expect(message.tabID == tab)
        #expect(message.pid == 4242)
        #expect(message.agent == .codex)
        #expect(message.signal == .turnEnded(lastMessage: nil))
        #expect(HookMessage(Data("not-a-tab 1 claude\n{}".utf8)) == nil)
        #expect(HookMessage(Data("\(tab.uuidString) 4242 opencode\n{}".utf8)) == nil)
        #expect(HookMessage(Data("\(tab.uuidString) 4242 claude".utf8)) == nil)
    }

    // MARK: - Which agent a tab runs

    @Test func `The foreground command names the agent`() {
        #expect(ForegroundProcess.agent(argv: ["claude"]) == .claude)
        #expect(ForegroundProcess.agent(argv: ["/opt/homebrew/bin/codex", "--yolo"]) == .codex)
        #expect(ForegroundProcess.agent(argv: ["/Users/me/.opencode/bin/opencode"]) == .other("opencode"))
        #expect(
            ForegroundProcess.agent(argv: ["/usr/bin/python3.12", "/Users/me/.local/bin/aider"]) == .other("aider")
        )
        #expect(
            ForegroundProcess.agent(argv: ["node", "/usr/local/lib/node_modules/gemini/bin/gemini.js"])
                == .other("gemini")
        )
        #expect(ForegroundProcess.agent(argv: ["-zsh"]) == nil)
        #expect(ForegroundProcess.agent(argv: ["vim", "claude"]) == nil)
        #expect(ForegroundProcess.agent(argv: []) == nil)
    }

    // MARK: - Notifications

    @Test(arguments: [(true, true, false), (true, false, false), (false, false, true)])
    func `A finished turn notifies only while Workbench is inactive`(_ active: Bool, _ inFocus: Bool, _ posts: Bool) {
        #expect(
            AgentNotificationRule.shouldPost(.turnEnded(lastMessage: nil), appIsActive: active, tabInFocus: inFocus)
                == posts
        )
    }

    @Test(arguments: [(true, true, false), (true, false, true), (false, false, true), (false, true, true)])
    func `Needs you notifies unless its tab is in focus`(_ active: Bool, _ inFocus: Bool, _ posts: Bool) {
        #expect(
            AgentNotificationRule.shouldPost(
                .needsYou(message: nil, tool: nil),
                appIsActive: active,
                tabInFocus: inFocus
            ) == posts
        )
    }

    @Test func `Notification text follows copy.md`() {
        let tab = UUID()
        let ended = AgentNotification(
            .turnEnded(lastMessage: "Added **the** `steer`\n\n button"),
            tabID: tab,
            tabName: "add-steer-button",
            projectName: "hermes-ios",
            agent: .claude
        )
        #expect(ended.title == "add-steer-button: your turn")
        #expect(ended.subtitle == "hermes-ios")
        #expect(ended.body == "Added the steer button")
        #expect(ended.identifier == "\(tab.uuidString)-turnEnded")
        #expect(
            AgentNotification(
                .turnEnded(lastMessage: nil),
                tabID: tab,
                tabName: "t",
                projectName: "p",
                agent: .other("aider")
            ).body
                == "aider finished and waits for your prompt"
        )
        #expect(
            AgentNotification(
                .needsYou(message: nil, tool: "Bash"),
                tabID: tab,
                tabName: "t",
                projectName: "p",
                agent: .claude
            ).body
                == "Claude needs your permission to use Bash"
        )
        #expect(
            AgentNotification(
                .needsYou(message: nil, tool: nil),
                tabID: tab,
                tabName: "t",
                projectName: "p",
                agent: .codex
            ).body
                == "Codex stopped for a question, a decision or an approval"
        )
        let asked = AgentNotification(
            .needsYou(message: "Which branch?", tool: nil),
            tabID: tab,
            tabName: "t",
            projectName: "p",
            agent: .claude
        )
        #expect(asked.title == "t: needs you")
        #expect(asked.body == "Which branch?")
    }

    @Test func `Messages lose Markdown marks and extra whitespace`() {
        #expect(
            AgentMessage.clean("Ran `swift test`:\n\n* **14** passed, _none_ failed")
                == "Ran swift test: 14 passed, none failed"
        )
        #expect(AgentMessage.clean("Renamed snake_case_name") == "Renamed snake_case_name")
        #expect(AgentMessage.clean("  \n ") == nil)
        #expect(AgentMessage.clean(nil) == nil)
    }
}
