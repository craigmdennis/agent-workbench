import Foundation

/// Workbench's hooks for coding agents (spec "Agent hooks"): one shell script
/// that sends each hook's JSON to the tab's socket, and a Claude Code plugin
/// that runs it. Written to Application Support at each launch; nothing is
/// written to the user's Claude settings or any project's folders.
enum AgentHooks {
    /// The events Claude sends, with a matcher where only some matter.
    private static let claudeEvents: [(event: String, matcher: String?)] = [
        ("SessionStart", nil), ("UserPromptSubmit", nil), ("PermissionRequest", nil),
        ("PreToolUse", AgentHookEvent.questionTools.sorted().joined(separator: "|")),
        ("PostToolUse", nil), ("PostToolUseFailure", nil),
        ("Notification", "elicitation_dialog|elicitation_url_dialog"),
        ("SubagentStart", nil), ("SubagentStop", nil),
        ("Stop", nil), ("StopFailure", nil), ("SessionEnd", nil),
    ]

    /// Claude Code's own bound on a hook; the script itself ends within about a second.
    static let timeout = 3

    /// The script, run as `/bin/sh hook.sh <agent> [<event>]`. It sends one line
    /// with the tab, the agent's process (the hook's parent) and the agent's
    /// name, then the JSON unchanged and a NUL byte, as JSON never holds a raw
    /// NUL. Outside a Workbench tab it does nothing. It always exits 0, within
    /// about a second (`nc -w 1`), also when Workbench hangs or is gone.
    /// Codex's `Stop` expects JSON on its output.
    static let script = """
        #!/bin/sh
        # Workbench agent hook, written by Workbench at each launch.
        [ "$1" = codex ] && [ "$2" = Stop ] && printf '{}\\n'
        if [ -z "$WORKBENCH_TAB" ] || [ ! -S "$WORKBENCH_SOCKET" ]; then cat >/dev/null; exit 0; fi
        { printf '%s %s %s\\n' "$WORKBENCH_TAB" "$PPID" "$1"; cat; printf '\\0'; } \\
            | /usr/bin/nc -w 1 -U "$WORKBENCH_SOCKET" >/dev/null 2>&1
        exit 0

        """

    /// Where the plugin and the script live: Workbench's Application Support folder.
    static var defaultFolder: URL {
        ProjectPersistence.directory.appendingPathComponent("agent-hooks", isDirectory: true)
    }

    static func scriptURL(in folder: URL) -> URL { folder.appendingPathComponent("hook.sh") }

    /// Writes the script and the Claude plugin into `folder`, replacing an earlier copy.
    static func install(in folder: URL) throws {
        let fileManager = FileManager.default
        let manifest = folder.appendingPathComponent(".claude-plugin", isDirectory: true)
        let hooks = folder.appendingPathComponent("hooks", isDirectory: true)
        for directory in [manifest, hooks] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data(script.utf8).write(to: scriptURL(in: folder), options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL(in: folder).path)
        try pluginManifest().write(to: manifest.appendingPathComponent("plugin.json"), options: .atomic)
        try claudeHooks().write(to: hooks.appendingPathComponent("hooks.json"), options: .atomic)
    }

    private static func pluginManifest() throws -> Data {
        try JSONSerialization.data(
            withJSONObject: [
                "name": "workbench",
                "version": "1.0.0",
                "description":
                    "Shows this session's status on its Workbench tab, and notifies when it ends a turn or needs you.",
            ],
            options: [.prettyPrinted, .sortedKeys]
        )
    }

    /// The plugin's `hooks/hooks.json`: every event runs the script.
    static func claudeHooks() throws -> Data {
        var hooks: [String: Any] = [:]
        for (event, matcher) in claudeEvents {
            var group: [String: Any] = [
                "hooks": [
                    [
                        "type": "command",
                        "command": #"/bin/sh "${CLAUDE_PLUGIN_ROOT}/hook.sh" claude"#,
                        "timeout": timeout,
                    ]
                ]
            ]
            if let matcher { group["matcher"] = matcher }
            hooks[event] = [group]
        }
        return try JSONSerialization.data(withJSONObject: ["hooks": hooks], options: [.prettyPrinted, .sortedKeys])
    }

    /// Each tab's environment: the tab, the socket, the script (for Codex's
    /// entries, which are the same for Workbench and Workbench Beta), and the
    /// plugin for any `claude` the tab runs, typed or launched.
    static func environment(tabID: UUID, socketPath: String, folder: URL) -> [(key: String, value: String)] {
        [
            ("WORKBENCH_TAB", tabID.uuidString),
            ("WORKBENCH_SOCKET", socketPath),
            ("WORKBENCH_HOOK", scriptURL(in: folder).path),
            ("CLAUDE_CODE_PLUGIN_DIRS", folder.path),
        ]
    }
}
