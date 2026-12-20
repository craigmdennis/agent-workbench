import AppKit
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
        #expect(
            WorkNaming.commandLine(command: "claude", prompt: "Fix it", sessionID: "abc", shell: "/bin/zsh")
                == "WORKBENCH_PROMPT= claude --permission-mode auto --session-id abc \"$WORKBENCH_PROMPT\"; unset WORKBENCH_PROMPT\n"
        )
        #expect(
            WorkNaming.commandLine(command: "claude", prompt: "", sessionID: "abc", shell: "/bin/zsh")
                == "claude --permission-mode auto --session-id abc\n"
        )
        #expect(WorkNaming.resumeLine(sessionID: "abc") == "claude --permission-mode auto --resume abc\n")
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

    @Test func `An agent waiting for the user closes without asking; a busy one asks`() {
        #expect(CloseRequest(isLaunching: false, isRunning: true, processRuns: true, agentIdle: true) == .close)
        #expect(CloseRequest(isLaunching: false, isRunning: true, processRuns: true, agentIdle: false) == .ask)
    }
}

struct TerminalEditTests {

    @Test func `The terminal answers Copy, Paste, Paste and Match Style and Select All with Ghostty's actions`() {
        #expect(TerminalEdit(#selector(NSText.copy(_:)))?.ghosttyAction == "copy_to_clipboard")
        #expect(TerminalEdit(#selector(NSText.paste(_:)))?.ghosttyAction == "paste_from_clipboard")
        #expect(TerminalEdit(#selector(NSTextView.pasteAsPlainText(_:)))?.ghosttyAction == "paste_from_clipboard")
        #expect(TerminalEdit(#selector(NSText.selectAll(_:)))?.ghosttyAction == "select_all")
        // Cut, Delete and the rest stay with text fields.
        #expect(TerminalEdit(#selector(NSText.cut(_:))) == nil)
        #expect(TerminalEdit(#selector(NSText.delete(_:))) == nil)
    }

    @Test func `Copy needs a selection; the others are always enabled`() {
        #expect(!TerminalEdit.copy.isEnabled(hasSelection: false))
        #expect(TerminalEdit.copy.isEnabled(hasSelection: true))
        #expect(TerminalEdit.allCases.filter { $0 != .copy }.allSatisfy { $0.isEnabled(hasSelection: false) })
    }
}
