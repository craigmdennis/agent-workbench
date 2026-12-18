import XCTest

@testable import Workbench

final class MarkdownClickTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkdownClickTests-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("docs"),
            withIntermediateDirectories: true
        )
        for name in ["README.md", "docs/rack-design.md", "docs/README.md", "docs/notes.txt"] {
            try Data("# Title\n".utf8).write(to: folder.appendingPathComponent(name))
        }
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    /// The clicked file's path inside `folder`.
    private func clicked(_ word: String, above: [String] = [], below: [String] = []) -> String? {
        MarkdownClick.file(word: word, above: above, below: below, folders: [folder.path])
            .map { String($0.path.dropFirst(folder.path.count + 1)) }
    }

    func testFindsARelativeAndAnAbsolutePath() {
        XCTAssertEqual(clicked("docs/rack-design.md"), "docs/rack-design.md")
        XCTAssertEqual(clicked(folder.path + "/README.md"), "README.md")
    }

    func testIgnoresTheMarksAroundAPath() {
        XCTAssertEqual(clicked("docs/rack-design.md."), "docs/rack-design.md")
        XCTAssertEqual(clicked("@docs/rack-design.md"), "docs/rack-design.md")
    }

    func testFindsAFileThatOpensInItsApp() throws {
        try Data("<p>Hi</p>\n".utf8).write(to: folder.appendingPathComponent("docs/index.html"))
        XCTAssertEqual(clicked("docs/notes.txt"), "docs/notes.txt")
        XCTAssertEqual(clicked(folder.path + "/docs/index.html"), "docs/index.html")
    }

    func testFindsAFolderAndAFileWithNoExtension() throws {
        for name in ["Dockerfile", ".gitignore", "docs/run.sh"] {
            try Data("x\n".utf8).write(to: folder.appendingPathComponent(name))
        }
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent(".claude"),
            withIntermediateDirectories: true
        )
        XCTAssertEqual(clicked("docs/"), "docs")
        XCTAssertEqual(clicked(".claude/"), ".claude")
        XCTAssertEqual(clicked("Dockerfile"), "Dockerfile")
        XCTAssertEqual(clicked(".gitignore"), ".gitignore")
        XCTAssertEqual(clicked("docs/run.sh"), "docs/run.sh")
        XCTAssertEqual(clicked(folder.path + ":"), "")
    }

    func testIgnoresTextThatIsNoFile() throws {
        XCTAssertNil(clicked("docs/missing.md"))
        XCTAssertNil(clicked("docs"))
        XCTAssertNil(clicked("docs."))
        XCTAssertNil(clicked("  "))
        XCTAssertNil(clicked("//example.com/README.md"))
    }

    func testJoinsAPathBrokenAcrossRows() {
        XCTAssertEqual(clicked("docs/rack-", below: ["  design.md for it."]), "docs/rack-design.md")
        XCTAssertEqual(clicked("design.md", above: ["  See docs/rack-"]), "docs/rack-design.md")
        XCTAssertEqual(clicked("rack-", above: ["  See docs/"], below: ["  design.md"]), "docs/rack-design.md")
    }

    private let rule = String(repeating: "─", count: 40)

    /// The rows of `rows` that belong to the prompt when the cursor is on `cursor`.
    private func inputRows(_ rows: [String], cursor: Int) -> [Int] {
        rows.indices.filter { MarkdownClick.isInput(row: $0, cursorRow: cursor, rows: rows) }
    }

    func testThePromptBoxIsInput() {
        let rows = ["  See docs/a.md", "", rule, "❯ See docs/a.md", "  second line", rule, "  auto mode on"]
        XCTAssertEqual(inputRows(rows, cursor: 4), [2, 3, 4, 5, 6])
    }

    /// A long prompt scrolls inside its box, and the line above it has a label.
    func testAScrolledPromptBoxIsInput() {
        let rows = ["  See docs/a.md", "─── ↑ 12 more " + rule, "  docs/a.md", "  line 11", rule]
        XCTAssertEqual(inputRows(rows, cursor: 3), [1, 2, 3, 4])
    }

    /// The files an `@` suggests sit directly above the box.
    func testFileSuggestionsAreInput() {
        let rows = ["  + docs/a.md", "", "    + docs/", "    + docs/a.md", rule, "❯ @docs", rule]
        XCTAssertEqual(inputRows(rows, cursor: 5), [2, 3, 4, 5, 6])
    }

    func testOnlyTheCursorsRowIsInputWithNoPromptBox() {
        XCTAssertEqual(inputRows(["docs/a.md", "> docs/a.md", "docs/a.md"], cursor: 1), [1])
    }

    /// The end of a broken path can name another file by itself.
    func testPrefersTheWholePath() {
        XCTAssertEqual(clicked("README.md", above: ["  See docs/"]), "docs/README.md")
        XCTAssertEqual(clicked("README.md", above: ["  See the file"]), "README.md")
    }
}
