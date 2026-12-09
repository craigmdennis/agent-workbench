import XCTest

@testable import Workbench

final class LauncherTests: XCTestCase {

    /// A store saved before custom agents has no `launchers` key: Claude, then Terminal.
    func testOldStoreGetsDefaultLaunchers() throws {
        let store = try JSONDecoder().decode(ProjectStore.self, from: Data(#"{"projects":[]}"#.utf8))
        XCTAssertEqual(store.launchers, [.claude, .terminal])
    }

    /// A launcher this build does not know, from a later build or a hand edit,
    /// is dropped: the store and its projects still load, and Terminal stays.
    func testUnknownLauncherIsDropped() throws {
        let json =
            #"{"projects":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","folderPath":"/tmp/p"}],"launchers":[{"later":{}},{"custom":{"_0":"pi"}}]}"#
        let store = try JSONDecoder().decode(ProjectStore.self, from: Data(json.utf8))
        XCTAssertEqual(store.projects.count, 1)
        XCTAssertEqual(store.launchers, [.custom("pi"), .terminal])
    }

    /// Commit 1ec1c94: a repository with no commit gets no worktree, so no tooltip promises one.
    @MainActor func testTooltipWithoutACommitNamesTheMainCheckout() {
        XCTAssertEqual(
            NewWorkTabView.tooltip(for: .claude, isGit: true, canCreateWorktree: false, createWorktree: true),
            L10n.tipClaudeMain
        )
        XCTAssertEqual(
            NewWorkTabView.tooltip(for: .terminal, isGit: true, canCreateWorktree: true, createWorktree: true),
            L10n.tipTerminalWorktree
        )
        XCTAssertEqual(
            NewWorkTabView.tooltip(for: .custom("pi"), isGit: false, canCreateWorktree: false, createWorktree: true),
            L10n.tipAgentFolder("Pi") + "\npi"
        )
    }

    func testLaunchersRoundTrip() throws {
        var store = ProjectStore()
        store.launchers = [.terminal, .custom(#"pi "$WORKBENCH_PROMPT""#)]
        let decoded = try JSONDecoder().decode(ProjectStore.self, from: JSONEncoder().encode(store))
        XCTAssertEqual(decoded, store)
    }

    /// The command the shell must find: past `NAME=value` words, and only plain characters.
    func testCommandName() {
        XCTAssertEqual(Launcher.commandName(in: #"opencode --prompt "$WORKBENCH_PROMPT""#), "opencode")
        XCTAssertEqual(Launcher.commandName(in: "FOO=1 BAR=2 pi"), "pi")
        XCTAssertEqual(Launcher.commandName(in: "~/bin/pi x"), "~/bin/pi")
        XCTAssertNil(Launcher.commandName(in: "$(rm -rf ~)"))
        XCTAssertNil(Launcher.commandName(in: "`x`"))
        XCTAssertNil(Launcher.commandName(in: "a;b"))
        XCTAssertNil(Launcher.commandName(in: ""))
        XCTAssertNil(Launcher.commandName(in: "FOO=1"))
    }

    func testBrandAndDisplayName() {
        XCTAssertEqual(Launcher.custom("opencode --prompt x").displayName, "OpenCode")
        XCTAssertEqual(Launcher.custom("aider").displayName, "aider")
        XCTAssertNil(AgentBrand.forCommand("crush"))
    }

    /// Terminal always stays, so Return always starts something.
    func testAddRemoveMove() {
        var store = ProjectStore()
        XCTAssertTrue(store.addLauncher(.custom("pi")))
        XCTAssertFalse(store.addLauncher(.custom("pi")))
        store.removeLauncher(.terminal)
        XCTAssertTrue(store.launchers.contains(.terminal))
        store.removeLauncher(.claude)
        XCTAssertEqual(store.launchers.first, .terminal)
        store.moveLauncher(.terminal, to: 99)
        XCTAssertEqual(store.launchers, [.custom("pi"), .terminal])
    }

    /// The Add modal lists Claude, then the known agents in table order, that the shell
    /// finds and that have no launch button yet, whatever flags that button's command uses.
    func testSuggestionsListInstalledAgentsWithoutAButton() {
        let codex = AgentBrand.forCommand("codex")!.line!
        let opencode = AgentBrand.forCommand("opencode")!.line!
        let current: [Launcher] = [.terminal, .custom(#"pi --model x "$WORKBENCH_PROMPT""#)]
        XCTAssertEqual(
            AgentBrand.suggestions(installed: ["opencode", "pi", "codex", "claude", "ls"], current: current),
            [.claude, .custom(codex), .custom(opencode)]
        )
        XCTAssertEqual(AgentBrand.suggestions(installed: ["claude"], current: Launcher.defaults), [])
    }

    /// Every known agent's command passes the prompt and names its own command.
    func testKnownAgentLinesPassThePrompt() {
        for brand in AgentBrand.all {
            guard let line = brand.line else { continue }
            XCTAssertTrue(line.contains(#""$WORKBENCH_PROMPT""#), line)
            XCTAssertEqual(Launcher.commandName(in: line), brand.command)
        }
        // An agent with no line is never offered.
        XCTAssertEqual(AgentBrand.suggestions(installed: ["amp"], current: []), [])
    }

    /// One login-shell call reports which of the names it finds.
    func testInstalledAsksTheShell() {
        XCTAssertEqual(AgentCommand.installed(["sh", "no-such-command-workbench"], shell: "/bin/sh"), ["sh"])
    }
}
