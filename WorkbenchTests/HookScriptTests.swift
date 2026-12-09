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

    @Test func `A listening Workbench gets the message`() async throws {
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

    @Test func `A socket path too long for macOS is E1 with the system's text`() {
        let path = "/tmp/" + String(repeating: "x", count: 120)
        guard case .failure(let error) = HookServer.start(path: path, onMessage: { _ in }) else {
            Issue.record("expected a failure")
            return
        }
        #expect(error.detail == String(cString: strerror(ENAMETOOLONG)))
    }
}
