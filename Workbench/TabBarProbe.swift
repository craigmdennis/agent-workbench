import AppKit
import GhosttyKit
import SwiftUI

#if DEBUG
/// Debug only: frames of the tab bar's parts in window coordinates (top left).
@MainActor enum ProbeFrames { static var frames: [String: CGRect] = [:] }

extension View {
    func probeFrame(_ name: String) -> some View {
        onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: {
            ProbeFrames.frames[name] = $0
        }
    }
}

/// Debug only: with `-probeLog <path>`, writes the view and layer tree over the
/// tab bar, and whether the tab titles and `plus` draw, from offscreen renders
/// of the tab bar's hosting view and of the window's frame view. It then hides
/// the sidebar with Command-B, logging the tab bar's position each frame, writes
/// the same again, shows the sidebar, and logs the focus after each Tab and
/// Shift-Tab. `-probeTabs <n>` first adds tabs up to n. Removed before the pull request.
struct TabBarProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        guard !Probe.started, let path = UserDefaults.standard.string(forKey: "probeLog") else { return }
        Probe.started = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            let launch =
                "== AT LAUNCH (keyWindow=\(NSApp.keyWindow === view.window)): "
                + (view.window.map(Probe.focusLine) ?? "-") + "\n"
            // `-pressTabs N` (with `-pressFocusProjects YES` first): leaves keyboard focus N Tabs on, for a capture.
            if UserDefaults.standard.object(forKey: "pressTabs") != nil, let window = view.window {
                var log = launch
                if UserDefaults.standard.bool(forKey: "pressToggleSidebar") {
                    for _ in 0..<2 {
                        Probe.toggleSidebar(window)
                        try? await Task.sleep(for: .milliseconds(800))
                    }
                }
                if UserDefaults.standard.bool(forKey: "pressFocusProjects") {
                    Probe.press(window, "e", keyCode: 14, [.command, .shift])
                    try? await Task.sleep(for: .milliseconds(600))
                    log += "Cmd-Shift-E: " + Probe.focusLine(window) + "\n"
                }
                for step in 0..<UserDefaults.standard.integer(forKey: "pressTabs") {
                    Probe.press(window, "\t", keyCode: 48)
                    try? await Task.sleep(for: .milliseconds(300))
                    log += "Tab \(step + 1): " + Probe.focusLine(window) + "\n"
                }
                try? (log + "focus: " + Probe.focusLine(window) + "\n").write(
                    toFile: path,
                    atomically: true,
                    encoding: .utf8
                )
                return
            }
            if let how = UserDefaults.standard.string(forKey: "probeClose"), let window = view.window,
                let model = AppDelegate.model
            {
                try? (launch + (await Probe.close(how, window, model))).write(
                    toFile: path,
                    atomically: true,
                    encoding: .utf8
                )
                return
            }
            // `-probeAgentScript <file>` (on A4): types each step into the selected tab and logs its status.
            if let script = UserDefaults.standard.string(forKey: "probeAgentScript") {
                try? (launch + (await Probe.agentScript(script))).write(toFile: path, atomically: true, encoding: .utf8)
                return
            }
            // `-probeRealClaude YES` (on S2): a real `claude` launched by Workbench, then `/rename Probe` typed into it.
            if UserDefaults.standard.bool(forKey: "probeRealClaude") {
                try? (launch + (await Probe.realClaude())).write(toFile: path, atomically: true, encoding: .utf8)
                return
            }
            // `-probeClaudeTitle YES` (on C10): `/rename` lines appended to the tabs' session files.
            if UserDefaults.standard.bool(forKey: "probeClaudeTitle") {
                try? (launch + (await Probe.claudeTitle())).write(toFile: path, atomically: true, encoding: .utf8)
                return
            }
            // `-probeRename YES` (on S8): each way to start a rename, then a click outside with no click into the field.
            if UserDefaults.standard.bool(forKey: "probeRename"), let window = view.window {
                try? (launch + (await Probe.rename(window))).write(toFile: path, atomically: true, encoding: .utf8)
                return
            }
            // `-probePrompt YES` (on S2): the prompt's keys, then the view under each point of its box and where a click puts the caret.
            if UserDefaults.standard.bool(forKey: "probePrompt"), let window = view.window {
                try? (launch + (await Probe.prompt(window))).write(toFile: path, atomically: true, encoding: .utf8)
                return
            }
            // `-probeScroll YES`: the panel scroll views' elasticity, then the last row in the smallest window.
            if UserDefaults.standard.bool(forKey: "probeScroll"), let window = view.window {
                try? (launch + (await Probe.scroll(window))).write(toFile: path, atomically: true, encoding: .utf8)
                return
            }
            // `-probeRows YES`: each Closed work row's frame.
            if UserDefaults.standard.bool(forKey: "probeRows") {
                let rows = ProbeFrames.frames.filter { $0.key.hasPrefix("row-") }.sorted {
                    $0.value.minY < $1.value.minY
                }
                try?
                    (launch
                    + rows.map { "\($0.key) y=\($0.value.minY) height=\($0.value.height)" }.joined(separator: "\n")
                    + "\n")
                    .write(toFile: path, atomically: true, encoding: .utf8)
                return
            }
            if UserDefaults.standard.bool(forKey: "probeEdit"), let window = view.window {
                try? (launch + (await Probe.edit(window))).write(toFile: path, atomically: true, encoding: .utf8)
                return
            }
            if UserDefaults.standard.bool(forKey: "probeRenameFrames") {
                try? (launch + (await Probe.renameFrames(view))).write(toFile: path, atomically: true, encoding: .utf8)
                return
            }
            if UserDefaults.standard.bool(forKey: "probeClicks") {
                try? (launch + (await Probe.clicksAndRename(view))).write(
                    toFile: path,
                    atomically: true,
                    encoding: .utf8
                )
                return
            }
            // `-pressClickEmpty <name>`: types the name into the open rename field, then clicks the empty sidebar, for a capture.
            if let name = UserDefaults.standard.string(forKey: "pressClickEmpty"), let window = view.window {
                var log = launch
                for c in name { Probe.press(window, String(c), keyCode: 0) }
                try? await Task.sleep(for: .milliseconds(500))
                log += "typed: " + Probe.focusLine(window) + "\n"
                Probe.click(window, at: CGPoint(x: 100, y: (window.contentView?.bounds.height ?? 0) - 40))
                try? await Task.sleep(for: .milliseconds(600))
                try? (log + "clicked empty sidebar: " + Probe.focusLine(window) + "\n").write(
                    toFile: path,
                    atomically: true,
                    encoding: .utf8
                )
                return
            }
            if UserDefaults.standard.bool(forKey: "probeEndEditing") {
                try? (launch + (await Probe.endEditing(view))).write(toFile: path, atomically: true, encoding: .utf8)
                return
            }
            if UserDefaults.standard.bool(forKey: "probeSidebarKeys") {
                try? (launch + (await Probe.sidebarKeys(view))).write(toFile: path, atomically: true, encoding: .utf8)
                return
            }
            let wanted = UserDefaults.standard.integer(forKey: "probeTabs")
            if let model = AppDelegate.model, wanted > 0 {
                while (model.store.selectedProject?.tabs.count ?? wanted) < wanted { model.addTab() }
                if let first = model.store.selectedProject?.tabs.first { model.select(tabID: first.id) }
                try? await Task.sleep(for: .seconds(1))
            }
            var log = launch + Probe.report(view, title: "SIDEBAR SHOWN")
            log += await Probe.timeline(view, title: "HIDE")
            log += Probe.report(view, title: "SIDEBAR HIDDEN")
            log += await Probe.timeline(view, title: "SHOW")
            log += await Probe.focusLoop(view)
            if UserDefaults.standard.bool(forKey: "probeActions") { log += await Probe.actions(view) }
            try? log.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
}

extension AppModel {
    var focusProbe: String {
        let tab = focusedTabID.flatMap { id in store.allTabs.first { $0.id == id } }
        return
            "focusedTab=\(tab.map { $0.isNewWork && $0.name.isEmpty ? "New tab" : $0.name } ?? "-") selected=\(activeTab?.name ?? "-") sidebarVisible=\(sidebarVisible)"
    }
}

@MainActor private enum Probe {
    /// Runs a script against the selected tab, one step a line: `type <text>`
    /// (Ghostty `text:` syntax, `\\r` for Return, `\\x1b` for Escape),
    /// `sleep <seconds>`, `until <working|yourTurn|needsYou|none> <seconds>`.
    /// Logs every hook message, terminal signal and status change, with times.
    static func agentScript(_ file: String) async -> String {
        guard let model = AppDelegate.model, let tab = model.activeTab,
            let lines = try? String(contentsOfFile: file, encoding: .utf8)
        else { return "no tab or script\n" }
        let start = Date.now
        var out = "== AGENT SCRIPT \(file)\nhooksOff=\(model.hooksOffError.map { $0.detail ?? "no detail" } ?? "-")\n"
        for each in model.store.allTabs {
            let status = model.agentStatus[each.id]
            out +=
                "tab \(each.name): \(status.map { "\($0.agent.displayName) \($0.activity.map { "\($0)" } ?? "started")" } ?? "none")\n"
        }
        func stamp() -> String { String(format: "%7.2f", Date.now.timeIntervalSince(start)) }
        func status() -> String {
            guard let status = model.agentStatus[tab.id] else { return "none" }
            return status.activity.map { "\($0)" } ?? "started(\(status.agent.displayName) pid \(status.pid))"
        }
        model.signalLog = { out += "\(stamp()) signal \($0)\n" }
        var last = status()
        out += "\(stamp()) status \(last)\n"
        let watcher = Task { @MainActor in
            while !Task.isCancelled {
                let now = status()
                if now != last {
                    out += "\(stamp()) status \(now)\n"
                    last = now
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        for line in lines.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard let verb = parts.first else { continue }
            let argument = parts.count > 1 ? parts[1] : ""
            out += "\(stamp()) step \(line)\n"
            switch verb {
            case "type":
                guard let surface = model.surfaces[tab.id]?.ghosttySurface else {
                    out += "  no surface\n"
                    continue
                }
                let action = "text:" + argument
                _ = action.withCString { ghostty_surface_binding_action(surface, $0, UInt(action.utf8.count)) }
            case "keys":
                // As typed: through libghostty's text input, `\\r` and `\\x1b` unescaped here.
                guard let surface = model.surfaces[tab.id]?.ghosttySurface else { continue }
                let text = argument.replacingOccurrences(of: "\\r", with: "\r").replacingOccurrences(
                    of: "\\x1b",
                    with: "\u{1b}"
                )
                text.withCString { ghostty_surface_text(surface, $0, UInt(text.utf8.count)) }
            case "screen":
                guard let surface = model.surfaces[tab.id]?.ghosttySurface else { continue }
                let selection = ghostty_selection_s(
                    top_left: ghostty_point_s(
                        tag: GHOSTTY_POINT_VIEWPORT,
                        coord: GHOSTTY_POINT_COORD_TOP_LEFT,
                        x: 0,
                        y: 0
                    ),
                    bottom_right: ghostty_point_s(
                        tag: GHOSTTY_POINT_VIEWPORT,
                        coord: GHOSTTY_POINT_COORD_BOTTOM_RIGHT,
                        x: 0,
                        y: 0
                    ),
                    rectangle: false
                )
                var text = ghostty_text_s()
                if ghostty_surface_read_text(surface, selection, &text), let pointer = text.text {
                    let screen = String(
                        decoding: UnsafeRawBufferPointer(start: pointer, count: Int(text.text_len)),
                        as: UTF8.self
                    )
                    out += screen.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                        .suffix(30).map { "  | \($0)\n" }.joined()
                    ghostty_surface_free_text(surface, &text)
                }
            case "sleep":
                try? await Task.sleep(for: .seconds(Double(argument) ?? 1))
            case "until":
                let words = argument.split(separator: " ").map(String.init)
                let deadline = Date.now.addingTimeInterval(Double(words.last ?? "") ?? 10)
                while status() != words.first, Date.now < deadline { try? await Task.sleep(for: .milliseconds(100)) }
                out += "  \(status() == words.first ? "reached" : "TIMED OUT at") \(status())\n"
            default:
                out += "  unknown step\n"
            }
        }
        try? await Task.sleep(for: .milliseconds(300))
        watcher.cancel()
        model.signalLog = nil
        return out
    }

    static func realClaude() async -> String {
        guard let model = AppDelegate.model, let tab = model.activeTab, tab.isNewWork else {
            return "no new-work tab\n"
        }
        func state() -> String {
            let t = model.store.tab(tab.id)
            return
                "name=\(t?.name ?? "-") claudeTitle=\(t?.claudeTitle ?? "-") session=\(t?.sessionID ?? "-") phase=\(t.map { "\(model.phase(of: $0))" } ?? "-")"
        }
        func type(_ text: String) {
            guard let surface = model.surfaces[tab.id]?.ghosttySurface else { return }
            let action = "text:" + text
            _ = action.withCString { ghostty_surface_binding_action(surface, $0, UInt(action.utf8.count)) }
        }
        model.drafts[tab.id, default: NewWorkDraft()].createWorktree = false
        model.drafts[tab.id, default: NewWorkDraft()].prompt = ""
        model.launch(tabID: tab.id, launcher: .claude)
        var out = "== REAL CLAUDE\n  launched: \(state())\n"
        for _ in 0..<40 where model.surfaces[tab.id] == nil { try? await Task.sleep(for: .milliseconds(250)) }
        try? await Task.sleep(for: .seconds(10))
        out += "  claude up (10 s): \(state())\n"
        type("\\r")  // accepts the folder trust question, if Claude asks it
        try? await Task.sleep(for: .seconds(4))
        type("/rename Probe")
        try? await Task.sleep(for: .seconds(1))
        type("\\r")
        try? await Task.sleep(for: .seconds(5))
        out += "  after /rename Probe: \(state())\n"
        if let folder = model.store.tab(tab.id)?.folderPath, let id = model.store.tab(tab.id)?.sessionID {
            let directory = model.sessions.directory(for: folder)
            let file = directory.appendingPathComponent("\(id).jsonl")
            out +=
                "  session file \(directory.lastPathComponent)/\(id.prefix(8)).jsonl exists=\(FileManager.default.fileExists(atPath: file.path))\n"
            if let text = try? String(contentsOf: file, encoding: .utf8) {
                out +=
                    "  custom-title lines: "
                    + text.split(separator: "\n").filter { $0.contains("custom-title") }.joined(separator: " | ") + "\n"
            }
        }
        type("/exit")
        try? await Task.sleep(for: .seconds(1))
        type("\\r")
        try? await Task.sleep(for: .seconds(3))
        out += "  after /exit: \(state())\n"
        return out
    }

    /// A session started by hand in tab 1's folder, written in Claude's own
    /// session folder, then a `/rename` line; the folder is removed after if
    /// the probe created it.
    static func claudeTitle() async -> String {
        guard let model = AppDelegate.model, let project = model.store.selectedProject,
            let tab = project.tabs.first(where: { $0.agent == .claude && !$0.isNewWork }), let folder = tab.folderPath
        else { return "no Claude tab\n" }
        func state() -> String {
            let t = model.store.tab(tab.id)
            return
                "name=\(t?.name ?? "-") claudeTitle=\(t?.claudeTitle ?? "-") session=\(t?.sessionID ?? "-") branch=\(t?.branch ?? "-")"
        }
        let directory = model.sessions.directory(for: folder)
        let existed = FileManager.default.fileExists(atPath: directory.path)
        let id = UUID().uuidString.lowercased()
        let file = directory.appendingPathComponent("\(id).jsonl")
        var out =
            "== CLAUDE TITLE\n  start: \(state())\n  session folder \(directory.lastPathComponent) existed=\(existed)\n"
        try? await Task.sleep(for: .milliseconds(500))
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? Data("{\"type\":\"mode\",\"mode\":\"normal\",\"sessionId\":\"\(id)\"}\n".utf8).write(to: file)
        try? await Task.sleep(for: .seconds(1))
        out += "  session \(id.prefix(8)) started by hand: \(state())\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            _ = try? handle.seekToEnd()
            try? handle.write(
                contentsOf: Data("{\"type\":\"custom-title\",\"customTitle\":\"Probe\",\"sessionId\":\"\(id)\"}\n".utf8)
            )
            try? handle.close()
        }
        try? await Task.sleep(for: .seconds(1))
        out += "  custom-title 'Probe' appended: \(state())\n"
        if existed {
            try? FileManager.default.removeItem(at: file)
        } else {
            try? FileManager.default.removeItem(at: directory)
        }
        out +=
            "  cleaned up: folder exists=\(FileManager.default.fileExists(atPath: directory.path)) file exists=\(FileManager.default.fileExists(atPath: file.path))\n"
        return out
    }

    static func renameState(_ window: NSWindow) -> String {
        guard let model = AppDelegate.model else { return "-" }
        var line = "responder=\(window.firstResponder.map { "\(type(of: $0))" } ?? "nil")"
        if let tv = window.firstResponder as? NSTextView {
            line += " field=\"\(tv.string)\" selection=\(tv.selectedRange())"
        }
        let tab = model.renamingTabID.flatMap { id in model.store.allTabs.first { $0.id == id }?.name }
        let project = model.renamingProjectID.flatMap { id in model.store.projects.first { $0.id == id }?.name }
        line += " renamingTab=\(tab ?? "-") renamingProject=\(project ?? "-")"
        line +=
            " tabs=\(model.store.selectedProject?.tabs.map(\.name) ?? []) project=\(model.store.selectedProject?.name ?? "-")"
        return line
    }

    static func postClick(_ window: NSWindow, atTopLeft p: CGPoint, count: Int = 1) {
        let height = window.contentView?.bounds.height ?? 0
        for n in 1...count {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard
                    let e = NSEvent.mouseEvent(
                        with: type,
                        location: NSPoint(x: p.x, y: height - p.y),
                        modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber,
                        context: nil,
                        eventNumber: 0,
                        clickCount: n,
                        pressure: 1
                    )
                else { continue }
                NSApp.postEvent(e, atStart: false)
            }
        }
    }

    /// A double-click handed straight to the view under the point (this instance is often not the active app).
    static func directDoubleClick(_ window: NSWindow, atTopLeft p: CGPoint) {
        let height = window.contentView?.bounds.height ?? 0
        let location = NSPoint(x: p.x, y: height - p.y)
        guard let hit = window.contentView?.superview?.hitTest(location) else { return }
        for n in 1...2 {
            guard
                let down = NSEvent.mouseEvent(
                    with: .leftMouseDown,
                    location: location,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: n,
                    pressure: 1
                ),
                let up = NSEvent.mouseEvent(
                    with: .leftMouseUp,
                    location: location,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: n,
                    pressure: 1
                )
            else { continue }
            hit.mouseDown(with: down)
            hit.mouseUp(with: up)
        }
    }

    static func menuItem(_ title: String, in menu: NSMenu?) -> NSMenuItem? {
        for item in menu?.items ?? [] {
            if item.title == title { return item }
            if let found = menuItem(title, in: item.submenu) { return found }
        }
        return nil
    }

    static func rename(_ window: NSWindow) async -> String {
        guard let model = AppDelegate.model, let project = model.store.selectedProject,
            let tab = project.tabs.first(where: { !$0.isNewWork })
        else { return "no tab\n" }
        var out = "== RENAME (keyWindow=\(NSApp.keyWindow === window))\n"
        let height = window.contentView?.bounds.height ?? 0
        let emptySidebar = CGPoint(x: 100, y: height - 60)
        let tabFrame = ProbeFrames.frames["tab-\(tab.id.uuidString.prefix(4))"] ?? .zero
        let rowFrame = ProbeFrames.frames["row-\(project.id.uuidString.prefix(4))"] ?? .zero
        let starts: [(String, () -> Void)] = [
            (
                "tab double-click",
                { directDoubleClick(window, atTopLeft: CGPoint(x: tabFrame.minX + 30, y: tabFrame.midY)) }
            ),
            (
                "tab menu item",
                {
                    if let item = menuItem(L10n.renameTabMenu, in: NSApp.mainMenu), let menu = item.menu {
                        menu.performActionForItem(at: menu.index(of: item))
                    }
                }
            ),
            ("tab pencil action", { model.beginRename(tabID: tab.id) }),
            (
                "project double-click",
                { directDoubleClick(window, atTopLeft: CGPoint(x: rowFrame.minX + 30, y: rowFrame.midY)) }
            ),
            (
                "project menu item",
                {
                    if let item = menuItem(L10n.renameProjectMenu, in: NSApp.mainMenu), let menu = item.menu {
                        menu.performActionForItem(at: menu.index(of: item))
                    }
                }
            ),
        ]
        let ends: [(String, CGPoint)] = [("empty sidebar", emptySidebar), ("the terminal", CGPoint(x: 800, y: 500))]
        for (index, (name, start)) in starts.enumerated() {
            let (endName, endPoint) = ends[index % ends.count]
            start()
            try? await Task.sleep(for: .milliseconds(600))
            out += "  \(name): " + renameState(window) + "\n"
            press(window, "v", keyCode: 9)
            press(window, "7", keyCode: 26)
            try? await Task.sleep(for: .milliseconds(300))
            out += "    typed 'v7': " + renameState(window) + "\n"
            postClick(window, atTopLeft: endPoint)
            try? await Task.sleep(for: .milliseconds(600))
            out += "    click on \(endName): " + renameState(window) + "\n"
        }
        return out
    }

    static func promptState(_ window: NSWindow) -> String {
        let model = AppDelegate.model
        let text = model?.activeTab.map { model!.draft(for: $0.id).prompt } ?? "-"
        var line =
            "draft=\"\(text.replacingOccurrences(of: "\n", with: "\\n"))\" responder=\(window.firstResponder.map { "\(type(of: $0))" } ?? "nil")"
        if let tv = window.firstResponder as? NSTextView { line += " caret=\(tv.selectedRange().location)" }
        return line
    }

    static func click(_ window: NSWindow, atTopLeft p: CGPoint) {
        let height = window.contentView?.bounds.height ?? 0
        let location = NSPoint(x: p.x, y: height - p.y)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type,
                location: location,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return }
        NSApp.postEvent(up, atStart: false)  // a text view's mouse-down tracks until the mouse-up
        // To the view under the point, as a click in the key window reaches it
        // (this instance is often not the active app).
        // The window makes a view that accepts it first responder, then hands it the mouse-down.
        guard let hit = window.contentView?.superview?.hitTest(location) else { return }
        if hit.acceptsFirstResponder { window.makeFirstResponder(hit) }
        hit.mouseDown(with: down)
    }

    static func prompt(_ window: NSWindow) async -> String {
        guard let model = AppDelegate.model, let tab = model.activeTab else { return "no tab\n" }
        var out = "== KEYS\n  start: " + promptState(window) + "\n"
        let keys: [(String, String, UInt16, NSEvent.ModifierFlags)] = [
            ("a", "a", 0, []), ("b", "b", 11, []), ("Shift-Return", "\r", 36, .shift),
            ("c", "c", 8, []), ("Option-Return", "\r", 36, .option), ("d", "d", 2, []), ("Escape", "\u{1b}", 53, []),
        ]
        for (name, chars, code, flags) in keys {
            press(window, chars, keyCode: code, flags)
            try? await Task.sleep(for: .milliseconds(300))
            out += "  \(name): " + promptState(window) + "\n"
        }
        press(window, "\t", keyCode: 48)
        try? await Task.sleep(for: .milliseconds(300))
        out += "  Tab: " + promptState(window) + "\n"

        model.drafts[tab.id, default: NewWorkDraft()].prompt = "first line\nsecond line"
        try? await Task.sleep(for: .milliseconds(300))
        guard let box = ProbeFrames.frames["prompt"] else { return out + "no prompt frame\n" }
        out += "== BOX (top-left) \(box)\n"
        let points: [(String, CGPoint)] = [
            ("padding top-left", CGPoint(x: box.minX + 4, y: box.minY + 4)),
            ("first line, after 'fi'", CGPoint(x: box.minX + 14 + 9, y: box.minY + 12 + 8)),
            ("second line start", CGPoint(x: box.minX + 14 + 1, y: box.minY + 12 + 25)),
            ("below the last line", CGPoint(x: box.midX, y: box.maxY - 20)),
            ("padding bottom-right", CGPoint(x: box.maxX - 4, y: box.maxY - 4)),
        ]
        let height = window.contentView?.bounds.height ?? 0
        for (name, p) in points {
            window.makeFirstResponder(nil)
            try? await Task.sleep(for: .milliseconds(200))
            let hit = window.contentView?.superview?.hitTest(NSPoint(x: p.x, y: height - p.y))
            click(window, atTopLeft: p)
            try? await Task.sleep(for: .milliseconds(300))
            var index = ""
            if let tv = hit as? NSTextView {
                let local = tv.convert(NSPoint(x: p.x, y: height - p.y), from: nil)
                index =
                    " local=\(local) indexAt=\(tv.characterIndexForInsertion(at: local)) string=\"\(tv.string.replacingOccurrences(of: "\n", with: "\\n"))\" inset=\(tv.textContainerInset) flipped=\(tv.isFlipped) frame=\(tv.frame)"
            }
            out +=
                "  \(name) \(p): hit=\(hit.map { "\(type(of: $0))" } ?? "nil") then " + promptState(window) + index
                + "\n"
        }
        // Drag-select from the empty space below the text up into the first line.
        window.makeFirstResponder(nil)
        try? await Task.sleep(for: .milliseconds(200))
        do {
            let h = window.contentView?.bounds.height ?? 0
            func ev(_ t: NSEvent.EventType, _ p: CGPoint) -> NSEvent? {
                NSEvent.mouseEvent(
                    with: t,
                    location: NSPoint(x: p.x, y: h - p.y),
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: 1,
                    pressure: 1
                )
            }
            let from = CGPoint(x: box.midX, y: box.maxY - 20)
            let to = CGPoint(x: box.minX + 14 + 9, y: box.minY + 12 + 8)
            if let down = ev(.leftMouseDown, from), let drag = ev(.leftMouseDragged, to), let up = ev(.leftMouseUp, to)
            {
                NSApp.postEvent(drag, atStart: false)
                NSApp.postEvent(up, atStart: false)
                if let hit = window.contentView?.superview?.hitTest(down.locationInWindow) {
                    if hit.acceptsFirstResponder { window.makeFirstResponder(hit) }
                    hit.mouseDown(with: down)
                }
            }
            try? await Task.sleep(for: .milliseconds(300))
            var sel = "-"
            if let tv = window.firstResponder as? NSTextView { sel = "\(tv.selectedRange())" }
            out += "  drag from below the text to 'fi': selection=\(sel)\n"
        }
        // Through the app's own event queue: a click on the second line, then decision 53, a click on the empty sidebar.
        window.makeFirstResponder(nil)
        try? await Task.sleep(for: .milliseconds(200))
        click(window, at: CGPoint(x: box.minX + 14 + 1, y: box.minY + 12 + 25))
        try? await Task.sleep(for: .milliseconds(400))
        out += "  queued click, second line start: " + promptState(window) + "\n"
        click(window, at: CGPoint(x: 100, y: (window.contentView?.bounds.height ?? 0) - 60))
        try? await Task.sleep(for: .milliseconds(400))
        out += "  queued click, empty sidebar (decision 53): " + promptState(window) + "\n"
        // Growth and the maximum height.
        for lines in [1, 6, 12, 20] {
            model.drafts[tab.id, default: NewWorkDraft()].prompt = (1...lines).map { "line \($0)" }.joined(
                separator: "\n"
            )
            try? await Task.sleep(for: .milliseconds(400))
            let frame = ProbeFrames.frames["prompt"] ?? .zero
            func all(_ v: NSView) -> [NSScrollView] {
                ((v as? NSScrollView).map { [$0] } ?? []) + v.subviews.flatMap(all)
            }
            let sv = all(window.contentView ?? NSView()).first { ($0.documentView as? NSTextView) != nil }
            out +=
                "  \(lines) lines: box height=\(frame.height) doc=\(sv?.documentView?.frame.height ?? 0) visible=\(sv?.contentView.bounds.height ?? 0) vElastic=\(sv?.verticalScrollElasticity.rawValue ?? -1)\n"
        }
        return out
    }

    static func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews(in:))
    }

    static func describeScroll(_ window: NSWindow) -> String {
        scrollViews(in: window.contentView ?? NSView()).map { sv in
            let doc = sv.documentView?.frame.height ?? 0
            return
                "  scroll frame=\(sv.convert(sv.bounds, to: nil)) vElastic=\(sv.verticalScrollElasticity.rawValue) hElastic=\(sv.horizontalScrollElasticity.rawValue) doc=\(doc) visible=\(sv.contentView.bounds.height) offsetY=\(sv.contentView.bounds.minY)\n"
        }.joined()
    }

    /// Elasticity: 0 automatic, 1 none, 2 allowed.
    static func scroll(_ window: NSWindow) async -> String {
        let model = AppDelegate.model
        let tab = model?.activeTab
        var out =
            "== SELECTED tab=\(tab?.name ?? "-") phase=\(tab.map { "\(model!.phase(of: $0))" } ?? "-") tabs=\(model?.store.selectedProject?.tabs.count ?? 0)\n"
        out += "== WINDOW \(window.frame.size)\n" + describeScroll(window)
        window.setContentSize(NSSize(width: Theme.Size.windowMinWidth, height: Theme.Size.windowMinHeight))
        try? await Task.sleep(for: .milliseconds(800))
        out += "== SMALLEST WINDOW \(window.frame.size)\n" + describeScroll(window)
        // The widest scroll view is the content column's.
        guard let sv = scrollViews(in: window.contentView ?? NSView()).max(by: { $0.frame.width < $1.frame.width }),
            let doc = sv.documentView
        else { return out + "no panel scroll view\n" }
        doc.scrollToVisible(
            doc.isFlipped
                ? NSRect(x: 0, y: doc.bounds.maxY - 1, width: 1, height: 1)
                : NSRect(x: 0, y: 0, width: 1, height: 1)
        )
        try? await Task.sleep(for: .milliseconds(500))
        out += "== SCROLLED TO THE END\n" + describeScroll(window)
        let clip = sv.contentView.convert(sv.contentView.bounds, to: nil)
        let height = window.contentView?.bounds.height ?? 0
        let visibleTop = height - clip.maxY
        let visibleBottom = height - clip.minY  // top-left coordinates
        let rows = ProbeFrames.frames.filter { $0.key.hasPrefix("row-") }.sorted { $0.value.minY < $1.value.minY }
        for (key, frame) in rows {
            out +=
                "  \(key) y=\(frame.minY)..\(frame.maxY) visible=\(frame.minY >= visibleTop - 0.5 && frame.maxY <= visibleBottom + 0.5)\n"
        }
        out += "  clip (top-left) y=\(visibleTop)..\(visibleBottom)\n"
        return out
    }

    static var started = false

    /// Posts a key press to the app, as the keyboard would.
    static func press(_ window: NSWindow, _ characters: String, keyCode: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard
                let event = NSEvent.keyEvent(
                    with: type,
                    location: .zero,
                    modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    characters: characters,
                    charactersIgnoringModifiers: characters,
                    isARepeat: false,
                    keyCode: keyCode
                )
            else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// Command-B through the main menu's key equivalents, which works while another app is active.
    static func toggleSidebar(_ window: NSWindow) {
        menuKey(window, "b", keyCode: 11, .command)
    }

    static func menuKey(_ window: NSWindow, _ characters: String, keyCode: UInt16, _ flags: NSEvent.ModifierFlags) {
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false,
                keyCode: keyCode
            )
        else { return }
        _ = NSApp.mainMenu?.performKeyEquivalent(with: event)
    }

    /// Command-Shift-E with the sidebar hidden, then Command-. twice.
    static func sidebarKeys(_ view: NSView) async -> String {
        guard let window = view.window else { return "" }
        var out = "== SIDEBAR KEYS (keyWindow=\(NSApp.keyWindow === window))\n"
        let pause = { try? await Task.sleep(for: .milliseconds(700)) }
        toggleSidebar(window)
        await pause()
        out += "  Cmd-B: " + focusLine(window) + "\n"
        menuKey(window, "e", keyCode: 14, [.command, .shift])
        await pause()
        out += "  Cmd-Shift-E while hidden: " + focusLine(window) + "\n"
        menuKey(window, ".", keyCode: 47, .command)
        await pause()
        out += "  Cmd-.: " + focusLine(window) + "\n"
        menuKey(window, ".", keyCode: 47, .command)
        await pause()
        out += "  Cmd-. again: " + focusLine(window) + "\n"
        return out
    }

    /// The tab bar's left edge, the first tab's left edge and `plus`, each frame for 1.2 s after a toggle.
    static func timeline(_ view: NSView, title: String) async -> String {
        guard let window = view.window else { return "\(title): no window\n" }
        var out =
            "== TIMELINE \(title) (t ms, bar.minX, firstTab.minX, inset = firstTab - bar - 6, plus.minX..maxX, bar.maxX)\n"
        let start = CACurrentMediaTime()
        toggleSidebar(window)
        var last = ""
        while CACurrentMediaTime() - start < 1.2 {
            let f = ProbeFrames.frames
            let bar = f["bar"] ?? .zero
            let first = f.filter { $0.key.hasPrefix("tab-") }.map(\.value.minX).min() ?? -1
            let plus = f["plus"] ?? .zero
            let line = String(
                format: "%.1f, %.1f, %.1f, %.1f..%.1f, %.1f",
                bar.minX,
                first,
                first - bar.minX - 6,
                plus.minX,
                plus.maxX,
                bar.maxX
            )
            if line != last {
                out += String(format: "  %4.0f, ", (CACurrentMediaTime() - start) * 1000) + line + "\n"
                last = line
            }
            try? await Task.sleep(for: .milliseconds(4))
        }
        return out
    }

    /// The focused control after Command-Shift-E, then after each Tab, then after each Shift-Tab.
    static func focusLoop(_ view: NSView) async -> String {
        guard let window = view.window else { return "FOCUS: no window\n" }
        var out = "== VIEW MENU\n"
        if let view = NSApp.mainMenu?.items.first(where: { $0.title == "View" })?.submenu {
            for item in view.items where !item.isSeparatorItem {
                out += "  \(item.title) [\(item.keyEquivalentModifierMask.rawValue >> 16):\(item.keyEquivalent)]\n"
            }
        }
        out +=
            "== FOCUS (keyWindow=\(NSApp.keyWindow === window) fullKeyboardAccess=\(NSApp.isFullKeyboardAccessEnabled))\n"
        press(window, "e", keyCode: 14, [.command, .shift])
        try? await Task.sleep(for: .milliseconds(600))
        out += "  start: " + focusLine(window) + "\n"
        for step in 1...14 {
            press(window, "\t", keyCode: 48)
            try? await Task.sleep(for: .milliseconds(250))
            out += "  Tab \(step): " + focusLine(window) + "\n"
        }
        for step in 1...14 {
            press(window, "\u{19}", keyCode: 48, .shift)
            try? await Task.sleep(for: .milliseconds(250))
            out += "  Shift-Tab \(step): " + focusLine(window) + "\n"
        }
        return out
    }

    /// Return on a focused tab, Space on `plus` and on the checkbox, Command-W on a focused tab.
    static func actions(_ view: NSView) async -> String {
        guard let window = view.window, let model = AppDelegate.model else { return "ACTIONS: none\n" }
        var out = "== ACTIONS\n"
        func step(_ name: String, _ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) async {
            press(window, chars, keyCode: code, flags)
            try? await Task.sleep(for: .milliseconds(400))
            let draft = model.activeTab.map { model.draft(for: $0.id).createWorktree }
            out +=
                "  \(name): tabs=\(model.store.selectedProject?.tabs.count ?? 0) worktreeBox=\(draft.map { "\($0)" } ?? "-") closeAlert=\(model.closeAlert != nil) "
                + focusLine(window) + "\n"
        }
        await step("Cmd-Shift-E", "e", 14, [.command, .shift])
        await step("Tab (New Project)", "\t", 48)
        await step("Tab (first tab)", "\t", 48)
        await step("Return", "\r", 36)
        let count = model.store.selectedProject?.tabs.count ?? 0
        for _ in 0..<count { await step("Tab", "\t", 48) }  // to plus
        await step("Space on plus", " ", 49)
        await step("Tab (prompt to checkbox)", "\t", 48)
        await step("Space on checkbox", " ", 49)
        await step("Cmd-Shift-E", "e", 14, [.command, .shift])
        await step("Tab (New Project)", "\t", 48)
        await step("Tab (first tab)", "\t", 48)
        await step("Delete on focused first tab", "\u{7F}", 51)
        if model.closeAlert != nil { model.closeAlert = nil }
        await step("Tab (second tab)", "\t", 48)
        await step("Cmd-W on focused tab", "w", 13, .command)
        return out
    }

    /// `-probeClose xmark|cmdw|menu|delete`: closes the first tab that way,
    /// confirms the S11 alert if it shows, and logs the alert and the tabs.
    static func close(_ how: String, _ window: NSWindow, _ model: AppModel) async -> String {
        let names = { model.store.selectedProject?.tabs.map { $0.isNewWork ? "New tab" : $0.name } ?? [] }
        guard let first = model.store.selectedProject?.tabs.first else { return "no tab\n" }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(500))
        var out = "== CLOSE via \(how); active=\(NSApp.isActive) key=\(window.isKeyWindow); tabs before: \(names())\n"
        switch how {
        case "xmark":
            let frame = ProbeFrames.frames["close-\(first.name)"] ?? .zero
            out +=
                "xmark frame=\(frame) hit=\(window.contentView?.hitTest(CGPoint(x: frame.midX, y: (window.contentView?.bounds.height ?? 0) - frame.midY)).map { "\(type(of: $0))" } ?? "nil")\n"
            click(window, at: CGPoint(x: frame.midX, y: frame.midY))
        case "cmdw":
            model.select(tabID: first.id)
            try? await Task.sleep(for: .milliseconds(400))
            menuKey(window, "w", keyCode: 13, .command)
        case "menu":
            model.select(tabID: first.id)
            try? await Task.sleep(for: .milliseconds(400))
            let item = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first { $0.title == "Close Tab" }
            out += "menu item enabled=\(item?.isEnabled ?? false)\n"
            if let item, let menu = item.menu { menu.performActionForItem(at: menu.index(of: item)) }
        case "delete":
            model.tabBarFocusRequested = true
            try? await Task.sleep(for: .milliseconds(400))
            out += "focusedTab=\(model.focusedTabID == first.id)\n"
            press(window, "\u{7F}", keyCode: 51)
        default: break
        }
        try? await Task.sleep(for: .milliseconds(800))
        out +=
            "closeAlert=\(model.closeAlert != nil) sheet=\(window.attachedSheet.map { "\(type(of: $0))" } ?? "none") tabs=\(names())\n"
        out +=
            "windows: "
            + NSApp.windows.map { "\(type(of: $0)) visible=\($0.isVisible) sheet=\($0.isSheet)" }.joined(
                separator: "; "
            ) + " modal=\(NSApp.modalWindow.map { "\(type(of: $0))" } ?? "none") active=\(NSApp.isActive)\n"
        if let sheet = window.attachedSheet {
            out += "sheet buttons=\(sheet.contentView.map { buttons(in: $0) } ?? [])\n"
            sheet.defaultButtonCell?.performClick(nil)
            try? await Task.sleep(for: .milliseconds(800))
        }
        out += "after: closeAlert=\(model.closeAlert != nil) sheet=\(window.attachedSheet != nil) tabs=\(names())\n"
        return out
    }

    static func buttons(in view: NSView) -> [String] {
        (view as? NSButton).map { [$0.title] } ?? view.subviews.flatMap(buttons)
    }

    /// `-probeEdit YES` (rule 11): the Edit menu's shortcuts, then its items, on
    /// whatever has the keyboard: a text field (S2's prompt, S10's rename field)
    /// or a terminal (S7). The user's clipboard is put back afterwards.
    static func edit(_ window: NSWindow) async -> String {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(600))
        let board = NSPasteboard.general
        let saved = board.string(forType: .string)
        defer {
            board.clearContents()
            if let saved { board.setString(saved, forType: .string) }
        }
        var out =
            "== EDIT active=\(NSApp.isActive) key=\(window.isKeyWindow) responder=\(window.firstResponder.map { "\(type(of: $0))" } ?? "nil")\n"
        let state = {
            let text = window.firstResponder as? NSTextView
            return text.map { "text=\"\($0.string)\" selected=\($0.selectedRange())" }
                ?? "responder=\(window.firstResponder.map { "\(type(of: $0))" } ?? "nil")"
        }
        let clip = { "clipboard=\"\((board.string(forType: .string) ?? "").prefix(60))\"" }
        func key(_ name: String, _ c: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = .command) async {
            // Posted as the keyboard would, through the window and the menu.
            press(window, c, keyCode: code, flags)
            try? await Task.sleep(for: .milliseconds(400))
            out += "\(name): \(state()) \(clip())\n"
        }
        func item(_ name: String, _ action: Selector) async {
            let edit = NSApp.mainMenu?.items.compactMap(\.submenu).first {
                $0.items.contains { $0.action == #selector(NSText.copy(_:)) }
            }
            guard let edit, let index = edit.items.firstIndex(where: { $0.action == action }) else {
                out += "menu \(name): no item\n"
                return
            }
            edit.update()
            let enabled = edit.items[index].isEnabled
            if enabled { edit.performActionForItem(at: index) }
            try? await Task.sleep(for: .milliseconds(300))
            out += "menu \(name) enabled=\(enabled): \(state()) \(clip())\n"
        }
        board.clearContents()
        board.setString("pasted", forType: .string)
        out += "start: \(state()) \(clip())\n"
        if window.firstResponder is NSTextView {
            await key("Cmd-A", "a", 0)
            await key("Cmd-C", "c", 8)
            await key("Cmd-X", "x", 7)
            await key("Cmd-Z", "z", 6)
            await key("Shift-Cmd-Z", "Z", 6, [.command, .shift])
            await key("Cmd-V", "v", 9)
            await item("Select All", #selector(NSText.selectAll(_:)))
            await item("Cut", #selector(NSText.cut(_:)))
            await item("Undo", Selector(("undo:")))
            await item("Redo", Selector(("redo:")))
            await item("Paste", #selector(NSText.paste(_:)))
            await item("Select All", #selector(NSText.selectAll(_:)))
            await item("Copy", #selector(NSText.copy(_:)))
            await item("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)))
            await item("Delete", #selector(NSText.delete(_:)))
        } else {
            out +=
                "paste target: \(NSApp.target(forAction: #selector(NSText.paste(_:))).map { "\(type(of: $0))" } ?? "nil")\n"
            await key("Cmd-A", "a", 0)
            await key("Cmd-C", "c", 8)
            board.clearContents()
            board.setString("echo pasted-into-terminal", forType: .string)
            await key("Cmd-V", "v", 9)
            if let surface = window.firstResponder as? TerminalSurface, let ghostty = surface.ghosttySurface {
                await item("Select All", #selector(NSText.selectAll(_:)))
                await item("Copy", #selector(NSText.copy(_:)))
                out += "terminal has selection=\(ghostty_surface_has_selection(ghostty))\n"
            }
        }
        out +=
            "menu Edit items: "
            + (NSApp.mainMenu?.items.compactMap(\.submenu).first {
                $0.items.contains { $0.action == #selector(NSText.copy(_:)) }
            }?
            .items.filter { !$0.isHidden && !$0.isAlternate }.map {
                $0.isSeparatorItem
                    ? "|"
                    : $0.title + ($0.submenu.map { " [" + $0.items.map(\.title).joined(separator: "/") + "]" } ?? "")
            }.joined(separator: ", ") ?? "-") + "\n"
        return out
    }

    /// Posts a click at a point in SwiftUI's global (top-left) coordinates.
    static func click(_ window: NSWindow, at point: CGPoint) {
        let height = window.contentView?.bounds.height ?? 0
        let base = CGPoint(x: point.x, y: height - point.y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard
                let event = NSEvent.mouseEvent(
                    with: type,
                    location: base,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: 1,
                    pressure: 1
                )
            else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// Decision 45 and 46: a click on the checkbox, then on the empty sidebar;
    /// then a project rename typed, saved with Return, cancelled with Escape, and emptied.
    static func clicksAndRename(_ view: NSView) async -> String {
        guard let window = view.window, let model = AppDelegate.model else { return "CLICKS: none\n" }
        var out = "== CLICKS (keyWindow=\(NSApp.keyWindow === window))\n"
        let pause = { try? await Task.sleep(for: .milliseconds(500)) }
        let box = { model.activeTab.map { "\(model.draft(for: $0.id).createWorktree)" } ?? "-" }
        out += "  start: box=\(box()) " + focusLine(window) + "\n"
        if let checkbox = ProbeFrames.frames["checkbox"] {
            click(window, at: CGPoint(x: checkbox.minX + 7, y: checkbox.midY))
            await pause()
            out += "  click checkbox: box=\(box()) " + focusLine(window) + "\n"
        }
        click(window, at: CGPoint(x: 100, y: (window.contentView?.bounds.height ?? 0) - 40))
        await pause()
        out += "  click empty sidebar: " + focusLine(window) + "\n"
        press(window, "\t", keyCode: 48)
        await pause()
        out += "  Tab: " + focusLine(window) + "\n"

        guard let id = model.store.selectedProjectID else { return out }
        let name = { model.store.projects.first { $0.id == id }?.name ?? "-" }
        let type = { (text: String) in for c in text { press(window, String(c), keyCode: c == " " ? 49 : 7) } }
        model.beginRename(projectID: id)
        await pause()
        out += "  rename: field=\(focusLine(window))\n"
        type(" x y")
        press(window, "\r", keyCode: 36)
        await pause()
        out +=
            "  typed ' x y' + Return: name=\(name()) renaming=\(model.renamingProjectID != nil) selected=\(model.store.selectedProjectID == id)\n"
        model.beginRename(projectID: id)
        await pause()
        type("zz")
        press(window, "\u{1B}", keyCode: 53)
        await pause()
        out += "  typed 'zz' + Escape: name=\(name()) renaming=\(model.renamingProjectID != nil)\n"
        model.beginRename(projectID: id)
        await pause()
        for _ in 0..<40 { press(window, "\u{7F}", keyCode: 51) }
        press(window, "\r", keyCode: 36)
        await pause()
        out +=
            "  emptied + Return: name=\(name()) custom=\(model.store.projects.first { $0.id == id }?.customName ?? "nil")\n"
        return out
    }

    /// Decision 53: a click on an empty area ends a rename (saved) or the
    /// prompt's edit (text kept); a click into the terminal or on a control
    /// acts there. Logs the first responder and the stored name around each click.
    static func endEditing(_ view: NSView) async -> String {
        guard let window = view.window, let model = AppDelegate.model,
            let projectID = model.store.selectedProjectID,
            let tabs = model.store.selectedProject?.tabs, tabs.count > 1,
            let tabID = model.store.selectedProject?.selectedTabID,
            let other = tabs.first(where: { $0.id != tabID })
        else { return "END EDITING: none\n" }
        var out = "== END EDITING (keyWindow=\(NSApp.keyWindow === window))\n"
        let pause = { try? await Task.sleep(for: .milliseconds(600)) }
        let height = window.contentView?.bounds.height ?? 0
        let width = window.contentView?.bounds.width ?? 0
        let emptySidebar = CGPoint(x: 100, y: height - 40)
        let terminal = CGPoint(x: width * 0.6, y: height * 0.6)
        let tabName = { model.store.allTabs.first { $0.id == tabID }?.name ?? "-" }
        let projectName = { model.store.projects.first { $0.id == projectID }?.name ?? "-" }
        let responder = { focusLine(window).components(separatedBy: " model=")[0] }
        let type = { (text: String) in for c in text { press(window, String(c), keyCode: 0) } }
        let empty = { for _ in 0..<60 { press(window, "\u{7F}", keyCode: 51) } }
        func run(
            _ title: String,
            name: () -> String,
            begin: () -> Void,
            edit: () -> Void,
            finish: () -> Void,
            state: () -> String = { "" }
        ) async {
            begin()
            await pause()
            out += "  \(title)\n    begun:  responder=\(responder()) name=\(name()) \(state())\n"
            edit()
            await pause()
            out += "    before: responder=\(responder()) name=\(name()) \(state())\n"
            finish()
            await pause()
            out += "    after:  responder=\(responder()) name=\(name()) \(state())\n"
        }
        let renaming = {
            "renamingTab=\(model.renamingTabID != nil) renamingProject=\(model.renamingProjectID != nil) selected=\(model.activeTab?.name ?? "-")"
        }
        let clickEmpty = { click(window, at: emptySidebar) }

        await run(
            "tab rename, typed 'v4', click empty sidebar",
            name: tabName,
            begin: { model.beginRename(tabID: tabID) },
            edit: { type("v4") },
            finish: clickEmpty,
            state: renaming
        )
        await run(
            "tab rename, typed 'R', Return",
            name: tabName,
            begin: { model.beginRename(tabID: tabID) },
            edit: { type("R") },
            finish: { press(window, "\r", keyCode: 36) },
            state: renaming
        )
        await run(
            "tab rename, emptied, click empty sidebar",
            name: tabName,
            begin: { model.beginRename(tabID: tabID) },
            edit: empty,
            finish: clickEmpty,
            state: renaming
        )
        await run(
            "tab rename, typed 'zz', Escape",
            name: tabName,
            begin: { model.beginRename(tabID: tabID) },
            edit: { type("zz") },
            finish: { press(window, "\u{1B}", keyCode: 53) },
            state: renaming
        )
        await run(
            "project rename, typed ' v4', click empty sidebar",
            name: projectName,
            begin: { model.beginRename(projectID: projectID) },
            edit: { type(" v4") },
            finish: clickEmpty,
            state: renaming
        )
        await run(
            "project rename, emptied, click empty sidebar",
            name: projectName,
            begin: { model.beginRename(projectID: projectID) },
            edit: empty,
            finish: clickEmpty,
            state: renaming
        )
        await run(
            "project rename, typed 'zz', Escape",
            name: projectName,
            begin: { model.beginRename(projectID: projectID) },
            edit: { type("zz") },
            finish: { press(window, "\u{1B}", keyCode: 53) },
            state: renaming
        )
        await run(
            "tab rename, typed 'T', click into the terminal",
            name: tabName,
            begin: { model.beginRename(tabID: tabID) },
            edit: { type("T") },
            finish: { click(window, at: terminal) },
            state: renaming
        )
        if let otherFrame = ProbeFrames.frames["tab-\(other.id.uuidString.prefix(4))"] {
            await run(
                "tab rename, typed 'O', click another tab",
                name: tabName,
                begin: { model.beginRename(tabID: tabID) },
                edit: { type("O") },
                finish: { click(window, at: CGPoint(x: otherFrame.midX, y: otherFrame.midY)) },
                state: renaming
            )
        }

        // The prompt, on a new-work tab.
        model.addTab()
        await pause()
        guard let newID = model.activeTab?.id else { return out }
        let prompt = { "prompt=\"\(model.draft(for: newID).prompt)\" box=\(model.draft(for: newID).createWorktree)" }
        let page = CGPoint(x: width - 60, y: height - 60)
        await run(
            "prompt, typed 'hello', click empty page",
            name: { "-" },
            begin: {},
            edit: { type("hello") },
            finish: { click(window, at: page) },
            state: prompt
        )
        if let box = ProbeFrames.frames["prompt"] {
            let padding = CGPoint(x: box.midX, y: box.maxY - 8)
            await run(
                "prompt unfocused, click the box's padding",
                name: { "-" },
                begin: {},
                edit: {},
                finish: { click(window, at: padding) },
                state: prompt
            )
            await run(
                "prompt focused, click the box's padding again",
                name: { "-" },
                begin: {},
                edit: {},
                finish: { click(window, at: padding) },
                state: prompt
            )
        }
        if let checkbox = ProbeFrames.frames["checkbox"] {
            await run(
                "prompt focused, click the checkbox",
                name: { "-" },
                begin: {},
                edit: {},
                finish: { click(window, at: CGPoint(x: checkbox.minX + 7, y: checkbox.midY)) },
                state: prompt
            )
        }
        return out
    }

    /// Decision 49: the frames of a tab and a project row, and of their names,
    /// before, during, while typing, and after a rename.
    static func renameFrames(_ view: NSView) async -> String {
        guard let window = view.window, let model = AppDelegate.model,
            let project = model.store.selectedProject,
            let tab = project.tabs.first(where: { !$0.isNewWork })
        else { return "RENAME: none\n" }
        var out = "== RENAME FRAMES (keyWindow=\(NSApp.keyWindow === window))\n"
        let pause = { try? await Task.sleep(for: .milliseconds(600)) }
        func frames(_ keys: [String]) -> String {
            keys.map { key in "\(key)=\(ProbeFrames.frames.first { $0.key == key }.map { "\($0.value)" } ?? "-")" }
                .joined(separator: " ")
        }
        let tabKeys = ["tab-\(tab.id.uuidString.prefix(4))", "title-\(tab.id.uuidString.prefix(4))", "bar"]
        let rowKeys = ["row-\(project.id.uuidString.prefix(4))", "project-\(project.id.uuidString.prefix(4))"]
        let type = { for c in "abc" { press(window, String(c), keyCode: 0) } }
        for (name, keys, begin, end) in [
            ("tab", tabKeys, { model.beginRename(tabID: tab.id) }, { model.cancelRename() }),
            ("project", rowKeys, { model.beginRename(projectID: project.id) }, { model.cancelProjectRename() }),
        ] as [(String, [String], () -> Void, () -> Void)] {
            await pause()
            out += "  \(name) before:  " + frames(keys) + "\n"
            begin()
            await pause()
            out += "  \(name) editing: " + frames(keys) + " responder=\(focusLine(window).prefix(40))\n"
            type()
            await pause()
            out += "  \(name) typed:   " + frames(keys) + "\n"
            press(window, "\u{1B}", keyCode: 53)
            await pause()
            end()
            await pause()
            out += "  \(name) after:   " + frames(keys) + "\n"
        }
        return out
    }

    static func focusLine(_ window: NSWindow) -> String {
        var s = window.firstResponder.map { "\(type(of: $0))" } ?? "nil"
        if let v = window.firstResponder as? NSView { s += " frame=\(v.convert(v.bounds, to: nil))" }
        if let text = window.firstResponder as? NSText { s += " text=\"\(text.string.prefix(20))\"" }
        if let model = AppDelegate.model { s += " model=\(model.focusProbe)" }
        return s
    }

    static func report(_ view: NSView, title: String) -> String {
        guard let window = view.window, let frameView = window.contentView?.superview else {
            return "\(title): no window\n"
        }
        let bar = view.convert(view.bounds, to: nil)  // window base coordinates
        var out =
            "== \(title)\nwindow=\(window.frame.size) styleMask=\(window.styleMask.rawValue) titlebarAppearsTransparent=\(window.titlebarAppearsTransparent) titleVisibility=\(window.titleVisibility.rawValue) toolbar=\(window.toolbar.map { "\($0.isVisible)" } ?? "nil") bar(window base)=\(bar)\n"
        if let zoom = window.standardWindowButton(.zoomButton) {
            out += "zoomButton(window base)=\(zoom.convert(zoom.bounds, to: nil))\n"
        }
        out +=
            "frames(top-left window coords):\n"
            + ProbeFrames.frames.sorted { $0.key < $1.key }.map { "  \($0.key)=\($0.value)" }.joined(separator: "\n")
            + "\n"

        out += "-- frame view subtree over the bar (z-order: later = in front)\n"
        dump(frameView, bar: bar, depth: 0, into: &out)

        out += "-- chain from the probe view up to the frame view\n"
        var v: NSView? = view
        while let c = v {
            out += "  " + describe(c) + "\n"
            if c === frameView { break }
            v = c.superview
        }

        out += "-- layer tree of the frame view over the bar\n"
        if let layer = frameView.layer { dumpLayer(layer, window: window, bar: bar, depth: 0, count: 0, into: &out) }

        // Offscreen renders.
        var hosting: NSView? = view.superview
        while let h = hosting, !String(describing: type(of: h)).contains("HostingView") { hosting = h.superview }
        out += "-- pixels\n"
        let topLeft = { (r: CGRect) -> CGRect in
            // SwiftUI global (top-left of the window's content view) to window base.
            let height = window.contentView?.bounds.height ?? 0
            return CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height)
        }
        let targets = ProbeFrames.frames.filter { $0.key.hasPrefix("title-") || $0.key == "plus" }.sorted {
            $0.key < $1.key
        }
        for (name, target) in [
            ("hosting " + (hosting.map { String(describing: type(of: $0)) } ?? "nil"), hosting),
            ("frameView", frameView as NSView?),
        ] {
            guard let target else {
                out += "  \(name): none\n"
                continue
            }
            let rect = target.convert(bar, from: nil)
            guard let rep = target.bitmapImageRepForCachingDisplay(in: rect) else {
                out += "  \(name): no rep\n"
                continue
            }
            target.cacheDisplay(in: rect, to: rep)
            let scale = CGFloat(rep.pixelsWide) / max(rect.width, 1)
            // The bar's background: the empty right end of the row.
            let bgPoint = CGPoint(x: bar.maxX - 12, y: bar.midY)
            let bg = sample(rep, at: bgPoint, bar: bar, scale: scale)
            out += "  \(name): rect=\(rect) px=\(rep.pixelsWide)x\(rep.pixelsHigh) bg=\(fmt(bg))\n"
            for (key, frame) in targets {
                let r = topLeft(frame)
                // The largest difference from the background over a box at the centre.
                let box = CGRect(x: r.midX - min(r.width, 40) / 2, y: r.midY - 4, width: min(r.width, 40), height: 8)
                var maxDiff: CGFloat = 0
                var differing = 0
                var total = 0
                var x = box.minX
                while x < box.maxX {
                    var y = box.minY
                    while y < box.maxY {
                        if let c = sample(rep, at: CGPoint(x: x, y: y), bar: bar, scale: scale), let bg {
                            let d = zip(c, bg).map { abs($0 - $1) }.max() ?? 0
                            maxDiff = max(maxDiff, d)
                            total += 1
                            if d > 0.1 { differing += 1 }
                        }
                        y += 1 / scale
                    }
                    x += 1 / scale
                }
                let centre = sample(rep, at: CGPoint(x: r.midX, y: r.midY), bar: bar, scale: scale)
                out +=
                    "    \(key) centre=\(fmt(centre)) maxDiff=\(String(format: "%.3f", maxDiff)) differing=\(differing)/\(total) drawn=\(differing > 0 ? "YES" : "NO")\n"
            }
        }
        return out
    }

    /// RGBA at a point in window base coordinates, from a render of `bar`.
    static func sample(_ rep: NSBitmapImageRep, at p: CGPoint, bar: CGRect, scale: CGFloat) -> [CGFloat]? {
        let px = Int((p.x - bar.minX) * scale)
        let py = Int((bar.maxY - p.y) * scale)  // rows run from the top
        guard px >= 0, py >= 0, px < rep.pixelsWide, py < rep.pixelsHigh,
            let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB)
        else { return nil }
        return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
    }

    static func fmt(_ c: [CGFloat]?) -> String {
        c.map { "(" + $0.map { String(format: "%.2f", $0) }.joined(separator: ",") + ")" } ?? "nil"
    }

    static func describe(_ v: NSView) -> String {
        let f = v.convert(v.bounds, to: nil)
        let l = v.layer
        return
            "\(type(of: v)) frame=\(f) hidden=\(v.isHidden) alpha=\(v.alphaValue) wantsLayer=\(v.wantsLayer) clips=\(v.clipsToBounds) layer=\(l.map { "\(type(of: $0)) opacity=\($0.opacity) masks=\($0.masksToBounds) z=\($0.zPosition) bounds=\($0.bounds) hidden=\($0.isHidden) bg=\($0.backgroundColor != nil)" } ?? "nil")"
    }

    static func dump(_ v: NSView, bar: CGRect, depth: Int, into out: inout String) {
        let f = v.convert(v.bounds, to: nil)
        guard depth == 0 || f.intersects(bar) else { return }
        out +=
            String(repeating: "  ", count: depth + 1) + describe(v) + (f.intersects(bar) ? " OVERLAPS-BAR" : "") + "\n"
        guard depth < 14 else { return }
        for s in v.subviews { dump(s, bar: bar, depth: depth + 1, into: &out) }
    }

    @discardableResult
    static func dumpLayer(
        _ l: CALayer,
        window: NSWindow,
        bar: CGRect,
        depth: Int,
        count: Int,
        into out: inout String
    ) -> Int {
        guard let root = window.contentView?.superview?.layer else { return count }
        let f = l.convert(l.bounds, to: root)
        // The frame view's layer is not flipped; its frame is window base coordinates.
        guard depth == 0 || f.intersects(bar), count < 400 else { return count }
        out +=
            String(repeating: "  ", count: depth + 1)
            + "\(type(of: l)) name=\(l.name ?? "-") delegate=\(l.delegate.map { "\(type(of: $0))" } ?? "-") frame=\(f) opacity=\(l.opacity) hidden=\(l.isHidden) masks=\(l.masksToBounds) z=\(l.zPosition) bg=\(l.backgroundColor.map { "\($0.components ?? [])" } ?? "-") contents=\(l.contents != nil) filters=\((l.filters?.count ?? 0) + (l.backgroundFilters?.count ?? 0)) compositing=\(l.compositingFilter.map { "\($0)" } ?? "-") mask=\(l.mask != nil)\n"
        var n = count + 1
        guard depth < 30 else { return n }
        for s in l.sublayers ?? [] {
            n = dumpLayer(s, window: window, bar: bar, depth: depth + 1, count: n, into: &out)
        }
        return n
    }
}
#else
extension View { func probeFrame(_ name: String) -> some View { self } }
#endif
