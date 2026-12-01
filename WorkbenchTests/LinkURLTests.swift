import XCTest
@testable import Workbench

final class LinkURLTests: XCTestCase {
    func testKeepsALinkWithAScheme() {
        XCTAssertEqual(GhosttyRuntime.linkURL("https://example.com/a?b=c").absoluteString, "https://example.com/a?b=c")
        XCTAssertEqual(GhosttyRuntime.linkURL("mailto:someone@example.com").scheme, "mailto")
    }

    func testOpensALinkWithNoSchemeAsAFile() {
        XCTAssertEqual(GhosttyRuntime.linkURL("/tmp/a/../b.txt"), URL(fileURLWithPath: "/tmp/b.txt"))
        XCTAssertEqual(GhosttyRuntime.linkURL("~/notes.md").path, NSHomeDirectory() + "/notes.md")
    }
}
