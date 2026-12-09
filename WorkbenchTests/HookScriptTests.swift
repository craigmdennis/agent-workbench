import Foundation
import Testing

@testable import Workbench

/// The hook script never slows or breaks an agent: it exits 0 within a
/// second whatever Workbench does, and reaches the socket when it listens.
@Suite(.serialized)
final class HookScriptTests {
    private let folder: URL

    init() throws {
        // Short: a socket path is at most 104 bytes.
        folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(
            "wbh-\(UUID().uuidString.prefix(8))"
        )
        try AgentHooks.install(in: folder)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private struct Run {
        let status: Int32
        let seconds: Double
        let output: String
    }

    private func run(
        _ arguments: [String],
        environment: [String: String],
        input: String = #"{"hook_event_name":"Stop"}"#
    ) throws -> Run {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [AgentHooks.scriptURL(in: folder).path] + arguments
        process.environment = ["PATH": "/usr/bin:/bin"].merging(environment) { $1 }
        let stdin = Pipe()
        let stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        let start = Date.now
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        let output = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return Run(status: process.terminationStatus, seconds: Date.now.timeIntervalSince(start), output: output)
    }

    @Test func `Outside Workbench it exits 0 at once`() throws {
        let result = try run(["claude"], environment: [:])
        #expect(result.status == 0)
        #expect(result.seconds < 1)
        #expect(result.output.isEmpty)
    }

    @Test func `With no socket it exits 0 within a second`() throws {
        let result = try run(
            ["claude"],
            environment: [
                "WORKBENCH_TAB": UUID().uuidString,
                "WORKBENCH_SOCKET": folder.appendingPathComponent("gone.sock").path,
            ]
        )
        #expect(result.status == 0)
        #expect(result.seconds < 1)
    }

    @Test func `Codex's Stop gets JSON on its output, also outside Workbench`() throws {
        #expect(try run(["codex", "Stop"], environment: [:]).output == "{}\n")
        #expect(try run(["codex", "UserPromptSubmit"], environment: [:]).output.isEmpty)
    }

    @Test(
        .disabled(
            if: ProcessInfo.processInfo.environment["WORKBENCH_CI"] != nil,
            "No message on the macos-26 CI runner: issue #46"
        )
    )
    func `A listening Workbench gets the message`() async throws {
        let tab = UUID()
        let socket = folder.appendingPathComponent("hooks.sock").path
        let (messages, continuation) = AsyncStream<HookMessage>.makeStream()
        let server = try HookServer.start(path: socket) { continuation.yield($0) }.get()
        defer { server.stop() }

        let result = try run(
            ["claude"],
            environment: ["WORKBENCH_TAB": tab.uuidString, "WORKBENCH_SOCKET": socket],
            input: #"{"hook_event_name":"PermissionRequest","tool_name":"Bash"}"#
        )
        #expect(result.status == 0)
        #expect(result.seconds < 1)

        let timeout = Task {
            try? await Task.sleep(for: .seconds(3))
            continuation.finish()
        }
        defer { timeout.cancel() }
        var received: HookMessage?
        for await message in messages {
            received = message
            break
        }
        let message = try #require(received)
        #expect(message.tabID == tab)
        #expect(message.agent == .claude)
        #expect(message.signal == .needsPermission(tool: "Bash", requester: nil))
    }

    // MARK: - The workbench command

    private struct CommandRun {
        let status: Int32
        let seconds: Double
        let output: String
        let error: String
    }

    /// Runs `workbench.sh` off the main thread, as the server answers from the main queue.
    private func command(
        _ arguments: [String],
        environment: [String: String],
        input: String = ""
    ) async throws -> CommandRun {
        let url = AgentHooks.commandURL(in: folder)
        return try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [url.path] + arguments
            process.environment = ["PATH": "/usr/bin:/bin"].merging(environment) { $1 }
            let stdin = Pipe()
            let stdout = Pipe()
            let stderr = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            process.standardError = stderr
            let start = Date.now
            try process.run()
            stdin.fileHandleForWriting.write(Data(input.utf8))
            try stdin.fileHandleForWriting.close()
            process.waitUntilExit()
            return CommandRun(
                status: process.terminationStatus,
                seconds: Date.now.timeIntervalSince(start),
                output: String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                error: String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            )
        }.value
    }

    @Test func `The command outside Workbench exits 1 at once`() async throws {
        let result = try await command(["open-tab"], environment: [:], input: "Fix it")
        #expect(result.status == 1)
        #expect(result.seconds < 1)
        #expect(result.error.contains("Not in a Workbench tab"))
    }

    @Test func `The command with no socket exits 1 within a few seconds`() async throws {
        let result = try await command(
            ["open-tab"],
            environment: [
                "WORKBENCH_TAB": UUID().uuidString,
                "WORKBENCH_SOCKET": folder.appendingPathComponent("gone.sock").path,
            ],
            input: "Fix it"
        )
        #expect(result.status == 1)
        #expect(result.seconds < 6)
    }

    @Test func `The command sends the text and reports ok`() async throws {
        let tab = UUID()
        let socket = folder.appendingPathComponent("hooks.sock").path
        let (requests, continuation) = AsyncStream<OpenTabRequest>.makeStream()
        let server = try HookServer.start(
            path: socket,
            onMessage: { _ in },
            onOpenTab: {
                continuation.yield($0)
                return nil
            }
        ).get()
        defer { server.stop() }
        let text = "Fix it\nwith 'quotes' and $(date)"

        let result = try await command(
            ["open-tab"],
            environment: ["WORKBENCH_TAB": tab.uuidString, "WORKBENCH_SOCKET": socket],
            input: text
        )
        #expect(result.status == 0)
        continuation.finish()
        var received: OpenTabRequest?
        for await request in requests {
            received = request
            break
        }
        #expect(received == OpenTabRequest(Data("\(tab.uuidString) open-tab\n\(text)".utf8)))
    }

    @Test func `The command reports Workbench's reason`() async throws {
        let socket = folder.appendingPathComponent("hooks.sock").path
        let server = try HookServer.start(
            path: socket,
            onMessage: { _ in },
            onOpenTab: { _ in "The tab is no longer open." }
        ).get()
        defer { server.stop() }

        let result = try await command(
            ["open-tab"],
            environment: ["WORKBENCH_TAB": UUID().uuidString, "WORKBENCH_SOCKET": socket],
            input: "Fix it"
        )
        #expect(result.status == 1)
        #expect(result.error.contains("The tab is no longer open."))
    }

    @Test func `The command needs open-tab`() async throws {
        #expect(try await command(["close-tab"], environment: [:]).status == 2)
    }

    @Test func `Install writes the command and the skill`() throws {
        let command = AgentHooks.commandURL(in: folder)
        let attributes = try FileManager.default.attributesOfItem(atPath: command.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o755)
        let skill = try String(contentsOf: folder.appendingPathComponent("skills/open-tab/SKILL.md"), encoding: .utf8)
        #expect(skill.hasPrefix("---\nname: open-tab\n"))
        // Claude Code puts the session's ID in place of the variable.
        #expect(skill.contains("${CLAUDE_SESSION_ID}"))
        // A fenced block: an indented closing HANDOFF would not end the heredoc.
        #expect(skill.contains("```sh\n\"$WORKBENCH_COMMAND\" open-tab <<'HANDOFF'\n<handoff text>\nHANDOFF\n```"))
        // Every tab, requested or offered, waits for a yes to the handoff text shown in full.
        #expect(!skill.contains("The request is the acceptance."))
        #expect(skill.contains("Show the handoff text in full, then ask \"Open this in a new tab?\""))
        #expect(skill.contains("Only a yes in the user's own message counts"))
        // The new session asks the open questions.
        #expect(skill.contains("Ask for the new name of the file."))
        // Separate work always gets a new tab and its own worktree, never a branch in this one.
        #expect(skill.contains("Never create a branch or a worktree for separate work in this session"))
        // A project that is not a git repository gets no worktree.
        #expect(!skill.contains("with a new worktree from the default branch, and"))
        let environment = AgentHooks.environment(tabID: UUID(), socketPath: "/s", folder: folder)
        #expect(environment.contains { $0.key == "WORKBENCH_COMMAND" && $0.value == command.path })
    }

    @Test func `A socket path too long for macOS is E1 with the system's text`() {
        let path = "/tmp/" + String(repeating: "x", count: 120)
        guard case .failure(let error) = HookServer.start(path: path, onMessage: { _ in }) else {
            Issue.record("expected a failure")
            return
        }
        #expect(error.detail == String(cString: strerror(ENAMETOOLONG)))
    }
}
