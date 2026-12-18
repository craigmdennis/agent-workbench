import AppKit
import SwiftUI

/// The prompt's box on its way out when the work starts: its text travels into
/// the launch button that started the work, and the box fades behind it. The
/// frames are in one coordinate space.
struct PromptDigitize {
    /// The side of a cell of the travelling text, in points.
    static let cell: CGFloat = 1
    /// The distance between the grid's lines, and the height of a band of the box.
    static let band: CGFloat = 12
    /// The seconds each stage ends at: the beam's scan, the pause on the grid,
    /// the last text's arrival, and the button's light.
    static let scanEnd: TimeInterval = 0.35
    static let holdEnd: TimeInterval = 0.5
    static let arrival: TimeInterval = 1.3
    static let duration: TimeInterval = 1.5
    /// How long one row of the text travels. The rows start one after another until `arrival`.
    static let rowTravel: TimeInterval = 0.4
    /// How long after its text starts to leave a band of the box starts to fade, and for how long.
    static let trailDelay: TimeInterval = 0.12
    static let trailFade: TimeInterval = 0.3

    /// The prompt as it was drawn, text only.
    let image: CGImage
    /// Column, row and ink (0.2 to 1) of every cell of the image with ink.
    let cells: [SIMD3<Float>]
    let rows: Int
    let source: CGRect
    let target: CGRect
    /// True: the box had the accent border of a prompt that is edited.
    let isEditing: Bool
    let start = Date()

    /// Nil when the prompt shows no ink to send.
    @MainActor
    init?(textView: NSTextView, source: CGRect, target: CGRect, isEditing: Bool) {
        let columns = Int(source.width / Self.cell)
        let rows = Int(source.height / Self.cell)
        // The text view no longer edits, so the picture has no insertion point.
        textView.isEditable = false
        guard columns > 0, rows > 0, let view = textView.enclosingScrollView,
            let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return nil }
        view.cacheDisplay(in: view.bounds, to: picture)
        // One pixel a cell: how much of the cell the text covers.
        guard let image = picture.cgImage,
            let ink = CGContext(
                data: nil,
                width: columns,
                height: rows,
                bitsPerComponent: 8,
                bytesPerRow: columns,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
            )
        else { return nil }
        ink.interpolationQuality = .high
        ink.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        guard let data = ink.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: columns * rows)
        var cells: [SIMD3<Float>] = []
        for row in 0..<rows {
            for column in 0..<columns where pixels[row * columns + column] > 50 {
                cells.append(SIMD3(Float(column), Float(row), Float(pixels[row * columns + column]) / 255))
            }
        }
        guard !cells.isEmpty else { return nil }
        self.image = image
        self.cells = cells
        self.rows = rows
        self.source = source
        self.target = target
        self.isEditing = isEditing
    }
}

/// Draws a `PromptDigitize`, as the laser digitizes Flynn in Tron (1982). A
/// beam scans down the box and leaves a grid of faintly glowing lines behind
/// the text, which stays as it was drawn. After a pause the text leaves as
/// cells, the row nearest the button first, and narrows to the button's
/// centre with the outline of the macOS genie effect. The box and the grid
/// fade a moment after the text that was over them, so nothing of the box
/// stays. The button lights as the last text arrives.
struct PromptDigitizeView: View {
    let effect: PromptDigitize
    let onEnd: () -> Void
    @Environment(\.chrome) private var chrome
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, _ in
                draw(in: context, at: timeline.date.timeIntervalSince(effect.start))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task {
            try? await Task.sleep(for: .seconds(PromptDigitize.duration))
            onEnd()
        }
    }

    private var towardsBottom: Bool { effect.target.midY >= effect.source.midY }

    /// When the text at `down` (0 at the box's top, 1 at its bottom) starts to
    /// leave: the text nearest the button first.
    private func departure(at down: CGFloat) -> TimeInterval {
        let stagger = PromptDigitize.arrival - PromptDigitize.holdEnd - PromptDigitize.rowTravel
        return PromptDigitize.holdEnd + stagger * Double(towardsBottom ? 1 - down : down)
    }

    private func draw(in context: GraphicsContext, at time: TimeInterval) {
        let source = effect.source
        let accent = Theme.Palette.accent
        let scanning = time < PromptDigitize.scanEnd
        let beam = source.minY + source.height * min(1, time / PromptDigitize.scanEnd)
        let box = Path(roundedRect: source, cornerRadius: Theme.Radius.field)

        // The box, its border and the grid, a band at a time: each band fades after its text left.
        var top = source.minY
        while top < source.maxY {
            let band = CGRect(x: source.minX, y: top, width: source.width, height: PromptDigitize.band)
                .intersection(source)
            top += PromptDigitize.band
            let left = departure(at: (band.midY - source.minY) / source.height) + PromptDigitize.trailDelay
            let opacity = 1 - min(1, max(0, (time - left) / PromptDigitize.trailFade))
            guard opacity > 0 else { continue }
            var slice = context
            slice.opacity = opacity
            slice.clip(to: Path(band))
            slice.fill(box, with: .color(chrome[.panel]))
            slice.stroke(
                Path(roundedRect: source.insetBy(dx: 0.5, dy: 0.5), cornerRadius: Theme.Radius.field),
                with: .color(effect.isEditing ? accent : chrome[.line]),
                lineWidth: Theme.Spacing.hairline
            )
            // The grid is where the beam has passed, inside the box's corners.
            let scanned = min(band.maxY, beam)
            guard scanned > band.minY else { continue }
            var lines = Path()
            var x = source.minX + PromptDigitize.band
            while x < source.maxX {
                lines.move(to: CGPoint(x: x, y: band.minY))
                lines.addLine(to: CGPoint(x: x, y: scanned))
                x += PromptDigitize.band
            }
            if band.maxY < source.maxY, scanned == band.maxY {
                lines.move(to: CGPoint(x: source.minX, y: band.maxY))
                lines.addLine(to: CGPoint(x: source.maxX, y: band.maxY))
            }
            slice.clip(to: box)
            slice.drawLayer { layer in
                layer.addFilter(.shadow(color: accent.opacity(0.6), radius: 1.5))
                layer.stroke(lines, with: .color(accent.opacity(0.45)), lineWidth: 0.5)
            }
        }

        // The text that has not left yet, as the text view drew it.
        let moving = min(
            1,
            max(0, (time - PromptDigitize.holdEnd) / (departure(at: towardsBottom ? 0 : 1) - PromptDigitize.holdEnd))
        )
        let edge = towardsBottom ? source.maxY - source.height * moving : source.minY + source.height * moving
        var still = context
        still.clip(
            to: Path(
                towardsBottom
                    ? CGRect(x: source.minX, y: source.minY, width: source.width, height: edge - source.minY)
                    : CGRect(x: source.minX, y: edge, width: source.width, height: source.maxY - edge)
            )
        )
        still.draw(Image(decorative: effect.image, scale: displayScale), in: source)

        // The text that left, as cells. Three paths, by how much ink a cell has.
        let cell = PromptDigitize.cell
        var paths = [Path(), Path(), Path()]
        for position in effect.cells {
            let x = source.minX + CGFloat(position.x) * cell
            let y = source.minY + CGFloat(position.y) * cell
            guard towardsBottom ? y >= edge : y < edge else { continue }
            // An uneven edge: each cell leaves up to 40 ms late.
            let noise = Double((Int(position.x) &* 73 ^ Int(position.y) &* 31) & 15) / 15
            let left = departure(at: (y - source.minY) / source.height) + noise * 0.04
            let progress = min(1, max(0, (time - left) / PromptDigitize.rowTravel))
            guard progress < 1 else { continue }
            // The cell accelerates into the button.
            let moved = progress * progress
            // The sides curve in as the cell nears the button: the genie's outline.
            let narrowed = (1 - cos(.pi * moved)) / 2
            let size = cell + (0.75 - cell) * narrowed
            paths[position.z > 0.66 ? 0 : position.z > 0.4 ? 1 : 2].addRect(
                CGRect(
                    x: x + (effect.target.midX - x) * narrowed,
                    y: y + (effect.target.midY - y) * moved,
                    width: size,
                    height: size
                )
            )
        }
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: accent, radius: 2))
            for (path, opacity) in zip(paths, [1, 0.7, 0.4]) {
                layer.fill(path, with: .color(chrome[.text].opacity(opacity)))
            }
        }

        if scanning {
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: accent, radius: 6))
                layer.fill(
                    Path(CGRect(x: source.minX, y: beam - 1, width: source.width, height: 2)),
                    with: .color(.white)
                )
            }
        }
        // The button lights as the last text arrives.
        let light = max(0, 1 - abs(time - PromptDigitize.arrival) / (PromptDigitize.duration - PromptDigitize.arrival))
        if light > 0 {
            context.drawLayer { layer in
                let button = Path(roundedRect: effect.target, cornerRadius: Theme.Radius.button)
                layer.opacity = light
                layer.addFilter(.shadow(color: accent, radius: 8))
                layer.fill(button, with: .color(accent.opacity(0.35)))
                layer.stroke(button, with: .color(accent), lineWidth: 1.5)
            }
        }
    }
}
