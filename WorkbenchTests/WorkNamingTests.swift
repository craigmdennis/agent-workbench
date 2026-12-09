import XCTest

@testable import Workbench

final class WorkNamingTests: XCTestCase {

    func testSlugFromFirstWords() {
        XCTAssertEqual(WorkNaming.slug(from: "Add steer button"), "add-steer-button")
        XCTAssertEqual(WorkNaming.slug(from: "  Fix the Sidebar's width, please!  "), "fix-the-sidebar-s-width")
    }

    func testSlugKeepsFirstFiveWordsAndCapsLength() {
        XCTAssertEqual(WorkNaming.slug(from: "one two three four five six seven"), "one-two-three-four-five")
        let long = WorkNaming.slug(from: "internationalization-considerations extraordinarily-long-words everywhere")!
        XCTAssertLessThanOrEqual(long.count, 40)
        XCTAssertFalse(long.hasSuffix("-"))
    }

    func testSlugFoldsDiacriticsAndRejectsEmpty() {
        XCTAssertEqual(WorkNaming.slug(from: "Café résumé"), "cafe-resume")
        XCTAssertNil(WorkNaming.slug(from: "   "))
        XCTAssertNil(WorkNaming.slug(from: "!!! ???"))
        XCTAssertNil(WorkNaming.slug(from: "日本語"))
    }

    func testNameWithPromptGetsNumberWhenTaken() {
        let name = WorkNaming.name(prompt: "Add steer button", agent: .claude) {
            ["add-steer-button", "add-steer-button-2"].contains($0)
        }
        XCTAssertEqual(name, "add-steer-button-3")
        XCTAssertEqual(WorkNaming.name(prompt: "Add steer button", agent: .claude) { _ in false }, "add-steer-button")
    }

    func testNameWithoutPromptUsesAgentAndNumber() {
        XCTAssertEqual(WorkNaming.name(prompt: "", agent: .claude) { _ in false }, "claude-1")
        XCTAssertEqual(WorkNaming.name(prompt: "", agent: .terminal) { $0 == "terminal-1" }, "terminal-2")
        XCTAssertEqual(
            WorkNaming.name(prompt: "?!", agent: .claude) { ["claude-1", "claude-2"].contains($0) },
            "claude-3"
        )
    }

    func testWorktreePathIsInRepositoryWorktreeFolder() {
        XCTAssertEqual(
            WorkNaming.worktreePath(repositoryRoot: "/Users/a/Projects/agent-workbench", name: "add-steer-button"),
            "/Users/a/Projects/agent-workbench/.worktree/add-steer-button"
        )
        XCTAssertEqual(
            WorkNaming.worktreePath(repositoryRoot: "/Users/a/Projects/app/", name: "x"),
            "/Users/a/Projects/app/.worktree/x"
        )
    }

    func testLegacyWorktreeFolderIsSiblingFolder() {
        XCTAssertEqual(
            WorkNaming.legacyWorktreeFolder(repositoryRoot: "/Users/a/Projects/agent-workbench"),
            "/Users/a/Projects/agent-workbench-worktrees"
        )
        XCTAssertEqual(
            WorkNaming.legacyWorktreeFolder(repositoryRoot: "/Users/a/Projects/app/"),
            "/Users/a/Projects/app-worktrees"
        )
    }

    func testCommandLine() {
        XCTAssertEqual(
            WorkNaming.commandLine(command: "claude", prompt: "  Add it's done ", shell: "/bin/zsh"),
            "WORKBENCH_PROMPT= claude --permission-mode auto \"$WORKBENCH_PROMPT\"; unset WORKBENCH_PROMPT\n"
        )
        XCTAssertEqual(
            WorkNaming.commandLine(command: "claude", prompt: "  \n ", shell: "/bin/zsh"),
            "claude --permission-mode auto\n"
        )
    }

    /// fish assigns `WORKBENCH_PROMPT=` before it expands the line, so it gets its own line.
    func testCommandLineInFish() {
        XCTAssertEqual(
            WorkNaming.commandLine(command: "claude", prompt: "Add it", shell: "/opt/homebrew/bin/fish"),
            "begin; set -l workbench_prompt $WORKBENCH_PROMPT; set -e WORKBENCH_PROMPT; "
                + "claude --permission-mode auto \"$workbench_prompt\"; end\n"
        )
        XCTAssertEqual(
            WorkNaming.commandLine(command: "claude", prompt: " ", shell: "/opt/homebrew/bin/fish"),
            "claude --permission-mode auto\n"
        )
    }

    /// The terminal keeps at most 1,024 bytes of a line typed before the shell
    /// is ready, so the prompt goes through the environment, whatever its length.
    func testLongPromptReachesARealShellWhole() throws {
        let prompt = String(repeating: "it's \"$HOME\" `date` ; rm -rf / & done\n", count: 150)
        let line = WorkNaming.commandLine(command: "printf %s", prompt: prompt, shell: "/bin/sh")
        XCTAssertLessThan(line.utf8.count, 200)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", line.replacingOccurrences(of: " --permission-mode auto", with: "")]
        process.environment = [WorkNaming.promptVariable: prompt]
        let out = Pipe()
        process.standardOutput = out
        try process.run()
        let output = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(String(decoding: output, as: UTF8.self), prompt)
    }

    /// A custom agent's line: the prompt moves to a shell-only variable, and
    /// `WORKBENCH_PROMPT` is gone before any command of the line runs.
    func testCustomLine() {
        XCTAssertEqual(
            WorkNaming.customLine(command: #"opencode --prompt "$WORKBENCH_PROMPT""#, shell: "/bin/zsh"),
            #"workbench_prompt=$WORKBENCH_PROMPT; unset WORKBENCH_PROMPT; opencode --prompt "$workbench_prompt"; unset workbench_prompt"#
                + "\n"
        )
        XCTAssertEqual(
            WorkNaming.customLine(command: #"pi "${WORKBENCH_PROMPT}""#, shell: "/opt/homebrew/bin/fish"),
            #"begin; set -l workbench_prompt $WORKBENCH_PROMPT; set -e WORKBENCH_PROMPT; pi "${workbench_prompt}"; end"#
                + "\n"
        )
    }

    /// A compound line gets the whole prompt, and no command of it has the variable in its environment.
    func testCustomLineRunsInARealShell() throws {
        let command = #"cd / && printf '%s|%s' "$WORKBENCH_PROMPT" "$(printenv WORKBENCH_PROMPT)""#
        func run(prompt: String) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", WorkNaming.customLine(command: command, shell: "/bin/sh")]
            process.environment = [WorkNaming.promptVariable: prompt, "PATH": "/usr/bin:/bin"]
            let out = Pipe()
            process.standardOutput = out
            try process.run()
            let output = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: output, as: UTF8.self)
        }
        XCTAssertEqual(try run(prompt: #"it's "$HOME" ; done"#), #"it's "$HOME" ; done|"#)
        XCTAssertEqual(try run(prompt: ""), "|")
    }

    /// Issue 11: the tab title has no dashes; the worktree name keeps them.
    func testTitleHasNoDashes() {
        XCTAssertEqual(WorkNaming.title(for: "image-paste-fix-2"), "Image paste fix 2")
        XCTAssertEqual(WorkNaming.title(for: "claude-1"), "Claude 1")
    }

    /// Claude's reply becomes up to three words, whatever punctuation it adds.
    func testIntentNameTakesTheReplysWords() {
        XCTAssertEqual(IntentName.words(from: "Image-paste-fix\n"), "Image paste fix")
        XCTAssertEqual(IntentName.words(from: "noise from a profile\n\"fix tab drag order now\""), "Fix tab drag")
        XCTAssertNil(IntentName.words(from: "  \n--\n"))
        XCTAssertEqual(WorkNaming.slug(from: "Image paste fix"), "image-paste-fix")
    }
}
