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
        case .preview(let url): return "preview " + url.path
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
        for text in [
            "ssh://host", "x-apple.systempreferences:com.apple.preference.security", "javascript:alert(1)",
            "vscode://file/x",
        ] {
            XCTAssertEqual(GhosttyRuntime.linkAction(text), .ignore, text)
        }
    }

    func testOpensAFolderOrATextImagePDFOrMediaFile() throws {
        for name in [
            "a.txt", "data.json", "main.swift", "pic.png", "doc.pdf", "clip.mov", "a.c", "b.toml", "page.html",
        ] {
            let url = try file(name)
            XCTAssertEqual(action(url.path), "open " + url.path, name)
        }
        let notes = try file("notes.txt")
        XCTAssertEqual(action(notes.absoluteString), "open " + notes.path)
        XCTAssertEqual(action(folder.path), "open " + folder.path)
    }

    func testAHeadingLinkInADocumentDoesNothing() {
        let folder = URL(fileURLWithPath: "/tmp/notes/", isDirectory: true)
        let document = "/tmp/notes/plan.md"
        let heading = URL(string: "#usage", relativeTo: folder)!.absoluteURL
        XCTAssertEqual(AppModel.documentLinkAction(heading, document: document), .ignore)
        let sameFile = URL(string: "plan.md#usage", relativeTo: folder)!.absoluteURL
        XCTAssertEqual(AppModel.documentLinkAction(sameFile, document: document), .ignore)
        // A link to the folder itself, with no heading, follows the terminal's rules.
        XCTAssertEqual(
            AppModel.documentLinkAction(folder, document: document),
            GhosttyRuntime.linkAction(folder.absoluteString)
        )
    }

    func testMarkdownExtensionsAreShared() {
        XCTAssertEqual(GhosttyRuntime.markdownExtensions, ["md", "markdown", "mdown", "mkd", "mkdn"])
    }

    func testPreviewsAMarkdownFile() throws {
        for name in ["notes.md", "README.MD", "a.markdown"] {
            let url = try file(name)
            XCTAssertEqual(action(url.path), "preview " + url.path, name)
        }
        let script = try file("run.md", executable: true)
        XCTAssertEqual(action(script.path), "reveal " + script.path)
    }

    func testRevealsEveryOtherFile() throws {
        let app = folder.appendingPathComponent("Thing.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let link = folder.appendingPathComponent("docs.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        let names = [
            "run", "plain-no-extension", "go.command", "go.tool", "a.sh", "a.py", "a.js", "s.scpt",
            "w.webloc", "i.inetloc", "f.fileloc", "u.url", "x.terminal", "p.mobileconfig", "j.jnlp",
            "d.dmg", "s.shortcut", "p.pkg", "a.jar",
            "feed.xml", "icon.svg", "card.vcf", "event.ics", "host.rdp", "vpn.ovpn", "list.m3u", "Run.COMMAND",
        ]
        var urls = [app]
        for name in names { urls.append(try file(name, executable: name == "run")) }

        for url in urls {
            XCTAssertEqual(action(url.absoluteString), "reveal " + url.path, url.lastPathComponent)
        }
        XCTAssertEqual(action(link.path), "reveal " + app.path)
    }

    func testAsksUnlessAWebLinkIsInTheVisibleText() {
        let web = GhosttyRuntime.LinkAction.open(URL(string: "https://example.com")!)
        XCTAssertFalse(GhosttyRuntime.linkNeedsConfirmation(web, osc8: false))
        XCTAssertTrue(GhosttyRuntime.linkNeedsConfirmation(web, osc8: true))
        XCTAssertTrue(GhosttyRuntime.linkNeedsConfirmation(.open(URL(string: "mailto:a@example.com")!), osc8: false))
        XCTAssertTrue(GhosttyRuntime.linkNeedsConfirmation(.open(URL(fileURLWithPath: "/tmp/a.txt")), osc8: false))
        XCTAssertTrue(
            GhosttyRuntime.linkNeedsConfirmation(.reveal(URL(fileURLWithPath: "/Applications/Safari.app")), osc8: false)
        )
        XCTAssertFalse(GhosttyRuntime.linkNeedsConfirmation(.ignore, osc8: true))
        // Only when no tab can show the preview, and the file opens in its app.
        XCTAssertTrue(GhosttyRuntime.linkNeedsConfirmation(.preview(URL(fileURLWithPath: "/tmp/a.md")), osc8: false))
    }
}
