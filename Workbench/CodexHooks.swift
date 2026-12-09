import Foundation
import os

/// Workbench's entries in Codex's `hooks.json` (decision 102), for any
/// `codex` run in a Workbench tab. Codex trusts each entry by its position
/// (`<file>:<event>:<group>:<hook>` in `config.toml`), so Workbench adds one
/// group at the end of each event's list: the user's entries keep their
/// order, their positions and their trust. Nothing is ever removed.
enum CodexHooks {
    static let events = [
        "SessionStart", "UserPromptSubmit", "PermissionRequest", "PostToolUse",
        "Stop", "Interrupt", "SessionEnd",
    ]

    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/hooks.json")
    }

    /// The entry's command. It names no app, so Workbench and Workbench Beta
    /// share one entry; each tab's `WORKBENCH_HOOK` names its own script.
    /// Outside Workbench it does nothing and exits 0.
    static func command(for event: String) -> String {
        #"[ -f "$WORKBENCH_HOOK" ] && exec /bin/sh "$WORKBENCH_HOOK" codex "# + event + "; exit 0"
    }

    enum Outcome: Equatable {
        case unchanged
        case updated(Data)
        /// Not JSON, or not shaped as Codex reads it: the file stays as it is.
        case malformed
    }

    /// `existing` with every missing entry added. A missing file starts empty.
    static func merge(_ existing: Data?) -> Outcome {
        var root: [OrderedJSON.Member]
        if let existing, !existing.allSatisfy({ [0x20, 0x09, 0x0A, 0x0D].contains($0) }) {
            guard case .object(let members)? = try? OrderedJSON(parsing: existing) else { return .malformed }
            root = members
        } else {
            root = []
        }
        var hooks: [OrderedJSON.Member] = []
        let hooksIndex = root.firstIndex { $0.key == "hooks" }
        if let hooksIndex {
            guard case .object(let members) = root[hooksIndex].value else { return .malformed }
            hooks = members
        }

        var changed = false
        for event in events {
            let index = hooks.firstIndex { $0.key == event }
            var groups: [OrderedJSON] = []
            if let index {
                guard case .array(let list) = hooks[index].value else { return .malformed }
                groups = list
            }
            guard !contains(groups, command: command(for: event)) else { continue }
            groups.append(group(for: event))
            changed = true
            if let index {
                hooks[index].value = .array(groups)
            } else {
                hooks.append(.init(key: event, value: .array(groups)))
            }
        }
        guard changed else { return .unchanged }
        if let hooksIndex {
            root[hooksIndex].value = .object(hooks)
        } else {
            root.append(.init(key: "hooks", value: .object(hooks)))
        }
        return .updated(OrderedJSON.object(root).data())
    }

    private static func contains(_ groups: [OrderedJSON], command: String) -> Bool {
        groups.contains { group in
            guard case .array(let hooks)? = group["hooks"] else { return false }
            return hooks.contains { $0["command"] == .string(command) }
        }
    }

    private static func group(for event: String) -> OrderedJSON {
        .object([
            .init(key: "matcher", value: .string("*")),
            .init(
                key: "hooks",
                value: .array([
                    .object([
                        .init(key: "type", value: .string("command")),
                        .init(key: "command", value: .string(command(for: event))),
                        .init(key: "timeout", value: .number(String(AgentHooks.timeout))),
                    ])
                ])
            ),
        ])
    }

    /// Adds the missing entries to the file at `url`, written atomically.
    /// Codex not installed (no folder) leaves everything as it is; a file
    /// Codex could not read either is left untouched and logged.
    @discardableResult
    static func install(at url: URL = defaultURL) -> Outcome {
        // A link stays a link: the write goes to the file it points at.
        let file = url.resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path) else { return .unchanged }
        let existing = try? Data(contentsOf: file)
        let outcome = merge(existing)
        switch outcome {
        case .updated(let data):
            do {
                try data.write(to: file, options: .atomic)
            } catch {
                logger.error(
                    "Agent hooks for Codex are off: could not write \(file.path, privacy: .public): \(error.localizedDescription, privacy: .public)"
                )
            }
        case .malformed:
            logger.error(
                "Agent hooks for Codex are off: \(file.path, privacy: .public) is not a hooks file Codex reads, so Workbench left it as it is"
            )
        case .unchanged:
            break
        }
        return outcome
    }

    private static let logger = Logger(subsystem: "com.workbench.Workbench", category: "agent-hooks")
}
