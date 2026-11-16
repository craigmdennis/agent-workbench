import SwiftUI
import AppKit

#if DEBUG
/// Debug only: frames of the tab bar's parts in window coordinates (top left).
@MainActor enum ProbeFrames { static var frames: [String: CGRect] = [:] }

extension View {
    func probeFrame(_ name: String) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ProbeFrames.frames[name] = $0 }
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
            let launch = "== AT LAUNCH (keyWindow=\(NSApp.keyWindow === view.window)): " + (view.window.map(Probe.focusLine) ?? "-") + "\n"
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
        return "focusedTab=\(tab.map { $0.isNewWork && $0.name.isEmpty ? "New tab" : $0.name } ?? "-") selected=\(activeTab?.name ?? "-") sidebarVisible=\(sidebarVisible)"
    }
}

@MainActor private enum Probe {
    static var started = false

    /// Posts a key press to the app, as the keyboard would.
    static func press(_ window: NSWindow, _ characters: String, keyCode: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil,
                                               characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: keyCode) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// Command-B through the main menu's key equivalents, which works while another app is active.
    static func toggleSidebar(_ window: NSWindow) {
        menuKey(window, "b", keyCode: 11, .command)
    }

    static func menuKey(_ window: NSWindow, _ characters: String, keyCode: UInt16, _ flags: NSEvent.ModifierFlags) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           characters: characters, charactersIgnoringModifiers: characters,
                                           isARepeat: false, keyCode: keyCode) else { return }
        _ = NSApp.mainMenu?.performKeyEquivalent(with: event)
    }

    /// Command-Shift-E with the sidebar hidden, then Command-. twice.
    static func sidebarKeys(_ view: NSView) async -> String {
        guard let window = view.window else { return "" }
        var out = "== SIDEBAR KEYS (keyWindow=\(NSApp.keyWindow === window))\n"
        let pause = { try? await Task.sleep(for: .milliseconds(700)) }
        toggleSidebar(window); await pause()
        out += "  Cmd-B: " + focusLine(window) + "\n"
        menuKey(window, "e", keyCode: 14, [.command, .shift]); await pause()
        out += "  Cmd-Shift-E while hidden: " + focusLine(window) + "\n"
        menuKey(window, ".", keyCode: 47, .command); await pause()
        out += "  Cmd-.: " + focusLine(window) + "\n"
        menuKey(window, ".", keyCode: 47, .command); await pause()
        out += "  Cmd-. again: " + focusLine(window) + "\n"
        return out
    }

    /// The tab bar's left edge, the first tab's left edge and `plus`, each frame for 1.2 s after a toggle.
    static func timeline(_ view: NSView, title: String) async -> String {
        guard let window = view.window else { return "\(title): no window\n" }
        var out = "== TIMELINE \(title) (t ms, bar.minX, firstTab.minX, inset = firstTab - bar - 6, plus.minX..maxX, bar.maxX)\n"
        let start = CACurrentMediaTime()
        toggleSidebar(window)
        var last = ""
        while CACurrentMediaTime() - start < 1.2 {
            let f = ProbeFrames.frames
            let bar = f["bar"] ?? .zero
            let first = f.filter { $0.key.hasPrefix("tab-") }.map(\.value.minX).min() ?? -1
            let plus = f["plus"] ?? .zero
            let line = String(format: "%.1f, %.1f, %.1f, %.1f..%.1f, %.1f", bar.minX, first, first - bar.minX - 6, plus.minX, plus.maxX, bar.maxX)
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
        out += "== FOCUS (keyWindow=\(NSApp.keyWindow === window) fullKeyboardAccess=\(NSApp.isFullKeyboardAccessEnabled))\n"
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
            out += "  \(name): tabs=\(model.store.selectedProject?.tabs.count ?? 0) worktreeBox=\(draft.map { "\($0)" } ?? "-") closeAlert=\(model.closeAlert != nil) " + focusLine(window) + "\n"
        }
        await step("Cmd-Shift-E", "e", 14, [.command, .shift])
        await step("Tab (New Project)", "\t", 48)
        await step("Tab (first tab)", "\t", 48)
        await step("Return", "\r", 36)
        let count = model.store.selectedProject?.tabs.count ?? 0
        for _ in 0..<count { await step("Tab", "\t", 48) }   // to plus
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

    static func focusLine(_ window: NSWindow) -> String {
        var s = window.firstResponder.map { "\(type(of: $0))" } ?? "nil"
        if let v = window.firstResponder as? NSView { s += " frame=\(v.convert(v.bounds, to: nil))" }
        if let model = AppDelegate.model { s += " model=\(model.focusProbe)" }
        return s
    }

    static func report(_ view: NSView, title: String) -> String {
        guard let window = view.window, let frameView = window.contentView?.superview else { return "\(title): no window\n" }
        let bar = view.convert(view.bounds, to: nil)          // window base coordinates
        var out = "== \(title)\nwindow=\(window.frame.size) styleMask=\(window.styleMask.rawValue) titlebarAppearsTransparent=\(window.titlebarAppearsTransparent) titleVisibility=\(window.titleVisibility.rawValue) toolbar=\(window.toolbar.map { "\($0.isVisible)" } ?? "nil") bar(window base)=\(bar)\n"
        if let zoom = window.standardWindowButton(.zoomButton) {
            out += "zoomButton(window base)=\(zoom.convert(zoom.bounds, to: nil))\n"
        }
        out += "frames(top-left window coords):\n" + ProbeFrames.frames.sorted { $0.key < $1.key }.map { "  \($0.key)=\($0.value)" }.joined(separator: "\n") + "\n"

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
        let targets = ProbeFrames.frames.filter { $0.key.hasPrefix("title-") || $0.key == "plus" }.sorted { $0.key < $1.key }
        for (name, target) in [("hosting " + (hosting.map { String(describing: type(of: $0)) } ?? "nil"), hosting), ("frameView", frameView as NSView?)] {
            guard let target else { out += "  \(name): none\n"; continue }
            let rect = target.convert(bar, from: nil)
            guard let rep = target.bitmapImageRepForCachingDisplay(in: rect) else { out += "  \(name): no rep\n"; continue }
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
                var differing = 0, total = 0
                var x = box.minX
                while x < box.maxX {
                    var y = box.minY
                    while y < box.maxY {
                        if let c = sample(rep, at: CGPoint(x: x, y: y), bar: bar, scale: scale), let bg {
                            let d = zip(c, bg).map { abs($0 - $1) }.max() ?? 0
                            maxDiff = max(maxDiff, d); total += 1
                            if d > 0.1 { differing += 1 }
                        }
                        y += 1 / scale
                    }
                    x += 1 / scale
                }
                let centre = sample(rep, at: CGPoint(x: r.midX, y: r.midY), bar: bar, scale: scale)
                out += "    \(key) centre=\(fmt(centre)) maxDiff=\(String(format: "%.3f", maxDiff)) differing=\(differing)/\(total) drawn=\(differing > 0 ? "YES" : "NO")\n"
            }
        }
        return out
    }

    /// RGBA at a point in window base coordinates, from a render of `bar`.
    static func sample(_ rep: NSBitmapImageRep, at p: CGPoint, bar: CGRect, scale: CGFloat) -> [CGFloat]? {
        let px = Int((p.x - bar.minX) * scale), py = Int((bar.maxY - p.y) * scale)   // rows run from the top
        guard px >= 0, py >= 0, px < rep.pixelsWide, py < rep.pixelsHigh,
              let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { return nil }
        return [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
    }

    static func fmt(_ c: [CGFloat]?) -> String {
        c.map { "(" + $0.map { String(format: "%.2f", $0) }.joined(separator: ",") + ")" } ?? "nil"
    }

    static func describe(_ v: NSView) -> String {
        let f = v.convert(v.bounds, to: nil)
        let l = v.layer
        return "\(type(of: v)) frame=\(f) hidden=\(v.isHidden) alpha=\(v.alphaValue) wantsLayer=\(v.wantsLayer) clips=\(v.clipsToBounds) layer=\(l.map { "\(type(of: $0)) opacity=\($0.opacity) masks=\($0.masksToBounds) z=\($0.zPosition) bounds=\($0.bounds) hidden=\($0.isHidden) bg=\($0.backgroundColor != nil)" } ?? "nil")"
    }

    static func dump(_ v: NSView, bar: CGRect, depth: Int, into out: inout String) {
        let f = v.convert(v.bounds, to: nil)
        guard depth == 0 || f.intersects(bar) else { return }
        out += String(repeating: "  ", count: depth + 1) + describe(v) + (f.intersects(bar) ? " OVERLAPS-BAR" : "") + "\n"
        guard depth < 14 else { return }
        for s in v.subviews { dump(s, bar: bar, depth: depth + 1, into: &out) }
    }

    @discardableResult
    static func dumpLayer(_ l: CALayer, window: NSWindow, bar: CGRect, depth: Int, count: Int, into out: inout String) -> Int {
        guard let root = window.contentView?.superview?.layer else { return count }
        let f = l.convert(l.bounds, to: root)
        // The frame view's layer is not flipped; its frame is window base coordinates.
        guard depth == 0 || f.intersects(bar), count < 400 else { return count }
        out += String(repeating: "  ", count: depth + 1) + "\(type(of: l)) name=\(l.name ?? "-") delegate=\(l.delegate.map { "\(type(of: $0))" } ?? "-") frame=\(f) opacity=\(l.opacity) hidden=\(l.isHidden) masks=\(l.masksToBounds) z=\(l.zPosition) bg=\(l.backgroundColor.map { "\($0.components ?? [])" } ?? "-") contents=\(l.contents != nil) filters=\((l.filters?.count ?? 0) + (l.backgroundFilters?.count ?? 0)) compositing=\(l.compositingFilter.map { "\($0)" } ?? "-") mask=\(l.mask != nil)\n"
        var n = count + 1
        guard depth < 30 else { return n }
        for s in l.sublayers ?? [] { n = dumpLayer(s, window: window, bar: bar, depth: depth + 1, count: n, into: &out) }
        return n
    }
}
#else
extension View { func probeFrame(_ name: String) -> some View { self } }
#endif
