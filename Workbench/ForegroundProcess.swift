import Darwin
import Foundation

/// Which agent a tab's terminal runs (feasibility question 8). libghostty
/// starts each tab's shell as a child of Workbench (through `login`), with
/// `WORKBENCH_TAB` in its environment; the terminal's foreground process
/// group says what runs, and its leader's arguments name the agent.
/// Read with `sysctl` when a signal arrives, never on a timer.
enum ForegroundProcess {
    /// Agents with no Workbench hooks, by command name. Claude and Codex are
    /// here for when their hooks are off.
    static let knownAgents: Set<String> = [
        "claude", "codex", "opencode", "aider", "gemini", "goose", "amp", "crush",
        "cursor-agent", "qwen", "copilot", "droid", "kiro-cli", "pi",
    ]
    /// Interpreters that run an agent as a script: the script names the agent.
    private static let interpreters: Set<String> = ["node", "bun", "deno", "python", "python3", "ruby"]

    /// The agent the command line `argv` runs, if it is one.
    static func agent(argv: [String]) -> AgentIdentity? {
        guard var name = argv.first.map(commandName) else { return nil }
        if interpreters.contains(name) || name.hasPrefix("python3.") {
            guard argv.count > 1 else { return nil }
            name = commandName(argv[1])
            name = (name as NSString).deletingPathExtension
        }
        guard knownAgents.contains(name) else { return nil }
        return AgentIdentity(hookName: name) ?? .other(name)
    }

    private static func commandName(_ path: String) -> String {
        var name = (path as NSString).lastPathComponent
        if name.hasPrefix("-") { name.removeFirst() }  // a login shell
        return name
    }

    /// The tab's foreground process, when it is an agent.
    static func agent(inTab tabID: UUID) -> (pid: pid_t, agent: AgentIdentity)? {
        guard let shell = shell(ofTab: tabID), let leader = info(shell)?.kp_eproc.e_tpgid, leader > 0,
            let argv = arguments(of: leader)?.argv, let agent = agent(argv: argv)
        else { return nil }
        return (leader, agent)
    }

    /// Whether `pid` is in its terminal's foreground process group: the
    /// command the user runs, not a process that command started in the
    /// background or a nested agent in its own group.
    static func isForeground(_ pid: pid_t) -> Bool {
        guard let info = info(pid) else { return false }
        return info.kp_eproc.e_tpgid > 0 && info.kp_eproc.e_pgid == info.kp_eproc.e_tpgid
    }

    // MARK: - sysctl

    /// A child or grandchild of Workbench whose environment names the tab.
    private static func shell(ofTab tabID: UUID) -> pid_t? {
        let marker = "WORKBENCH_TAB=\(tabID.uuidString)"
        let children = childProcesses(of: getpid())
        for pid in children + children.flatMap(childProcesses)
        where arguments(of: pid)?.environment.contains(marker) == true {
            return pid
        }
        return nil
    }

    private static func info(_ pid: pid_t) -> kinfo_proc? {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    private static func childProcesses(of parent: pid_t) -> [pid_t] {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0 else { return [] }
        // Room for processes started between the two calls.
        size += size / 8
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&mib, u_int(mib.count), &list, &size, nil, 0) == 0 else { return [] }
        return list.prefix(size / MemoryLayout<kinfo_proc>.stride)
            .filter { $0.kp_eproc.e_ppid == parent }
            .map(\.kp_proc.p_pid)
    }

    /// A process's arguments and environment, from `KERN_PROCARGS2`: the
    /// argument count, the executable's path, then each argument and each
    /// variable, NUL-terminated. Readable for the user's own processes only.
    private static func arguments(of pid: pid_t) -> (argv: [String], environment: [String])? {
        var mib = [CTL_KERN, KERN_ARGMAX]
        var argmax: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctl(&mib, 2, &argmax, &size, nil, 0) == 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: Int(argmax))
        mib = [CTL_KERN, KERN_PROCARGS2, pid]
        size = buffer.count
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        let argc = buffer.withUnsafeBytes { Int($0.load(as: Int32.self)) }
        let strings = buffer[MemoryLayout<Int32>.size..<size]
            .split(separator: 0, omittingEmptySubsequences: true)
            .map { String(decoding: $0, as: UTF8.self) }
        // The first string is the executable's path, then argc arguments.
        guard strings.count > argc else { return nil }
        return (Array(strings[1...argc]), Array(strings[(argc + 1)...]))
    }
}
