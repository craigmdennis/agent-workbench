import AppKit
import SwiftUI

/// The window's colour family, derived from the terminal's (concept
/// "Colours and motion"): every tab's content takes the Ghostty background,
/// the sidebar a step darker, panels and the selected row a step lighter,
/// hairlines and muted text the Ghostty foreground at reduced opacity. Views
/// read it through `Theme.Palette`, which resolves from the environment.
struct ChromePalette: Equatable {
    var content: Color
    var sidebar: Color
    var panel: Color
    var text: Color
    var muted: Color
    var line: Color
    /// Light or dark, to match the background; nil follows the system.
    var scheme: ColorScheme?

    /// The family for a terminal's colours, with the steps for a dark or a
    /// light background (`Theme.ChromeStep`).
    init(background: NSColor, foreground: NSColor) {
        let shades = Self.shades(of: background)
        let step = shades.isDark ? Theme.ChromeStep.dark : Theme.ChromeStep.light
        content = Color(nsColor: shades.content)
        sidebar = Color(nsColor: shades.sidebar)
        panel = Color(nsColor: shades.panel)
        text = Color(nsColor: foreground)
        muted = text.opacity(step.muted)
        line = text.opacity(step.line)
        scheme = shades.isDark ? .dark : .light
    }

    /// The background, the sidebar a step darker and the panel a step
    /// lighter, in sRGB, and whether the background is dark.
    static func shades(
        of background: NSColor
    )
        -> (content: NSColor, sidebar: NSColor, panel: NSColor, isDark: Bool)
    {
        let content = background.usingColorSpace(.sRGB) ?? background
        let isDark = content.luma < Theme.ChromeStep.darkLuma
        let step = isDark ? Theme.ChromeStep.dark : Theme.ChromeStep.light
        // Mixed in sRGB: `.black` and `.white` are grey-space colours, and
        // blending with them converts through another space.
        func mix(_ fraction: CGFloat, _ white: CGFloat) -> NSColor {
            let other = NSColor(srgbRed: white, green: white, blue: white, alpha: 1)
            return content.blended(withFraction: fraction, of: other)?.usingColorSpace(.sRGB) ?? content
        }
        return (content, mix(step.sidebar, 0), mix(step.panel, 1), isDark)
    }

    /// The concept's own colours, light or dark with the system, when the
    /// Ghostty colours cannot be read.
    static let fallback: ChromePalette = {
        let concept = Theme.ConceptColor.self
        return ChromePalette(
            content: concept.window,
            sidebar: concept.sidebar,
            panel: concept.panel,
            text: concept.text,
            muted: concept.muted,
            line: concept.line,
            scheme: nil
        )
    }()

    /// The terminal's family, or the fallback when either colour is missing.
    static func from(background: NSColor?, foreground: NSColor?) -> ChromePalette {
        guard let background, let foreground else { return .fallback }
        return ChromePalette(background: background, foreground: foreground)
    }

    private init(
        content: Color,
        sidebar: Color,
        panel: Color,
        text: Color,
        muted: Color,
        line: Color,
        scheme: ColorScheme?
    ) {
        self.content = content
        self.sidebar = sidebar
        self.panel = panel
        self.text = text
        self.muted = muted
        self.line = line
        self.scheme = scheme
    }

    enum Role: Sendable {
        case content, sidebar, panel, text, muted, line
    }

    subscript(role: Role) -> Color {
        switch role {
        case .content: content
        case .sidebar: sidebar
        case .panel: panel
        case .text: text
        case .muted: muted
        case .line: line
        }
    }
}

extension EnvironmentValues {
    @Entry var chrome = ChromePalette.fallback
}

/// One colour of the window's family, resolved from the environment, so a
/// token in `Theme.Palette` follows the terminal's colours.
struct ChromeColor: ShapeStyle {
    let role: ChromePalette.Role

    func resolve(in environment: EnvironmentValues) -> Color {
        environment.chrome[role]
    }
}

extension NSColor {
    /// Rec. 601 luma of an sRGB colour.
    var luma: CGFloat {
        0.299 * redComponent + 0.587 * greenComponent + 0.114 * blueComponent
    }
}
