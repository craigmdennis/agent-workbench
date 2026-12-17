import XCTest

@testable import Workbench

final class FolderWatcherTests: XCTestCase {
    private var folder: URL!
    private var file: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "FolderWatcherTests-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("a.md")
        try Data("# A\n".utf8).write(to: file)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    /// A watcher that fulfils `expectation` when it reports `file`.
    private func watch(fulfilling expectation: XCTestExpectation) -> FolderWatcher {
        let target = FolderWatcher.canonical(file.path)
        return FolderWatcher(folder: folder) { paths in
            if paths.contains(target) { expectation.fulfill() }
        }
    }

    private func expectReport() -> XCTestExpectation {
        let expectation = expectation(description: "the watcher reports a.md")
        expectation.assertForOverFulfill = false
        return expectation
    }

    func testAWatcherReportsNothingInASubfolder() throws {
        let sub = folder.appendingPathComponent("build")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let quiet = expectation(description: "the watcher reports nothing")
        quiet.isInverted = true
        // The events for the folders this test makes can arrive late, so only the file counts.
        let target = FolderWatcher.canonical(sub.appendingPathComponent("out.md").path)
        let watcher = FolderWatcher(folder: folder) { paths in
            if paths.contains(target) { quiet.fulfill() }
        }
        try Data("x".utf8).write(to: sub.appendingPathComponent("out.md"))
        wait(for: [quiet], timeout: 1)
        watcher.stop()
    }

    func testAWatcherReportsAFileWrittenInPlace() throws {
        let reported = expectReport()
        let watcher = watch(fulfilling: reported)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("More.\n".utf8))
        try handle.close()
        wait(for: [reported], timeout: 5)
        watcher.stop()
    }

    func testAWatcherReportsAFileReplacedByRename() throws {
        let reported = expectReport()
        let watcher = watch(fulfilling: reported)
        let temporary = folder.appendingPathComponent("a.md.tmp")
        try Data("# B\n".utf8).write(to: temporary)
        _ = try FileManager.default.replaceItemAt(file, withItemAt: temporary)
        wait(for: [reported], timeout: 5)
        watcher.stop()
    }

    func testAWatcherReportsADeletedFile() throws {
        let reported = expectReport()
        let watcher = watch(fulfilling: reported)
        try FileManager.default.removeItem(at: file)
        wait(for: [reported], timeout: 5)
        watcher.stop()
    }

    func testAStoppedWatcherReportsNothing() throws {
        let reported = expectReport()
        reported.isInverted = true
        let watcher = watch(fulfilling: reported)
        watcher.stop()
        try Data("# C\n".utf8).write(to: file)
        wait(for: [reported], timeout: 1)
    }

    func testCanonicalPathResolvesTheFolderOfAMissingFile() {
        let missing = folder.appendingPathComponent("gone.md").path
        XCTAssertEqual(
            FolderWatcher.canonical(missing),
            folder.resolvingSymlinksInPath().appendingPathComponent("gone.md").path
        )
    }
}
