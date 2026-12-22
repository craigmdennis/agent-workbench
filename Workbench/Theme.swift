import SwiftUI

/// The app's design tokens (rule 9): every colour, spacing, size, radius, font
/// and icon a view uses is named here once. Values come from the concept
/// (`docs/concept.html`). The window's colours derive from the terminal's
/// (`ChromePalette`); accent, orange, yellow and red are the system's. The
/// tab bar's own sizes are in `TabBarLayout`.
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
        /// Inside a sidebar row and the "New Project" button (concept `.proj`, `.footbtn`):
        /// the concept's 7 pt plus the room its 1.55 line height gives the text.
        static let row = EdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 8)
        /// Between the sidebar's rows (concept `.side` gap).
        static let rowGap: CGFloat = 4
        /// Inside the sidebar (concept `.side` padding).
        static let sidebar = EdgeInsets(top: 14, leading: 10, bottom: 14, trailing: 10)
        /// Around the sidebar's "Projects" label (concept `.side .label`), plus
        /// the column's 4 pt gap below it.
        static let sectionLabel = EdgeInsets(top: 6, leading: 8, bottom: 8, trailing: 8)
        /// Inside a launch button (concept `.launch button`), with the room the
        /// concept's 1.55 line height gives the text.
        static let button = EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        /// Inside the prompt field (concept `textarea.prompt`).
        static let prompt = EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
        /// Around the tab header (concept `.thead`).
        static let header = EdgeInsets(top: 18, leading: 20, bottom: 18, trailing: 20)
        /// Around the tab header's content: the header's top and bottom, and the
        /// new-work tab's sides, so a tab's parts keep their left edge when its work starts.
        static let tabHeader = EdgeInsets(
            top: header.top,
            leading: page.leading,
            bottom: header.bottom,
            trailing: page.trailing
        )
        /// Around the new-work tab (concept `.newwork`).
        static let page = EdgeInsets(top: 36, leading: 36, bottom: 28, trailing: 36)
        /// Between the lines of a Closed work row (concept `.citem` row gap).
        static let rowLines: CGFloat = 3
        /// Above the Closed work label, under its hairline (concept `.closed` padding).
        static let closedList: CGFloat = 14
        /// Inside a row's button (concept `.btn`), with the room its line height gives the text.
        static let smallButton = EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
        /// Inside a row's warning or error (concept `.confirm`).
        static let message = EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10)
        /// Inside a system text field: where its cell draws the text (measured on macOS 27).
        static let textField = EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        /// Around a sheet's content: the standard macOS window margin.
        static let sheet: CGFloat = 20
        /// Between a sheet's groups: its title, its fields, the app details and its buttons.
        static let sheetGroup: CGFloat = 20
        /// Between the fields of a sheet's form.
        static let formRow: CGFloat = 12
        /// Between a form's label and its control, as `Form`'s columns style places them.
        static let formLabel: CGFloat = 8
        /// Between a field and the message under it.
        static let fieldMessage: CGFloat = 8
    }

    /// The keyboard focus ring (decision 48): its width, drawn outside the
    /// control's edge. Every container leaves at least this much room around
    /// a focusable control, so no ring is cut off.
    enum Focus {
        static let outset: CGFloat = 3
    }

    enum Radius {
        /// Icon buttons in the tab bar (concept `.tabplus`).
        static let control: CGFloat = 6
        /// Sidebar rows and the sidebar's footer button (concept `.proj`).
        static let row: CGFloat = 7
        /// Launch buttons (concept `.launch button`).
        static let button: CGFloat = 8
        /// The prompt field (concept `textarea.prompt`).
        static let field: CGFloat = 10
        /// A row's warning or error (concept `.confirm`).
        static let message: CGFloat = 7
        /// A system text field's corners (measured on macOS 27): the focus ring of
        /// a text view drawn as a text field follows them.
        static let textField: CGFloat = 6
    }

    enum Size {
        /// The symbol above a full-panel message.
        static let panelSymbol: CGFloat = 40
        /// The widest line of a full-panel message.
        static let panelTextWidth: CGFloat = 420
        /// A badge that holds a symbol alone (concept `.kicon.solo`): a circle as
        /// tall as a badge with text, the 15 pt line of `Typography.badge` plus
        /// `Spacing.pill`'s 1 pt above and below (decision 66).
        static let pill: CGFloat = 17
        /// The accent line under the selected tab (concept `.tab[aria-selected]`).
        static let selectionLine: CGFloat = 2
        /// The accent line under the tab name while it is edited (concept `.tab .tabin`).
        static let editLine: CGFloat = 1.5
        /// A symbol button inside a tab or a project row (close, rename).
        static let inlineButton: CGFloat = 16
        /// A row's symbol button that is a Tab stop (a Closed work row's Remove).
        static let rowButton: CGFloat = 24
        /// The prompt field's height before it grows with its text (concept `textarea.prompt`).
        static let promptMinHeight: CGFloat = 120
        static let promptMaxLines = 12
        /// The projects sidebar (concept `.win` `--l`).
        static let sidebarWidth: CGFloat = 210
        /// The GitHub avatar in the sidebar's account row.
        static let avatar: CGFloat = 20
        /// The Feedback sheet (feedback S3).
        static let feedbackSheetWidth: CGFloat = 520
        static let windowMinWidth: CGFloat = 480
        static let windowMinHeight: CGFloat = 320
        /// Over and under the terminal. Its sides have the new-work tab's inset (`Spacing.page`).
        static let terminalMargin: CGFloat = 8
        /// The box every tab status indicator fills (spec "Tab status").
        static let statusBox: CGFloat = 10
        /// The one line width of the working arc and the your-turn ring (concept `.dot --ring`).
        static let statusLine: CGFloat = 2
    }

    /// Opacities of the primary colour behind a clickable item (rule 6, concept `--hover`).
    enum Fill {
        static let hover = 0.07
        static let pressed = 0.14
        /// The faint ring the working arc turns on (concept `.dot.active`, 25 % of the green).
        static let statusTrack = 0.25
    }

    /// Each colour has one meaning (concept "Colours and motion"). The
    /// window's colours come from the terminal's (`ChromePalette`); the
    /// colours with a meaning of their own are the system's.
    enum Palette {
        /// The Ghostty foreground (concept `--fg`).
        static let text = ChromeColor(role: .text)
        /// Concept `--muted`: hints, unselected tabs, badges.
        static let muted = ChromeColor(role: .muted)
        /// Concept `--line`: hairlines and outlines.
        static let line = ChromeColor(role: .line)
        /// Concept `--panel`: the selected sidebar row, the launch buttons, the prompt field.
        static let panel = ChromeColor(role: .panel)
        /// The Ghostty background: every tab's content, the tab bar and the header.
        static let content = ChromeColor(role: .content)
        /// Concept `--side`: the projects sidebar.
        static let sidebar = ChromeColor(role: .sidebar)
        /// Concept `--accent`, blue: selection, focus and buttons. The user's accent colour.
        static let accent = Color.accentColor
        /// The keyboard focus ring: the system's colour for it, from the user's accent.
        static let focusRing = Color(nsColor: .keyboardFocusIndicatorColor)
        /// Concept `--main`, orange: the main checkout.
        static let mainCheckout = Color.orange
        /// Concept `--warn-mark`, yellow: warnings.
        static let warning = Color.yellow
        /// Concept `--error`, red: errors (rule 5).
        static let error = Color.red
        static let errorBackground = Color.red.opacity(0.12)
        /// A system text field's text and placeholder, for a text view drawn as one.
        static let textFieldText = NSColor.controlTextColor
        static let textFieldPlaceholder = Color(nsColor: .placeholderTextColor)
        /// Concept `--warn-soft`: behind a warning notice.
        static let warningBackground = Color.yellow.opacity(0.1)
        /// Green: an agent session and the working arc (A1).
        static let agentColor = NSColor.systemGreen
        static let agent = Color(nsColor: agentColor)
        /// The system blue, never the user's accent: an agent that needs you (A3, rule 14).
        static let needsYou = Color(nsColor: .systemBlue)
        /// Claude's brand orange, on the Claude launch button's mark (concept `AGENT_COLOURS`).
        static let claude = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
    }

    /// The steps from the terminal's background to the window's other colours
    /// (`ChromePalette`), measured from the concept's palette: `sidebar` is the
    /// fraction of black mixed in, `panel` the fraction of white, `line` and
    /// `muted` the foreground's opacity.
    enum ChromeStep {
        struct Steps: Sendable {
            let sidebar: CGFloat
            let panel: CGFloat
            let line: Double
            let muted: Double
        }

        /// Concept dark: `--side` #0f1217 and `--panel` #151820 on `--win` #12151b.
        static let dark = Steps(sidebar: 0.16, panel: 0.03, line: 0.12, muted: 0.65)
        /// Concept light: `--side` #eef1f5 and `--panel` #ffffff on `--win` #fbfbfd.
        static let light = Steps(sidebar: 0.05, panel: 1, line: 0.15, muted: 0.7)
        /// A background darker than this luma is a dark terminal.
        static let darkLuma: CGFloat = 0.5
    }

    /// The concept's own palette, light and dark with the system, for when the
    /// Ghostty colours cannot be read (`ChromePalette.fallback`).
    enum ConceptColor {
        static let window = color(light: 0xFBFBFD, dark: 0x12151B)
        static let sidebar = color(light: 0xEEF1F5, dark: 0x0F1217)
        static let panel = color(light: 0xFFFFFF, dark: 0x151820)
        static let text = color(light: 0x161A21, dark: 0xE6E9EF)
        static let muted = color(light: 0x586172, dark: 0x9BA4B4)
        static let line = color(light: 0xD9DEE6, dark: 0x272C36)

        private static func color(light: Int, dark: Int) -> Color {
            Color(
                nsColor: NSColor(name: nil) { appearance in
                    let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
                    return NSColor(
                        srgbRed: CGFloat(hex >> 16 & 0xFF) / 255,
                        green: CGFloat(hex >> 8 & 0xFF) / 255,
                        blue: CGFloat(hex & 0xFF) / 255,
                        alpha: 1
                    )
                }
            )
        }
    }

    /// Durations and curves.
    enum Motion {
        /// The projects sidebar sliding in and out.
        static let sidebar = Animation.easeInOut(duration: 0.25)
        /// The launch buttons sliding up to the header's place, the line under them widening, and the terminal fading in.
        static let launch = Animation.easeInOut(duration: launchDuration)
        static let launchDuration: TimeInterval = 0.35
        /// The launch buttons and the Closed work list fading out before the line reaches the buttons.
        static let launchFade = Animation.easeOut(duration: launchFadeDuration)
        static let launchFadeDuration: TimeInterval = 0.12
        /// Tabs sliding aside while one is dragged, and the dragged tab settling (issue 3).
        static let tabSlide = Animation.easeOut(duration: 0.15)
        /// One full turn of the working arc, at a constant speed (spec "Colours and motion").
        static let workingTurn: TimeInterval = 0.8
    }

    /// The concept's Inter and Space Grotesk map to SF Pro, and JetBrains Mono
    /// to SF Mono, at the concept's sizes through the macOS text styles.
    enum Typography {
        /// 13 pt: tabs and the window's text (concept `.win`).
        static let body = Font.body
        /// 13 pt medium: sidebar rows and launch buttons (concept `.proj .name`, `.launch button`).
        static let emphasis = Font.body.weight(.medium)
        /// 14 pt: the prompt (concept `textarea.prompt`). No macOS text style is 14 pt.
        static let promptSize: CGFloat = 14
        static let prompt = Font.system(size: promptSize)
        /// 13 pt: a system text field's text.
        static let textFieldSize = NSFont.systemFontSize
        static let textField = Font.body
        /// 12 pt semibold, letter-spaced, upper case: the sidebar's "Projects" (concept `.eyebrow`).
        static let sectionLabel = Font.callout.weight(.semibold)
        /// Concept `.eyebrow` letter-spacing, 0.08 em of 12 pt.
        static let sectionLabelTracking: CGFloat = 0.96
        /// 12 pt: hints and messages under a control (concept `.hint`).
        static let hint = Font.callout
        /// 12 pt: pill badges (concept `.badge`; Inter at 11 px reads as SF Pro at 12 pt).
        static let badge = Font.callout
        /// 12 pt SF Mono: the tab's folder and a Closed work row's meta line
        /// (concept `.thead .path`, `.citem .meta`).
        static let path = Font.callout.monospaced()
        /// 13 pt semibold: a Closed work row's name (concept `.citem .nm`).
        static let rowTitle = Font.body.weight(.semibold)
        /// 12 pt: a row's buttons and messages (concept `.btn`, `.confirm`).
        static let small = Font.callout
        /// 11 pt SF Mono: a sidebar row's folder (concept `.proj .sub`).
        static let rowDetail = Font.subheadline.monospaced()
        static let panelSymbol = Font.system(size: Size.panelSymbol)
        /// 13 pt bold: a sheet's title (the Feedback sheet).
        static let sheetTitle = Font.headline
    }

    /// Every icon is an SF Symbol (rule 8), drawn through `Icon` in one
    /// weight (rule 10).
    enum Symbol: String, CaseIterable {
        /// Every symbol's weight (rule 10, decision 68).
        static let weight = Font.Weight.semibold

        case add = "plus"
        case sidebar = "sidebar.left"
        case close = "xmark"
        case copy = "doc.on.doc"
        case copied = "checkmark"
        case delete = "trash"
        case rename = "pencil"
        case terminal
        case claude = "asterisk"
        case folder
        case worktree = "square.2.stack.3d"
        case branch = "arrow.trianglehead.branch"
        case warning = "exclamationmark.triangle"
        case failure = "exclamationmark.octagon.fill"
        case returnKey = "return"
        /// The sidebar's Feedback button (feedback S1).
        case feedback = "text.bubble"
        /// The sidebar's GitHub account row, and its avatar before the image loads.
        case account = "person.crop.circle"
        case loop = "repeat"
        /// A Markdown tab, in the tab bar where an agent tab shows its status.
        case document = "doc.text"
        /// Before the folder's path in the tab header, which opens the folder in Finder.
        case finder
    }
}

/// An SF Symbol in the app's one symbol weight (rule 10). `scale` keeps a
/// symbol at its text's size or smaller: `.small` in badges.
struct Icon: View {
    let symbol: Theme.Symbol
    var scale = Image.Scale.medium

    init(_ symbol: Theme.Symbol, scale: Image.Scale = .medium) {
        self.symbol = symbol
        self.scale = scale
    }

    var body: some View {
        Image(systemName: symbol.rawValue)
            .imageScale(scale)
            .fontWeight(Theme.Symbol.weight)
    }
}
