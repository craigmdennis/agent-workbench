import XCTest

@testable import Workbench

final class ShellEnvironmentTests: XCTestCase {

    func testHidesOnlyVariablesStartingWithClaude() {
        let env = [
            "CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli", "PATH": "/bin",
            "MY_CLAUDE": "x", "claude_lower": "y",
        ]
        XCTAssertEqual(
            ShellEnvironment.hiddenVariableNames(in: env),
            ["CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT"]
        )
    }

    func testNoClaudeVariablesHidesNothing() {
        XCTAssertEqual(ShellEnvironment.hiddenVariableNames(in: ["HOME": "/Users/x"]), [])
    }

    func testResourcesDirectoryFoundInApp() throws {
        let app = FileManager.default.temporaryDirectory
            .appendingPathComponent("FakeGhostty-\(UUID().uuidString).app", isDirectory: true)
        let resources = app.appendingPathComponent("Contents/Resources/ghostty", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app) }
        XCTAssertEqual(ShellEnvironment.resourcesDirectory(inApp: app), resources.path)
    }

    func testResourcesDirectoryNilWhenMissing() {
        XCTAssertNil(ShellEnvironment.resourcesDirectory(inApp: nil))
        XCTAssertNil(ShellEnvironment.resourcesDirectory(inApp: URL(fileURLWithPath: "/nonexistent/Ghostty.app")))
    }

    func testInstalledApplicationLocations() throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("FakeHome-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("Applications"),
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: home) }
        func trusted(_ path: String) -> Bool {
            ShellEnvironment.isInstalledApplication(URL(fileURLWithPath: path), home: home)
        }
        XCTAssertTrue(trusted("/Applications/Ghostty.app"))
        XCTAssertTrue(trusted(home.path + "/Applications/Ghostty.app"))
        XCTAssertFalse(trusted(home.path + "/Downloads/Ghostty.app"))
        XCTAssertFalse(trusted("/Volumes/Disk/Ghostty.app"))
        XCTAssertFalse(trusted("/Applications/Sub/Ghostty.app"))
        XCTAssertFalse(trusted("/Applications/../tmp/Ghostty.app"))
    }

    func testKeyEventTextDropsControlCharacters() {
        XCTAssertNil(InputSupport.keyEventText("\u{7F}"))
        XCTAssertNil(InputSupport.keyEventText("\r"))
        XCTAssertNil(InputSupport.keyEventText(""))
        XCTAssertNil(InputSupport.keyEventText(nil))
        XCTAssertEqual(InputSupport.keyEventText("a"), "a")
    }
}
