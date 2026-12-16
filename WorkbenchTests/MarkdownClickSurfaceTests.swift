import AppKit
import GhosttyKit
import XCTest

@testable import Workbench

/// Clicks in a real libghostty terminal whose program has the mouse, as Claude Code does.
@MainActor
final class MarkdownClickSurfaceTests: XCTestCase {
    private final class Delegate: GhosttyRuntimeDelegate {
        var folders: [String] = []
        var opened: [URL] = []

        func markdownClickFolders(tabID: UUID) -> [String] { folders }
        func ghosttyOpenMarkdown(tabID: UUID, file: URL) { opened.append(file) }
        func ghosttyChildExited(tabID: UUID) {}
        func ghosttyNewTab() {}
        func ghosttyCloseTab() {}
        func ghosttyGotoTab(_ selection: TabSelection) {}
        func terminalDidMoveToWindow() {}
        func ghosttyTerminalSignal(tabID: UUID, _ signal: TerminalSignal) {}
        func ghosttyWorkingDirectory(tabID: UUID, path: String) {}
    }

    private var folder: URL!
    private var delegate: Delegate!
    private var runtime: GhosttyRuntime!
    private var view: TerminalSurface!
    private var window: NSWindow!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkdownClickSurfaceTests-\(UUID().uuidString)").resolvingSymlinksInPath()
        let docs = folder.appendingPathComponent("docs")
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        try Data("# Title\n".utf8).write(to: docs.appendingPathComponent("rack-design.md"))
        // Mouse reports on, then a path on row 1 and a broken path on rows 3 and 4. `cat -v`
        // prints each mouse report the program receives.
        let script = folder.appendingPathComponent("screen.sh")
        try Data(
            #"""
            stty -icanon -echo
            printf '\033[2J\033[H\033[?1000h\033[?1002h\033[?1006h'
            printf '\r\n  See docs/rack-design.md for it.\r\n\r\n  See docs/rack-\r\n  design.md for it.\r\nREADY\r\n'
            printf '────────────────────\r\n> docs/rack-design.md\r\n────────────────────\033[8;3H'
            exec cat -v

            """#.utf8
        ).write(to: script)

        delegate = Delegate()
        delegate.folders = [folder.path]
        runtime = GhosttyRuntime()
        view = TerminalSurface(tabID: UUID(), delegate: delegate)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        view.ghosttySurface = runtime.newSurface(
            view: view,
            workingDirectory: folder.path,
            command: "/bin/sh \(script.path)"
        )
        XCTAssertNotNil(view.ghosttySurface)
        window.contentView = view
        view.setSize(view.bounds.size)
        try await waitForScreen("READY")
    }

    override func tearDown() async throws {
        if let surface = view.ghosttySurface { ghostty_surface_free(surface) }
        view.ghosttySurface = nil
        window.close()
        try FileManager.default.removeItem(at: folder)
    }

    private func screen() -> String {
        (0..<20).map { view.rowText($0) }.joined(separator: "\n")
    }

    private func waitForScreen(_ text: String) async throws {
        for _ in 0..<100 {
            runtime.appTick()
            if screen().contains(text) { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("\(text) is not on the screen:\n\(screen())")
    }

    private func send(_ type: NSEvent.EventType, column: Int, row: Int) throws {
        let cell = view.cellSize
        let point = NSPoint(
            x: (CGFloat(column) + 0.5) * cell.width + 2,
            y: view.bounds.height - (CGFloat(row) + 0.5) * cell.height - 2
        )
        let event = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type,
                location: view.convert(point, to: nil),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        )
        switch type {
        case .mouseMoved: view.mouseMoved(with: event)
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        default: view.mouseUp(with: event)
        }
    }

    private func click(column: Int, row: Int) throws {
        try send(.mouseMoved, column: column, row: row)
        try send(.leftMouseDown, column: column, row: row)
        try send(.leftMouseUp, column: column, row: row)
    }

    private var opened: [String] { delegate.opened.map(\.lastPathComponent) }

    func testAClickOnAMarkdownPathOpensItAndNeverReachesTheProgram() async throws {
        try click(column: 12, row: 1)
        XCTAssertEqual(opened, ["rack-design.md"])
        // The next click is on plain text, so its report is the first one the program prints.
        try click(column: 3, row: 1)
        try await waitForScreen("^[[<0;4;2m")
        XCTAssertFalse(screen().contains("^[[<0;13;2M"), screen())
    }

    func testAClickOnEitherRowOfABrokenPathOpensIt() throws {
        try click(column: 10, row: 3)
        try click(column: 4, row: 4)
        XCTAssertEqual(opened, ["rack-design.md", "rack-design.md"])
    }

    func testADragFromAMarkdownPathReachesTheProgram() async throws {
        try send(.mouseMoved, column: 12, row: 1)
        try send(.leftMouseDown, column: 12, row: 1)
        try send(.leftMouseDragged, column: 20, row: 1)
        try send(.leftMouseUp, column: 20, row: 1)
        try await waitForScreen("^[[<0;21;2m")
        XCTAssertTrue(screen().contains("^[[<0;13;2M"), screen())
        XCTAssertEqual(opened, [])
    }

    /// The cursor is in a prompt box on row 7.
    func testAClickInThePromptReachesTheProgram() async throws {
        try await waitForScreen("> docs/rack-design.md")
        try click(column: 12, row: 7)
        try await waitForScreen("^[[<0;13;8M")
        XCTAssertEqual(opened, [])
    }

    func testATabWithNoAgentKeepsItsClicks() async throws {
        delegate.folders = []
        try click(column: 12, row: 1)
        try await waitForScreen("^[[<0;13;2M")
        XCTAssertEqual(opened, [])
    }
}
