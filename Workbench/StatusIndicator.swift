import AppKit
import QuartzCore
import SwiftUI

/// A tab's agent status, before its name (spec "Tab status"): a turning
/// green arc (A1), a solid grey ring (A2) or a solid blue dot (A3), each
/// filling one 10 pt box, the arc and the ring with one line width. The
/// shapes are drawn, not icons (feasibility 6). With Reduce Motion the arc
/// stays still (A5), a partial ring that still differs from the full ring.
struct StatusIndicator: View {
    let activity: AgentActivity
    let agent: AgentIdentity
    /// When the agent became busy: where the arc's turn starts.
    let since: Date
    /// A Debug fixture shows A5 without the system setting.
    var forcesStill = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        shape
            .frame(width: Theme.Size.statusBox, height: Theme.Size.statusBox)
            .help(tooltip)
            .accessibilityElement()
            .accessibilityLabel(label)
    }

    @ViewBuilder
    private var shape: some View {
        switch activity {
        case .working:
            WorkingArc(since: since, turns: !(reduceMotion || forcesStill))
        case .yourTurn:
            // Grey: green means only working.
            Circle().strokeBorder(Theme.Palette.muted, lineWidth: Theme.Size.statusLine)
        case .needsYou:
            Circle().fill(Theme.Palette.needsYou)
        }
    }

    private var tooltip: String {
        switch activity {
        case .working: L10n.statusWorkingTip
        case .yourTurn: L10n.statusYourTurnTip
        case .needsYou: L10n.statusNeedsYouTip
        }
    }

    private var label: String {
        switch activity {
        case .working: L10n.statusWorkingLabel(agent.displayName)
        case .yourTurn: L10n.statusYourTurnLabel(agent.displayName)
        case .needsYou: L10n.statusNeedsYouLabel(agent.displayName)
        }
    }
}

/// One quarter of a faint green ring, turning once every 800 ms. Core
/// Animation turns it in the render server, so several working tabs cost the
/// app no work per frame (feasibility 6). The turn's phase comes from
/// `since`, so the arcs of several tabs turn out of step.
private struct WorkingArc: NSViewRepresentable {
    let since: Date
    let turns: Bool

    func makeNSView(context: Context) -> ArcView { ArcView() }

    func updateNSView(_ view: ArcView, context: Context) {
        view.configure(since: since, turns: turns)
    }
}

private final class ArcView: NSView {
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private var since = Date.now
    private var turns = true
    private static let turnKey = "turn"

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for shape in [track, arc] {
            shape.fillColor = nil
            shape.lineWidth = Theme.Size.statusLine
            layer?.addSublayer(shape)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func configure(since: Date, turns: Bool) {
        guard since != self.since || turns != self.turns else { return }
        self.since = since
        self.turns = turns
        restartTurn()
    }

    override var wantsUpdateLayer: Bool { true }

    /// The system green follows light, dark and Increase Contrast.
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            track.strokeColor = Theme.Palette.agentColor.withAlphaComponent(Theme.Fill.statusTrack).cgColor
            arc.strokeColor = Theme.Palette.agentColor.cgColor
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // The ring sits inside the box: its centre line is half a line in.
        let rect = bounds.insetBy(dx: Theme.Size.statusLine / 2, dy: Theme.Size.statusLine / 2)
        track.frame = bounds
        arc.frame = bounds
        track.path = CGPath(ellipseIn: rect, transform: nil)
        // The top quarter, as the concept's `border-top`, centred on twelve o'clock.
        let arcPath = CGMutablePath()
        arcPath.addArc(
            center: CGPoint(x: bounds.midX, y: bounds.midY),
            radius: rect.width / 2,
            startAngle: .pi * 3 / 4,
            endAngle: .pi / 4,
            clockwise: true
        )
        arc.path = arcPath
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        restartTurn()
    }

    private func restartTurn() {
        arc.removeAnimation(forKey: Self.turnKey)
        guard turns, window != nil else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        // Clockwise: the layer's y axis points up.
        turn.fromValue = 0
        turn.toValue = -2 * Double.pi
        turn.duration = Theme.Motion.workingTurn
        turn.repeatCount = .infinity
        turn.timeOffset = Date.now.timeIntervalSince(since).truncatingRemainder(dividingBy: Theme.Motion.workingTurn)
        arc.add(turn, forKey: Self.turnKey)
    }
}
