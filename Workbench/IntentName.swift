import Foundation

/// A name of one to three words for new work, from the intent of its prompt
/// (issue 11). Claude's small model writes it through the user's own
/// subscription, with no tools, hooks, MCP servers or saved session.
enum IntentName {
    static let instructions =
        "You name units of software work. Reply with only a name of one to three words "
        + "that states the intent of the request, in sentence case, with no punctuation, quotes or dashes."

    /// The name, or nil when Claude is not found, fails, or takes longer than
    /// `timeout`; the caller then names the work from the prompt's first words.
    /// Blocks: call it off the main actor.
    static func ask(
        _ prompt: String,
        shell: String = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh",
        timeout: TimeInterval = 15
    ) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        // The login shell finds `claude` on the user's PATH; the text goes in
        // environment variables, so the shell expands none of it.
        process.arguments = [
            "-l", "-i", "-c",
            """
            claude -p --model haiku --no-session-persistence --strict-mcp-config --tools "" \
            --disable-slash-commands --setting-sources "" \
            --system-prompt "$WORKBENCH_NAMING_INSTRUCTIONS" "$WORKBENCH_NAMING_PROMPT"
            """,
        ]
        var environment = ProcessInfo.processInfo.environment
        environment["WORKBENCH_NAMING_INSTRUCTIONS"] = instructions
        environment["WORKBENCH_NAMING_PROMPT"] = prompt
        process.environment = environment
        // Away from the project, so no CLAUDE.md is read.
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if process.isRunning { process.terminate() }
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return words(from: String(decoding: data, as: UTF8.self))
    }

    /// The reply's last line as up to three words of letters and digits, the
    /// first capitalised: `Image-paste-fix` becomes `Image paste fix`. nil
    /// when the line has no letter or digit.
    static func words(from reply: String) -> String? {
        let line =
            reply.split(whereSeparator: \.isNewline).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let words = line.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).prefix(3)
        guard !words.isEmpty else { return nil }
        let name = words.joined(separator: " ")
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}
