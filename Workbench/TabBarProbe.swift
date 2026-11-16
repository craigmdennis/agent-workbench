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
/// the sidebar and writes the same again. Removed before the pull request.
struct TabBarProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        guard !Probe.started, let path = UserDefaults.standard.string(forKey: "probeLog") else { return }
        Probe.started = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            var log = Probe.report(view, title: "SIDEBAR SHOWN")
            NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                log += Probe.report(view, title: "SIDEBAR HIDDEN")
                try? log.write(toFile: path, atomically: true, encoding: .utf8)
            }
        }
    }
}

@MainActor private enum Probe {
    static var started = false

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
