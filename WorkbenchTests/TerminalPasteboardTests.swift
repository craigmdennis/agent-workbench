import AppKit
import XCTest

@testable import Workbench

final class TerminalPasteboardTests: XCTestCase {
    private var pasteboard: NSPasteboard!

    override func setUp() {
        pasteboard = NSPasteboard(name: .init("WorkbenchTests-\(UUID().uuidString)"))
    }

    override func tearDown() {
        pasteboard.releaseGlobally()
    }

    func testEscapesShellCharactersInPaths() {
        XCTAssertEqual(TerminalPasteboard.escape("/tmp/My Shot (1).png"), "/tmp/My\\ Shot\\ \\(1\\).png")
        XCTAssertEqual(TerminalPasteboard.escape("/tmp/plain.png"), "/tmp/plain.png")
    }

    /// A file copied in Finder pastes its escaped full path, as in Ghostty, and is also a URI list.
    func testCopiedFilePastesItsPath() {
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(fileURLWithPath: "/tmp/a b.png") as NSURL])
        XCTAssertEqual(pasteboard.terminalString(), "/tmp/a\\ b.png")
        XCTAssertNil(pasteboard.imageOnlyPNG)
        XCTAssertEqual(pasteboard.terminalMimes().prefix(2), ["text/plain", "text/uri-list"])
        XCTAssertEqual(
            pasteboard.terminalData(forMime: "text/uri-list").flatMap { String(data: $0, encoding: .utf8) },
            "file:///tmp/a%20b.png\r\n"
        )
    }

    func testTextPastesAsText() {
        pasteboard.clearContents()
        pasteboard.setString("hello", forType: .string)
        XCTAssertEqual(pasteboard.terminalData(forMime: "text/plain"), Data("hello".utf8))
        XCTAssertNil(pasteboard.imageOnlyPNG)
    }

    /// A screenshot on the clipboard becomes a PNG file whose path is pasted.
    func testImageOnlyPastesAsAPNGPath() throws {
        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 4, height: 4).fill()
        image.unlockFocus()
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
        XCTAssertNil(pasteboard.terminalString())
        XCTAssertTrue(pasteboard.terminalMimes().contains("image/tiff"))
        let png = try XCTUnwrap(pasteboard.imageOnlyPNG)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PasteTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = try XCTUnwrap(TerminalPasteboard.imageFilePath(png: png, in: folder))
        XCTAssertTrue(path.hasSuffix(".png"))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)).prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
    }

    /// A file dropped from Finder types its path; an image dragged from a
    /// browser, with its address as text, types the path of a PNG (issue: image drop).
    func testDropTypesFilePathsThenImagesThenText() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DropTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }

        pasteboard.clearContents()
        pasteboard.writeObjects([URL(fileURLWithPath: "/tmp/a b.png") as NSURL])
        XCTAssertEqual(pasteboard.terminalDropText(folder: folder), "/tmp/a\\ b.png")

        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 4, height: 4).fill()
        image.unlockFocus()
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
        pasteboard.addTypes([.string], owner: nil)
        pasteboard.setString("https://example.com/a.png", forType: .string)
        let path = try XCTUnwrap(pasteboard.terminalDropText(folder: folder))
        XCTAssertTrue(path.hasPrefix(folder.path) && path.hasSuffix(".png"), path)

        pasteboard.clearContents()
        pasteboard.setString("hello", forType: .string)
        XCTAssertEqual(pasteboard.terminalDropText(folder: folder), "hello")

        // A newline or another control character could run a command in a shell.
        for text in ["ls\nrm -rf ~", "ls\r", "a\u{1B}[201~b"] {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            XCTAssertNil(pasteboard.terminalDropText(folder: folder), text)
        }
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(fileURLWithPath: "/tmp/a\nb.png") as NSURL])
        XCTAssertNil(pasteboard.terminalDropText(folder: folder))
    }
}
