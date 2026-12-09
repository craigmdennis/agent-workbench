import AppKit
import Testing

@testable import Workbench

/// The window's colours derive from the terminal's (look and feel 2).
struct ChromePaletteTests {

    /// Catppuccin Mocha and Catppuccin Latte backgrounds, as hex.
    @Test(arguments: [(0x1E1E2E, true), (0xEFF1F5, false)])
    func `Sidebar is a step darker and the panel a step lighter than the content`(hex: Int, isDark: Bool) {
        let background = NSColor(
            srgbRed: CGFloat(hex >> 16 & 0xFF) / 255,
            green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
        let shades = ChromePalette.shades(of: background)
        #expect(shades.isDark == isDark)
        #expect(shades.sidebar.luma < shades.content.luma)
        #expect(shades.panel.luma > shades.content.luma)
    }

    @Test func `Unreadable Ghostty colours fall back to the concept's, with the system appearance`() {
        #expect(ChromePalette.from(background: nil, foreground: .white) == .fallback)
        #expect(ChromePalette.from(background: .black, foreground: nil) == .fallback)
        #expect(ChromePalette.fallback.scheme == nil)
    }
}
