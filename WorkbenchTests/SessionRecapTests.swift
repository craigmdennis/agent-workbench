import Foundation
import Testing

@testable import Workbench

/// Claude's latest recap is a session's summary, unless a prompt came after it.
final class SessionRecapTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkbenchSessionRecap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func line(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self) + "\n"
    }

    private func prompt(_ text: String) -> String {
        line(["type": "user", "message": ["role": "user", "content": text]])
    }

    private func recap(_ text: String) -> String {
        line(["type": "system", "subtype": "away_summary", "content": text + " (turn off recaps in /config)"])
    }

    private let toolResult: String = {
        let object: [String: Any] = [
            "type": "user", "message": ["role": "user", "content": [["type": "tool_result", "content": "ok"]]],
        ]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self) + "\n"
    }()

    private func recap(of text: String) throws -> String? {
        let file = root.appendingPathComponent("\(UUID().uuidString).jsonl")
        try text.write(to: file, atomically: true, encoding: .utf8)
        return ClaudeSessions.latestRecap(in: file)
    }

    @Test func `The latest recap is the summary, without Claude's note on turning recaps off`() throws {
        let found = try recap(
            of: prompt("Fix it") + recap("Old.") + prompt("More") + recap("Fixed. Next, reload.") + toolResult
        )
        #expect(found == "Fixed. Next, reload.")
    }

    @Test func `A prompt after the latest recap leaves no summary`() throws {
        #expect(try recap(of: prompt("Fix it") + recap("Fixed.") + prompt("Now the tests")) == nil)
    }
}
