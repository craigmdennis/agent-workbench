import Foundation
import Testing

@testable import Workbench

/// Resume for OpenCode, Pi and Codex: the launch line, the resume line, the
/// store, and their Closed work rows.
final class AgentResumeTests {
    private let root: URL
    private let sessions: ClaudeSessions

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkbenchAgentResume-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        sessions = ClaudeSessions(root: root.appendingPathComponent("claude-projects"))
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Launch line

    @Test func `The session flag goes after the command word, before Pi's --`() throws {
        let pi = try #require(ResumableAgent.prepare(#"pi -- "$WORKBENCH_PROMPT""#))
        let piID = try #require(pi.sessionID)
        #expect(pi.agent == .pi)
        #expect(UUID(uuidString: piID) != nil)
        #expect(pi.line == #"pi --session-id \#(piID) -- "$WORKBENCH_PROMPT""#)

        let open = try #require(ResumableAgent.prepare(#"FOO=1 ~/bin/opencode --prompt "$WORKBENCH_PROMPT""#))
        let openID = try #require(open.sessionID)
        #expect(ResumableAgent.opencode.isValid(sessionID: openID))
        #expect(open.line == #"FOO=1 ~/bin/opencode --session \#(openID) --prompt "$WORKBENCH_PROMPT""#)
    }

    @Test func `Codex keeps its line and gets its ID from its hook`() throws {
        let codex = try #require(ResumableAgent.prepare(#"codex "$WORKBENCH_PROMPT""#))
        #expect(codex.agent == .codex)
        #expect(codex.sessionID == nil)
        #expect(codex.line == #"codex "$WORKBENCH_PROMPT""#)
    }

    @Test(arguments: [
        #"opencode run "$WORKBENCH_PROMPT""#,
        "codex exec fix",
        "codex resume --last",
        "pi --continue",
        "opencode -s ses_abc",
        "pi --session-id=abc",
        "pi --no-session",
        "claude",
        "gemini -i x",
    ])
    func `A line with a subcommand, its own session or another agent is not resumable`(line: String) {
        #expect(ResumableAgent.prepare(line) == nil)
    }

    @Test func `A bare command is resumable`() {
        #expect(ResumableAgent.prepare("opencode")?.line.hasPrefix("opencode --session ses_") == true)
    }

    // MARK: - Resume line and IDs

    @Test func `Each agent resumes its own way, and an ID must have its agent's form`() {
        let uuid = UUID().uuidString.lowercased()
        #expect(ResumableAgent.pi.resumeLine(sessionID: uuid) == "pi --session-id \(uuid)\n")
        #expect(ResumableAgent.codex.resumeLine(sessionID: uuid) == "codex resume \(uuid)\n")
        #expect(ResumableAgent.opencode.resumeLine(sessionID: "ses_abc") == "opencode --session ses_abc\n")

        #expect(ResumableAgent.codex.isValid(sessionID: uuid))
        #expect(!ResumableAgent.codex.isValid(sessionID: "x; rm -rf ~"))
        #expect(ResumableAgent.opencode.isValid(sessionID: "ses_d76ae3160ffelSvfw3BiajBZCS"))
        #expect(!ResumableAgent.opencode.isValid(sessionID: "ses_"))
        #expect(!ResumableAgent.opencode.isValid(sessionID: "ses_a b"))
        #expect(!ResumableAgent.opencode.isValid(sessionID: uuid))
    }

    @Test func `A Codex hook's session ID is read from its JSON`() throws {
        let tab = UUID()
        let data = Data(
            "\(tab.uuidString) 4242 codex\n{\"hook_event_name\":\"SessionStart\",\"session_id\":\"abc\"}".utf8
        )
        let message = try #require(HookMessage(data))
        #expect(message.sessionID == "abc")
    }

    // MARK: - Store

    @Test func `The new fields round-trip, and a store without them loads`() throws {
        var project = Project(folderPath: "/tmp/p")
        project.tabs = [WorkTab(name: "t", folderPath: "/tmp/p")]
        project.tabs[0].agentSession = AgentSession(agent: .opencode, id: "ses_abc")
        project.closedAgentTabs = [
            ClosedTab(
                name: "c",
                folderPath: "/tmp/p",
                kind: .folder,
                sessionID: "ses_def",
                agent: .opencode,
                closedAt: Date(timeIntervalSince1970: 1)
            )
        ]
        let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        #expect(decoded == project)

        let old = try JSONDecoder().decode(
            Project.self,
            from: Data(#"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","folderPath":"/tmp/p"}"#.utf8)
        )
        #expect(old.closedAgentTabs.isEmpty)
    }

    @Test func `A store keeps one agent row per worktree, the newest`() {
        var store = ProjectStore()
        let project = store.addProject(folderPath: "/tmp/p")
        let row = { (id: String) in
            ClosedTab(name: id, folderPath: "/tmp/p/.worktree/w", kind: .worktree, sessionID: id, agent: .pi)
        }
        store.addClosedAgentTab(row("a"), to: project.id)
        store.addClosedAgentTab(row("b"), to: project.id)
        #expect(store.projects[0].closedAgentTabs.map(\.sessionID) == ["b"])

        store.pruneClosedAgentTabs(in: project.id) { _ in false }
        #expect(store.projects[0].closedAgentTabs.isEmpty)
    }

    // MARK: - Closed work

    @discardableResult
    private func git(_ arguments: [String], in folder: String) -> GitResult {
        let identity = ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false"]
        let result = Git.run(identity + arguments, in: folder)
        #expect(result.succeeded, "git \(arguments): \(result.error)")
        return result
    }

    private func makeRepo() -> String {
        let folder = root.appendingPathComponent("app").path
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        git(["init", "-b", "main"], in: folder)
        git(["commit", "--allow-empty", "-m", "first"], in: folder)
        return folder
    }

    private func list(_ repo: String, agents: [ClosedTab]) -> [ClosedWorkItem] {
        ClosedWork.list(
            .init(projectFolder: repo, openFolders: [], stored: [], storedAgents: agents, sessions: sessions)
        )
    }

    @Test func `A stored agent row in the main checkout resumes its ID, and a worktree row takes its agent row`() {
        let repo = makeRepo()
        let worktree = WorkNaming.worktreePath(repositoryRoot: repo, name: "feature")
        git(["worktree", "add", "-b", "feature", worktree], in: repo)
        let id = UUID().uuidString.lowercased()
        let agents = [
            ClosedTab(
                name: "Fix tests",
                folderPath: worktree,
                branch: "feature",
                kind: .worktree,
                sessionID: id,
                agent: .codex,
                closedAt: Date()
            ),
            ClosedTab(
                name: "Notes",
                folderPath: repo,
                branch: "main",
                kind: .mainCheckout,
                sessionID: "ses_abc",
                agent: .opencode,
                closedAt: Date(timeIntervalSinceNow: -60)
            ),
        ]

        let items = list(repo, agents: agents)
        #expect(items.map(\.name) == ["Fix tests", "Notes"])
        #expect(items.map(\.kind) == [.worktree, .mainCheckout])
        #expect(
            items.map(\.agentSession) == [
                AgentSession(agent: .codex, id: id), AgentSession(agent: .opencode, id: "ses_abc"),
            ]
        )
        #expect(items.map(\.canResume) == [true, true])
    }

    @Test func `A worktree's Claude session that ran after the agent tab closed wins the row`() throws {
        let repo = makeRepo()
        let worktree = WorkNaming.worktreePath(repositoryRoot: repo, name: "feature")
        git(["worktree", "add", "-b", "feature", worktree], in: repo)
        let directory = sessions.root.appendingPathComponent(
            ClaudeSessions.folderName(for: ClaudeSessions.realPath(worktree))
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let line = #"{"type":"user","isMeta":false,"message":{"role":"user","content":"Claude work"}}"#
        try (line + "\n").write(
            to: directory.appendingPathComponent("\(UUID().uuidString.lowercased()).jsonl"),
            atomically: true,
            encoding: .utf8
        )
        let older = ClosedTab(
            name: "Pi work",
            folderPath: worktree,
            branch: "feature",
            kind: .worktree,
            sessionID: UUID().uuidString.lowercased(),
            agent: .pi,
            closedAt: Date(timeIntervalSinceNow: -3600)
        )

        let item = try #require(list(repo, agents: [older]).first)
        #expect(item.session?.firstPrompt == "Claude work")
        #expect(item.agentSession == nil)
    }
}

extension AgentResumeTests {
    @Test func `The OpenCode plugin's request names the agent and the session, or no session`() throws {
        let tab = UUID()
        let named = try #require(OpenTabRequest(Data("\(tab.uuidString) open-agent opencode ses_abc\n".utf8)))
        #expect(named.agent == .opencode)
        #expect(named.sessionID == "ses_abc")
        let new = try #require(OpenTabRequest(Data("\(tab.uuidString) open-agent opencode\n".utf8)))
        #expect(new.agent == .opencode)
        #expect(new.sessionID == nil)
        #expect(OpenTabRequest(Data("\(tab.uuidString) open-agent claude\n".utf8)) == nil)
        #expect(OpenTabRequest(Data("\(tab.uuidString) open-tab\nhandoff".utf8))?.agent == nil)
    }

    @Test func `An OpenCode tab's shell turns OpenCode's tabs off and loads Workbench's plugin`() throws {
        let folder = URL(fileURLWithPath: "/tmp/Workbench Beta/agent-hooks/opencode")
        let environment = ResumableAgent.opencode.environment(sessionID: "ses_abc", pluginFolder: folder)
        let config = try #require(environment.first { $0.key == "OPENCODE_CLI_CONFIG_CONTENT" }?.value)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(config.utf8)) as? [String: Any])
        #expect((object["tabs"] as? [String: String]) == ["mode": "off"])
        #expect((object["plugins"] as? [String]) == [folder.path])
        #expect(environment.contains { $0 == ("WORKBENCH_OPENCODE_SESSION", "ses_abc") })
        #expect(ResumableAgent.pi.environment(sessionID: "x", pluginFolder: folder).isEmpty)
    }
}
