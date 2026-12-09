import XCTest

@testable import Workbench

final class ProjectValidationTests: XCTestCase {

    // S7 — the same folder picked again.
    func testDuplicateFolderDetection() {
        var store = ProjectStore()
        store.addProject(folderPath: "/tmp/alpha")

        XCTAssertNotNil(store.project(withFolder: "/tmp/alpha"))
        XCTAssertNil(store.project(withFolder: "/tmp/other"))
    }

    // S8 — two folders with the same name.
    func testMatchingNameDetection() {
        var store = ProjectStore()
        let first = store.addProject(folderPath: "/tmp/Work/app")
        let second = store.addProject(folderPath: "/tmp/Other/app")

        XCTAssertEqual(first.name, "app")
        XCTAssertEqual(second.name, "app")
        XCTAssertTrue(store.sharesName(with: first))
        XCTAssertTrue(store.sharesName(with: second))

        let unique = store.addProject(folderPath: "/tmp/Work/unique")
        XCTAssertFalse(store.sharesName(with: unique))
    }

    // S11 — a folder missing from disk.
    func testMissingFolderDetection() {
        var store = ProjectStore()
        let existing = store.addProject(folderPath: NSTemporaryDirectory())
        XCTAssertFalse(store.folderIsMissing(existing))

        let missing = store.addProject(folderPath: "/nonexistent/workbench-test-\(UUID().uuidString)")
        XCTAssertTrue(store.folderIsMissing(missing))
    }
}
