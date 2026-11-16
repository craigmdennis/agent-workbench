import SwiftUI

/// The app's design tokens (rule 9): every colour, spacing, size, radius, font
/// and icon a view uses is named here once. Values come from the concept
/// (`docs/concept.html`); where a system colour or text style means the same,
/// the system one is used, so light, dark and Increase Contrast come from the
/// system. The tab bar's own sizes are in `TabBarLayout`.
enum Theme {

    enum Spacing {
        static let hairline: CGFloat = 1
        static let xxs: CGFloat = 2
        /// Narrow tabs.
        static let tight: CGFloat = 3
        static let xs: CGFloat = 4
        static let s: CGFloat = 6
        /// Between a launch button's mark and its name (concept `.launch button`).
        static let iconGap: CGFloat = 7
        static let m: CGFloat = 8
        /// Between the header's badges, and between the checkbox and its hint (concept `.row`, `.thead .top`).
        static let ml: CGFloat = 10
        static let l: CGFloat = 12
        static let xl: CGFloat = 16
        /// Between the parts of the new-work tab (concept `.newwork` gap).
        static let section: CGFloat = 18
        /// Lines up text under a checkbox with the checkbox's label.
        static let checkboxIndent: CGFloat = 20

        /// Inside a pill badge (concept `.badge`).
        static let pill = EdgeInsets(top: 1, leading: 7, bottom: 1, trailing: 7)
        /// Inside a sidebar row and the sidebar's footer button (concept `.proj`, `.footbtn`).
        static let row = EdgeInsets(top: 7, leading: 8, bottom: 7, trailing: 8)
        /// Half the gap between sidebar rows, above and below each (concept `.side` gap 4).
        static let rowGap = EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0)
        /// Around the sidebar's footer button (concept `.side` padding).
        static let sidebar = EdgeInsets(top: 14, leading: 10, bottom: 14, trailing: 10)
        /// Inside a launch button (concept `.launch button`).
        static let button = EdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        /// Around the tab header (concept `.thead`).
        static let header = EdgeInsets(top: 18, leading: 20, bottom: 18, trailing: 20)
        /// Around the new-work tab (concept `.newwork`).
        static let page = EdgeInsets(top: 36, leading: 36, bottom: 28, trailing: 36)
    }

    enum Radius {
        /// Icon buttons in the tab bar (concept `.tabplus`).
        static let control: CGFloat = 6
        /// Sidebar rows and the sidebar's footer button (concept `.proj`).
        static let row: CGFloat = 7
        /// Launch buttons (concept `.launch button`).
        static let button: CGFloat = 8
    }

    enum Size {
        /// The symbol above a full-panel message.
        static let panelSymbol: CGFloat = 40
        /// The widest line of a full-panel message.
        static let panelTextWidth: CGFloat = 420
        /// A pill badge's height, and the width of one that holds a symbol alone (concept `.kicon.solo`).
        static let pill: CGFloat = 20
        /// The accent line under the selected tab (concept `.tab[aria-selected]`).
        static let selectionLine: CGFloat = 2
        /// The accent line under a text field while it is edited (concept `.newwork input.title`).
        static let editLine: CGFloat = 1.5
        static let sidebarMin: CGFloat = 180
        static let sidebarIdeal: CGFloat = 210
        static let sidebarMax: CGFloat = 320
        static let windowMinWidth: CGFloat = 480
        static let windowMinHeight: CGFloat = 320
        /// Between the terminal and the sidebar and the window edges.
        static let terminalMargin: CGFloat = 8
    }

    /// Opacities of the primary colour behind a clickable item (rule 6, concept `--hover`).
    enum Fill {
        static let hover = 0.07
        static let pressed = 0.14
    }

    /// Each colour has one meaning (concept "Colours and motion"). The
    /// concept's hex values map to the system colours with the same meaning.
    enum Palette {
        /// Concept `--fg`.
        static let text = Color.primary
        /// Concept `--muted`: hints, unselected tabs, badges.
        static let muted = Color.secondary
        /// Concept `--line`: hairlines and badge outlines.
        static let line = Color(nsColor: .separatorColor)
        /// Concept `--panel`: the selected sidebar row and the launch buttons.
        static let panel = Color(nsColor: .controlBackgroundColor)
        /// Concept `--win`: the content column.
        static let window = Color(nsColor: .windowBackgroundColor)
        /// Concept `--accent`, blue: selection, focus and buttons. The user's accent colour.
        static let accent = Color.accentColor
        /// Concept `--main`, orange: the main checkout.
        static let mainCheckout = Color.orange
        /// Concept `--warn-mark`, yellow: warnings.
        static let warning = Color.yellow
        /// Concept `--error`, red: errors (rule 5).
        static let error = Color.red
        static let errorBackground = Color.red.opacity(0.12)
        /// Claude's brand orange, on the Claude launch button's mark (concept `AGENT_COLOURS`).
        static let claude = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
    }

    /// The concept's Inter and Space Grotesk map to SF Pro, and JetBrains Mono
    /// to SF Mono, at the concept's sizes through the macOS text styles.
    enum Typography {
        /// 13 pt: tabs and the window's text (concept `.win`).
        static let body = Font.body
        /// 13 pt medium: sidebar rows and launch buttons (concept `.proj .name`, `.launch button`).
        static let emphasis = Font.body.weight(.medium)
        /// 26 pt semibold: the prompt (concept `.newwork input.title`).
        static let display = Font.largeTitle.weight(.semibold)
        /// 12 pt: hints and messages under a control (concept `.hint`).
        static let hint = Font.callout
        /// 11 pt: pill badges (concept `.badge`).
        static let badge = Font.subheadline
        /// 12 pt SF Mono: the tab's folder (concept `.thead .path`).
        static let path = Font.callout.monospaced()
        /// 11 pt SF Mono: a sidebar row's folder (concept `.proj .sub`).
        static let rowDetail = Font.subheadline.monospaced()
        static let panelSymbol = Font.system(size: Size.panelSymbol)
    }

    /// Every icon is an SF Symbol (rule 8).
    enum Symbol: String, CaseIterable {
        case add = "plus"
        case close = "xmark"
        case rename = "pencil"
        case terminal
        case claude = "asterisk"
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
