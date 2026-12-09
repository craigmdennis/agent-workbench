import Foundation
import Testing

@testable import Workbench

/// Workbench's entries in `~/.codex/hooks.json` (decision 102), checked on
/// temporary files only.
struct CodexHooksTests {
    private let userFile = """
        {
          "hooks": {
            "Stop": [
              {
                "matcher": "*",
                "hooks": [
                  { "type": "command", "command": "sh '/Users/me/.codex/stop.sh'", "timeout": 600 }
                ]
              }
            ],
            "SessionStart": [
              { "matcher": "^(startup|resume)$", "hooks": [ { "type": "command", "command": "sh start.sh", "statusMessage": "Loading \\u00e9t\\u00e9 \\"ctx\\"" } ] }
            ]
          },
          "other": { "z": 1.50, "a": [true, false, null] }
        }
        """

    private func object(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func updated(_ existing: Data?) throws -> Data {
        guard case .updated(let data) = CodexHooks.merge(existing) else {
            Issue.record("expected an update")
            return Data()
        }
        return data
    }

    @Test func `A missing file gets one entry per event`() throws {
        let hooks = try #require(try object(updated(nil))["hooks"] as? [String: [[String: Any]]])
        #expect(Set(hooks.keys) == Set(CodexHooks.events))
        for event in CodexHooks.events {
            let entry = try #require((hooks[event]?.first?["hooks"] as? [[String: Any]])?.first)
            #expect(entry["command"] as? String == CodexHooks.command(for: event))
            #expect(entry["timeout"] as? Int == AgentHooks.timeout)
        }
    }

    @Test func `The user's entries keep their order, positions and values`() throws {
        let data = try updated(Data(userFile.utf8))
        let text = String(decoding: data, as: UTF8.self)
        // Keys keep their order: the user's events, then Workbench's new ones, then the user's other key.
        let order = ["\"Stop\"", "\"SessionStart\"", "\"UserPromptSubmit\"", "\"other\"", "\"z\"", "\"a\""]
        let positions = order.compactMap { text.range(of: $0)?.lowerBound }
        #expect(positions.count == order.count)
        #expect(positions == positions.sorted())
        #expect(text.contains("1.50"))

        let hooks = try #require(try object(data)["hooks"] as? [String: [[String: Any]]])
        // Each user group stays at index 0, so Codex's trust by position still holds.
        let stop = try #require(hooks["Stop"])
        #expect(stop.count == 2)
        #expect(
            ((stop[0]["hooks"] as? [[String: Any]])?.first?["command"] as? String) == "sh '/Users/me/.codex/stop.sh'"
        )
        #expect(
            ((stop[1]["hooks"] as? [[String: Any]])?.first?["command"] as? String) == CodexHooks.command(for: "Stop")
        )
        let start = try #require(hooks["SessionStart"])
        #expect(start[0]["matcher"] as? String == "^(startup|resume)$")
        #expect(((start[0]["hooks"] as? [[String: Any]])?.first?["statusMessage"] as? String) == "Loading été \"ctx\"")
    }

    @Test func `Entries already there change nothing`() throws {
        let once = try updated(Data(userFile.utf8))
        #expect(CodexHooks.merge(once) == .unchanged)
    }

    @Test(arguments: ["{ not json", "[1, 2]", #"{"hooks": []}"#, #"{"hooks": {"Stop": {}}}"#, #"{"a": 1} extra"#])
    func `A file Codex could not read is left as it is`(_ text: String) {
        #expect(CodexHooks.merge(Data(text.utf8)) == .malformed)
    }

    @Test func `Install writes atomically and leaves a malformed file untouched`() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "CodexHooks-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("hooks.json")

        guard case .updated = CodexHooks.install(at: file) else {
            Issue.record("expected the missing file to be written")
            return
        }
        #expect(CodexHooks.install(at: file) == .unchanged)

        try Data("{ broken".utf8).write(to: file)
        #expect(CodexHooks.install(at: file) == .malformed)
        #expect(try String(contentsOf: file, encoding: .utf8) == "{ broken")
    }

    @Test func `No Codex folder, no file`() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(
            "NoCodex-\(UUID().uuidString)/hooks.json"
        )
        #expect(CodexHooks.install(at: file) == .unchanged)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func `Ordered JSON reads and writes the same values`() throws {
        let value = try OrderedJSON(parsing: Data(userFile.utf8))
        #expect(try OrderedJSON(parsing: value.data()) == value)
        #expect(value["other"]?["z"] == .number("1.50"))
    }
}
