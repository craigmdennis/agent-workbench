import Testing
@testable import Workbench

struct CloseAlertBodyTests {

    @Test(arguments: [
        (FolderKind.worktree, TabAgent.claude, CloseAlertBody.worktreeClaude),
        (.worktree, .terminal, .worktreeShell),
        (.mainCheckout, .claude, .sharedClaude),
        (.folder, .claude, .sharedClaude),
        (.mainCheckout, .terminal, .mainCheckoutShell),
        (.folder, .terminal, .folderShell),
    ])
    func `C11 picks the body for the tab's folder and agent`(kind: FolderKind, agent: TabAgent, body: CloseAlertBody) {
        #expect(CloseAlertBody(kind: kind, agent: agent) == body)
    }

    @Test func `Each body is a different string`() {
        #expect(Set(CloseAlertBody.allCases.map(\.text)).count == CloseAlertBody.allCases.count)
    }

    @Test func `A Claude tab starts with its session ID, and resumes with it`() {
        #expect(WorkNaming.commandLine(command: "claude", prompt: "Fix it", sessionID: "abc") == "claude --session-id abc 'Fix it'\n")
        #expect(WorkNaming.commandLine(command: "claude", prompt: "", sessionID: "abc") == "claude --session-id abc\n")
        #expect(WorkNaming.resumeLine(sessionID: "abc") == "claude --resume abc\n")
    }

    @Test func `A resumed tab's name gets a number when another tab has it`() {
        #expect(WorkNaming.unique("steer", isTaken: { _ in false }) == "steer")
        #expect(WorkNaming.unique("steer", isTaken: { ["steer", "steer-2"].contains($0) }) == "steer-3")
    }
}

struct CloseRequestTests {

    @Test func `A tab running a process asks first; an idle or ended one closes; a launching one waits`() {
        #expect(CloseRequest(isLaunching: false, isRunning: true, processRuns: true) == .ask)
        #expect(CloseRequest(isLaunching: false, isRunning: true, processRuns: false) == .close)
        #expect(CloseRequest(isLaunching: false, isRunning: false, processRuns: true) == .close)
        #expect(CloseRequest(isLaunching: true, isRunning: false, processRuns: false) == .ignore)
    }
}
