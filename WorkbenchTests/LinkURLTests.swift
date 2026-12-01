import XCTest
@testable import Workbench

final class LinkURLTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("LinkURLTests-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, executable: Bool = false) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("echo hi\n".utf8).write(to: url)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
        return url
    }

    /// The action's kind and path, so a folder's trailing slash does not matter.
    private func action(_ text: String) -> String {
        switch GhosttyRuntime.linkAction(text) {
        case .open(let url): return "open " + url.path
        case .reveal(let url): return "reveal " + url.path
        case .ignore: return "ignore"
        }
    }

    func testKeepsALinkWithAScheme() {
        XCTAssertEqual(GhosttyRuntime.linkURL("https://example.com/a?b=c").absoluteString, "https://example.com/a?b=c")
        XCTAssertEqual(GhosttyRuntime.linkURL("mailto:someone@example.com").scheme, "mailto")
    }

    func testOpensALinkWithNoSchemeAsAFile() {
        XCTAssertEqual(GhosttyRuntime.linkURL("/tmp/a/../b.txt"), URL(fileURLWithPath: "/tmp/b.txt"))
        XCTAssertEqual(GhosttyRuntime.linkURL("~/notes.md").path, NSHomeDirectory() + "/notes.md")
    }

    func testOpensWebAndMailLinks() {
        for text in ["https://example.com", "HTTP://example.com", "mailto:someone@example.com"] {
            XCTAssertEqual(GhosttyRuntime.linkAction(text), .open(URL(string: text)!), text)
        }
    }

    func testIgnoresOtherSchemes() {
        for text in ["ssh://host", "x-apple.systempreferences:com.apple.preference.security", "javascript:alert(1)", "vscode://file/x"] {
            XCTAssertEqual(GhosttyRuntime.linkAction(text), .ignore, text)
        }
    }

    func testOpensAnOrdinaryFileOrFolder() throws {
        let notes = try file("notes.md")
        XCTAssertEqual(action(notes.path), "open " + notes.path)
        XCTAssertEqual(action(notes.absoluteString), "open " + notes.path)
        XCTAssertEqual(action(folder.path), "open " + folder.path)
    }

    func testRevealsWhatWouldRunCode() throws {
        let app = folder.appendingPathComponent("Thing.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let script = try file("run", executable: true)
        let command = try file("go.command")
        let link = folder.appendingPathComponent("docs.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)

        for url in [app, script, command] {
            XCTAssertEqual(action(url.absoluteString), "reveal " + url.path)
        }
        XCTAssertEqual(action(link.path), "reveal " + app.path)
    }
}
