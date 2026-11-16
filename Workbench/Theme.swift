import SwiftUI

/// The app's design tokens (rule 9): every colour, spacing, size, radius, font
/// and icon a view uses is named here once. System semantic colours and text
/// styles, such as `.secondary` and `.callout`, are used as they are. The tab
/// bar's own sizes are in `TabBarLayout`.
enum Theme {

    enum Spacing {
        static let hairline: CGFloat = 1
        static let xxs: CGFloat = 2
        /// Narrow tabs and the sidebar's footer button.
        static let tight: CGFloat = 3
        static let xs: CGFloat = 4
        static let s: CGFloat = 6
        static let m: CGFloat = 8
        /// Inside the prompt field and the configuration banner, and between the header's badges.
        static let ml: CGFloat = 10
        static let l: CGFloat = 12
        static let xl: CGFloat = 16
        static let xxl: CGFloat = 24
        /// Lines up text under a checkbox with the checkbox's label.
        static let checkboxIndent: CGFloat = 20
    }

    enum Radius {
        /// Icon buttons in the tab bar and the sidebar.
        static let control: CGFloat = 5
        /// Tabs and sidebar rows.
        static let item: CGFloat = 6
        /// The prompt field.
        static let field: CGFloat = 8
    }

    enum Size {
        /// The symbol above a full-panel message.
        static let panelSymbol: CGFloat = 40
        /// The widest line of a full-panel message.
        static let panelTextWidth: CGFloat = 420
        /// The new-work form.
        static let formWidth: CGFloat = 520
        static let sidebarMin: CGFloat = 180
        static let sidebarIdeal: CGFloat = 220
        static let sidebarMax: CGFloat = 320
        static let windowMinWidth: CGFloat = 480
        static let windowMinHeight: CGFloat = 320
        /// Between the terminal and the sidebar and the window edges.
        static let terminalMargin: CGFloat = 8
    }

    /// Opacities of the primary colour behind a clickable item (rule 6).
    enum Fill {
        static let hover = 0.07
        static let pressed = 0.14
        static let selected = 0.14
    }

    enum Palette {
        static let error = Color.red
        static let errorBackground = Color.red.opacity(0.12)
        static let warning = Color.yellow
        /// The branch badge of a tab in the project's own checkout.
        static let mainCheckout = Color.orange
        /// Claude's brand orange, on the Claude launch button's symbol.
        static let claude = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
    }

    enum Typography {
        static let panelSymbol = Font.system(size: Size.panelSymbol)
    }

    /// Every icon is an SF Symbol (rule 8).
    enum Symbol: String, CaseIterable {
        case add = "plus"
        case close = "xmark"
        case rename = "pencil"
        case terminal
        case claude = "sparkle"
        case folder
        case worktree = "square.2.stack.3d"
        case branch = "arrow.trianglehead.branch"
        case warning = "exclamationmark.triangle.fill"
        case failure = "exclamationmark.octagon.fill"
    }
}

extension Image {
    init(_ symbol: Theme.Symbol) {
        self.init(systemName: symbol.rawValue)
    }
}
