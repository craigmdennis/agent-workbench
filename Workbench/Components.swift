import AppKit
import SwiftUI

// The shared controls (rule 9). A piece of UI that shows in more than one
// place is one view here.

extension View {
    /// Rule 7: a button is a Tab stop even with the system's keyboard navigation
    /// off, with Workbench's focus ring around `shape`, and Space runs it, as it
    /// does a focused button. With keyboard navigation on, the button takes
    /// focus itself, with the system's ring.
    func keyboardFocusable<S: InsettableShape>(_ shape: S, _ action: @escaping () -> Void) -> some View {
        focusRing(shape, isFocusable: !NSApp.isFullKeyboardAccessEnabled)
            .onKeyPress(.space) {
                action()
                return .handled
            }
    }
}

extension View {
    /// Moves focus on Tab (not Shift-Tab) with `move`, which returns false to
    /// leave the key to the next control in SwiftUI's order (rule 7).
    func onTab(_ move: @escaping () -> Bool) -> some View {
        onKeyPress(.tab, phases: .down) { press in
            guard !press.modifiers.contains(.shift) else { return .ignored }
            return move() ? .handled : .ignored
        }
    }
}

/// A button that is a Tab stop and runs on Space (rule 7).
struct FocusableButton<Label: View>: View {
    /// The button's outline, which the focus ring follows.
    var focusShape = RoundedRectangle(cornerRadius: Theme.Radius.control)
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) { label }
            .keyboardFocusable(focusShape, action)
    }
}

extension FocusableButton where Label == Text {
    init(_ title: String, action: @escaping () -> Void) {
        self.init(action: action) { Text(title) }
    }
}

/// The fill behind a clickable item under the pointer or pressed (rule 6).
struct HoverFill: View {
    let opacity: Double
    var cornerRadius = Theme.Radius.row

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius).fill(Theme.Palette.text.opacity(opacity))
    }
}

/// A borderless button in the muted colour that takes the text colour under
/// the pointer (rule 6, concept `.tabplus` and `.tab .x`). With `fills`, it
/// also takes a fill, as the sidebar's footer button does (concept `.footbtn`).
struct HoverButtonStyle: ButtonStyle {
    var fills = false
    var cornerRadius = Theme.Radius.control

    func makeBody(configuration: Configuration) -> some View {
        HoverBody(configuration: configuration, fills: fills, cornerRadius: cornerRadius)
    }

    private struct HoverBody: View {
        let configuration: ButtonStyleConfiguration
        let fills: Bool
        let cornerRadius: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        private var active: Bool { isEnabled && (hovering || configuration.isPressed) }

        private var fill: Double {
            guard fills, isEnabled else { return 0 }
            return configuration.isPressed ? Theme.Fill.pressed : hovering ? Theme.Fill.hover : 0
        }

        var body: some View {
            configuration.label
                .foregroundStyle(active ? Theme.Palette.text : Theme.Palette.muted)
                .contentShape(Rectangle())
                .background(HoverFill(opacity: fill, cornerRadius: cornerRadius))
                .onHover { hovering = $0 }
        }
    }
}

/// A borderless symbol button with a hover fill: `plus`, a tab's close and
/// rename buttons, and the sidebar toggle.
struct IconButton: View {
    let symbol: Theme.Symbol
    let width: CGFloat
    let height: CGFloat
    let help: String
    let label: String
    var fills = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(symbol).frame(width: width, height: height)
        }
        .buttonStyle(HoverButtonStyle(fills: fills))
        .help(help)
        .accessibilityLabel(label)
    }
}

/// A symbol button inside a tab or a row: the tab's close and rename buttons,
/// the project row's rename button, a Closed work row's Remove. In a tab or a
/// project row, that is the Tab stop, so the button is not. With `isTabStop`
/// (a Closed work row), the button is a Tab stop itself, in a larger frame
/// with a hover fill (rules 6, 7).
struct InlineIconButton: View {
    let symbol: Theme.Symbol
    let help: String
    let label: String
    var isTabStop = false
    let action: () -> Void

    var body: some View {
        if isTabStop {
            IconButton(
                symbol: symbol,
                width: Theme.Size.rowButton,
                height: Theme.Size.rowButton,
                help: help,
                label: label,
                fills: true,
                action: action
            )
            .keyboardFocusable(RoundedRectangle(cornerRadius: Theme.Radius.control), action)
        } else {
            IconButton(
                symbol: symbol,
                width: Theme.Size.inlineButton,
                height: Theme.Size.inlineButton,
                help: help,
                label: label,
                action: action
            )
            .focusable(false)
        }
    }
}

/// The in-place name field of a tab (S10) and of a project row (decision 46),
/// with the accent line under it (concept `.tab .tabin`). Return saves,
/// Escape cancels, and leaving the field saves. It takes exactly the frame of
/// the label it replaces, a hidden copy of that label, and draws its line
/// inside it, so nothing moves while the name is edited (decision 49).
struct RenameField: View {
    let name: String
    let accessibilityLabel: String
    let commit: (String) -> Void
    let cancel: () -> Void
    @State private var draft = ""
    @State private var ended = false
    @FocusState private var focused: Bool

    /// How often to ask for the focus before giving up, 50 ms apart.
    private static let focusAttempts = 10

    var body: some View {
        Text(name)
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) { field }
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.Palette.accent).frame(height: Theme.Size.editLine)
            }
    }

    private var field: some View {
        TextField("", text: $draft)
            .textFieldStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .focused($focused)
            .onSubmit { end { commit(draft) } }
            .onExitCommand { end(cancel) }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { end { commit(draft) } }
            }
            .onAppear { draft = name }
            // Selecting another tab or project removes the field: that saves too.
            .onDisappear { end { commit(draft) } }
            // Rule 13: the field takes the keyboard at once, with the name
            // selected. A click that starts the rename can move the focus
            // after the first request, so ask until the field has it.
            .task {
                #if DEBUG
                // `-probeNoRenameFocus YES`: a field that never gets the focus, for the probe.
                if UserDefaults.standard.bool(forKey: "probeNoRenameFocus") { return }
                #endif
                for _ in 0..<Self.focusAttempts where !focused {
                    focused = true
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
            // Rule 13: any click outside the field saves and ends the rename,
            // whether or not the field ever had the focus.
            .background(OutsideClickWatcher { end { commit(draft) } })
    }

    /// Runs the first of save or cancel only.
    private func end(_ action: () -> Void) {
        guard !ended else { return }
        ended = true
        action()
    }
}

/// Calls `onOutsideClick` for a mouse-down in its window outside its own
/// frame, before the click is handled. Takes no clicks itself.
private struct OutsideClickWatcher: NSViewRepresentable {
    let onOutsideClick: () -> Void

    func makeNSView(context: Context) -> WatcherView { WatcherView() }
    func updateNSView(_ view: WatcherView, context: Context) { view.onOutsideClick = onOutsideClick }

    final class WatcherView: NSView {
        var onOutsideClick: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
                [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window, event.window === window,
                        !self.convert(self.bounds, to: nil).contains(event.locationInWindow)
                    else { return }
                    self.onOutsideClick?()
                }
                return event
            }
        }
    }
}

/// A one-point line in the line colour: under the title bar row, the tab
/// header, and on the sidebar's edge.
struct Hairline: View {
    var axis = Axis.horizontal

    var body: some View {
        Rectangle()
            .fill(Theme.Palette.line)
            .frame(
                width: axis == .vertical ? Theme.Spacing.hairline : nil,
                height: axis == .horizontal ? Theme.Spacing.hairline : nil
            )
    }
}

/// The title bar row over a column with no tabs: empty, with the hairline
/// under it (concept `.chrome`, `.tabs`). It moves and zooms the window.
struct TitleRow: View {
    let height: CGFloat

    var body: some View {
        Color.clear
            .frame(height: height)
            .background(TitleBarDragArea())
            .overlay(alignment: .bottom) { Hairline() }
    }
}

/// The content column's scroll view outside a terminal: its content scrolls as
/// one, vertically, with the system's elastic bounce even when it fits the
/// window (decision 75). Content shorter than the window fills it and sits at
/// `alignment`.
struct PanelScrollView<Content: View>: View {
    var alignment = Alignment.center
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { geo in
            ScrollView(.vertical) {
                content.frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: alignment)
            }
            .scrollBounceBehavior(.always, axes: .vertical)
        }
    }
}

/// An error in place of a panel's content: a symbol, a title, an optional
/// message and actions. It is red and says what is wrong (rule 5).
struct MessagePanel<Actions: View>: View {
    var symbol = Theme.Symbol.warning
    let title: String
    var titleFont = Font.title3
    var message: String?
    @ViewBuilder let actions: Actions

    var body: some View {
        PanelScrollView {
            panel
        }
    }

    private var panel: some View {
        VStack(spacing: Theme.Spacing.l) {
            Icon(symbol)
                .font(Theme.Typography.panelSymbol)
                .foregroundStyle(Theme.Palette.error)
            Text(title)
                .font(titleFont)
                .foregroundStyle(Theme.Palette.error)
                .textSelection(.enabled)
            if let message {
                Text(message).foregroundStyle(Theme.Palette.muted)
            }
            actions
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: Theme.Size.panelTextWidth)
        .padding()
    }
}

/// A muted, letter-spaced, upper-case label over a list (concept `.eyebrow`,
/// `.closed h4`): the sidebar's PROJECTS and the new-work tab's CLOSED WORK.
struct SectionLabel: View {
    let text: String
    var accessibilityLabel: String?

    init(_ text: String, accessibilityLabel: String? = nil) {
        self.text = text
        self.accessibilityLabel = accessibilityLabel
    }

    var body: some View {
        Text(text)
            .font(Theme.Typography.sectionLabel)
            .tracking(Theme.Typography.sectionLabelTracking)
            .foregroundStyle(Theme.Palette.muted)
            .accessibilityLabel(accessibilityLabel ?? text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A muted line that explains the control beside or above it (concept `.hint`).
struct Hint: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.Typography.hint)
            .foregroundStyle(Theme.Palette.muted)
    }
}

/// A button with a hairline outline on the panel colour, whose outline takes
/// the accent under the pointer (rule 6): the launch buttons (concept
/// `.launch button`) and, small, a Closed work row's buttons (concept `.btn`).
struct OutlinedButtonStyle: ButtonStyle {
    enum Size { case regular, small }
    var size = Size.regular
    /// A dashed outline with no fill, even when pressed, so the background behind it shows: the Add button after the launch buttons.
    var dashed = false

    func makeBody(configuration: Configuration) -> some View {
        OutlinedBody(configuration: configuration, size: size, dashed: dashed)
    }

    private struct OutlinedBody: View {
        let configuration: ButtonStyleConfiguration
        let size: Size
        let dashed: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        private var shape: RoundedRectangle {
            RoundedRectangle(cornerRadius: size == .small ? Theme.Radius.control : Theme.Radius.button)
        }

        var body: some View {
            configuration.label
                .font(size == .small ? Theme.Typography.small : Theme.Typography.emphasis)
                .foregroundStyle(Theme.Palette.text)
                .padding(size == .small ? Theme.Spacing.smallButton : Theme.Spacing.button)
                .background(shape.fill(Theme.Palette.panel.opacity(dashed ? 0 : 1)))
                .background(
                    shape.fill(Theme.Palette.text.opacity(configuration.isPressed && !dashed ? Theme.Fill.pressed : 0))
                )
                .overlay(
                    shape.strokeBorder(
                        hovering && isEnabled
                            ? AnyShapeStyle(Theme.Palette.accent)
                            : AnyShapeStyle(Theme.Palette.line),
                        style: StrokeStyle(lineWidth: Theme.Spacing.hairline, dash: dashed ? [4, 3] : [])
                    )
                )
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

/// A small outlined button that is a Tab stop and runs on Space (rules 6, 7):
/// a Closed work row's buttons.
/// With `agent`, its mark leads the title, as on the launch buttons (decision 71).
struct SmallButton: View {
    let title: String
    var agent: TabAgent?
    let help: String
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        FocusableButton(focusShape: RoundedRectangle(cornerRadius: Theme.Radius.control), action: action) {
            if let agent {
                AgentLabel(agent: agent, title: title)
            } else {
                Text(title)
            }
        }
        .buttonStyle(OutlinedButtonStyle(size: .small))
        .help(help)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// A notice's type, which sets its style: yellow for a warning, red for an error (rule 5).
enum MessageTone {
    case warning, error

    var symbol: Theme.Symbol { self == .error ? .failure : .warning }
    var color: Color { self == .error ? Theme.Palette.error : Theme.Palette.warning }
    var background: Color { self == .error ? Theme.Palette.errorBackground : Theme.Palette.warningBackground }
}

/// Every warning and error in place: the type's symbol, so that colour is not
/// the only signal, a bold title, the text under it, then any actions, in a
/// container of the type's soft colour with no border. `icon` replaces the
/// type's symbol. VoiceOver reads the title and the text as one element.
struct Notice<Actions: View>: View {
    var tone = MessageTone.warning
    var icon: Theme.Symbol?
    let title: String
    var message: String?
    var accessibilityLabel: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
            Icon(icon ?? tone.symbol)
                .foregroundStyle(tone.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                VStack(alignment: .leading, spacing: Theme.Spacing.hairline) {
                    Text(title).bold()
                        .foregroundStyle(
                            tone == .error ? AnyShapeStyle(Theme.Palette.error) : AnyShapeStyle(Theme.Palette.text)
                        )
                    if let message {
                        Text(message).foregroundStyle(Theme.Palette.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel ?? spoken)
                if Actions.self != EmptyView.self {
                    HStack(spacing: Theme.Spacing.s) { actions }
                }
            }
        }
        .font(Theme.Typography.hint)
        .padding(Theme.Spacing.message)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.message).fill(tone.background))
    }

    /// "Warning:" and the title for a warning, then the text.
    private var spoken: String {
        let start = tone == .warning ? L10n.warningAccessible(title) : title
        return [start, message].compactMap { $0 }.joined(separator: ". ")
    }
}

extension Notice where Actions == EmptyView {
    init(
        tone: MessageTone = .warning,
        icon: Theme.Symbol? = nil,
        title: String,
        message: String? = nil,
        accessibilityLabel: String? = nil
    ) {
        self.init(tone: tone, icon: icon, title: title, message: message, accessibilityLabel: accessibilityLabel) {
            EmptyView()
        }
    }
}

/// S4: another tab already runs in the main checkout.
struct MainCheckoutWarning: View {
    let otherName: String

    var body: some View {
        Notice(
            title: L10n.mainInUseTitle(otherName),
            message: L10n.mainInUseBody,
            accessibilityLabel: "\(L10n.mainInUseAccessible(otherName)). \(L10n.mainInUseBody)"
        )
    }
}

/// A badge in a capsule outline (concept `.badge`): a symbol, with text when
/// it names something. A symbol alone sits in a circle (concept `.kicon.solo`).
/// The tint colours the text and the outline, as the main checkout's orange does.
struct Pill: View {
    let symbol: Theme.Symbol
    var text: String?
    var tint: Color?
    let help: String
    let accessibilityLabel: String

    var body: some View {
        // The symbol at the small scale sits on the text's baseline, no taller
        // than its capitals (decision 66). The text sets the badge's height;
        // a symbol alone sits in a circle of that height.
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
            Icon(symbol, scale: .small)
            if let text {
                Text(text).lineLimit(1).truncationMode(.middle)
            }
        }
        .font(Theme.Typography.badge)
        .foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(Theme.Palette.muted))
        .padding(text == nil ? EdgeInsets() : Theme.Spacing.pill)
        .frame(width: text == nil ? Theme.Size.pill : nil, height: text == nil ? Theme.Size.pill : nil)
        .overlay(
            Capsule().strokeBorder(
                tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(Theme.Palette.line),
                lineWidth: Theme.Spacing.hairline
            )
        )
        .fixedSize(horizontal: false, vertical: true)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }
}

/// Where work runs, as a badge (concept `kindBadge`): a worktree or a folder
/// as a symbol alone, a branch with no worktree as the branch symbol, and the
/// main checkout as its branch in orange. The tab header and Closed work rows.
struct KindBadge: View {
    enum Kind {
        case worktree, branch, mainCheckout, folder

        init(_ kind: FolderKind?) {
            switch kind {
            case .worktree: self = .worktree
            case .mainCheckout: self = .mainCheckout
            case .folder, nil: self = .folder
            }
        }
    }

    let kind: Kind
    let branch: String?

    var body: some View {
        switch kind {
        case .worktree:
            Pill(symbol: .worktree, help: L10n.badgeWorktree, accessibilityLabel: L10n.badgeWorktree)
        case .branch:
            Pill(
                symbol: .branch,
                help: L10n.badgeBranch(branch ?? ""),
                accessibilityLabel: L10n.badgeBranch(branch ?? "")
            )
        case .mainCheckout:
            Pill(
                symbol: .branch,
                text: branch ?? "",
                tint: Theme.Palette.mainCheckout,
                help: L10n.badgeMainTooltip,
                accessibilityLabel: L10n.badgeMainAccessible(branch ?? "")
            )
        case .folder:
            Pill(symbol: .folder, help: L10n.badgeFolder, accessibilityLabel: L10n.badgeFolder)
        }
    }
}

/// An agent's mark in its brand colour before a title (concept `.launch
/// button`): the launch buttons, Resume and Open in Closed work, and the C10
/// bar's Resume.
struct AgentLabel: View {
    let agent: TabAgent
    let title: String

    var body: some View {
        HStack(spacing: Theme.Spacing.iconGap) {
            Icon(agent.symbol)
                .foregroundStyle(
                    agent == .claude
                        ? AnyShapeStyle(Theme.Palette.claude)
                        : AnyShapeStyle(Theme.Palette.text)
                )
            Text(title)
        }
    }
}

/// A launch button's label. Claude and Terminal draw `AgentLabel`. A custom
/// agent draws its brand's logo, or the `terminal` symbol for a command with no logo.
/// The logos are the one exception to rule 8 (SF Symbols only), approved on 2026-12-09.
struct LauncherLabel: View {
    let launcher: Launcher
    let title: String
    /// The logo's side: the text's cap height plus room, as an SF Symbol at this size draws.
    @ScaledMetric(relativeTo: .body) private var logoSize: CGFloat = 14

    var body: some View {
        switch launcher {
        case .claude: AgentLabel(agent: .claude, title: title)
        case .terminal: AgentLabel(agent: .terminal, title: title)
        case .custom:
            HStack(spacing: Theme.Spacing.iconGap) {
                if let brand = launcher.brand {
                    Image(brand.logo)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: logoSize, height: logoSize)
                        .accessibilityHidden(true)
                } else {
                    Icon(.terminal)
                }
                Text(title)
            }
            .foregroundStyle(Theme.Palette.text)
        }
    }
}

extension TabAgent {
    /// The agent's mark (rule 8).
    var symbol: Theme.Symbol {
        switch self {
        case .terminal: .terminal
        case .claude: .claude
        }
    }
}

/// Concept `textarea.prompt`: a box in the panel colour with a hairline
/// border, several lines tall, the placeholder at its top left, and an accent
/// border while it is edited. The whole box inside the border is the text view
/// (rule 11, decision 80). The new-work tab's prompt, and, in the text field
/// style, the Feedback sheet's description.
struct PromptField: View {
    @Binding var text: String
    @Binding var isEditing: Bool
    let accessibilityLabel: String
    let placeholder: String
    /// False: Return adds a line, and Command-Return runs `onSubmit`.
    var returnSubmits = true
    var onCancel: (() -> Void)?
    var style = PromptFieldStyle.prompt
    /// Receives the system text view when it is made: `PromptDigitize` takes its picture.
    var onTextView: (NSTextView) -> Void = { _ in }
    let onSubmit: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: style.cornerRadius) }

    var body: some View {
        PromptTextView(
            text: $text,
            isEditing: $isEditing,
            accessibilityLabel: accessibilityLabel,
            placeholder: placeholder,
            onSubmit: onSubmit,
            returnSubmits: returnSubmits,
            onCancel: onCancel,
            font: style.nsFont,
            inset: NSSize(width: style.inset.leading, height: style.inset.top),
            textColor: style.textColor,
            onTextView: onTextView
        )
        .overlay(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(style.font)
                    .foregroundStyle(style.placeholderColor)
                    .padding(style.inset)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(shape)
        .background { background }
        .overlay { border }
        .keepsEditingOnClick()
        // The first line's baseline, so a label beside the box lines up with the text.
        .alignmentGuide(.firstTextBaseline) { _ in style.inset.top + style.nsFont.ascender }
    }

    @ViewBuilder private var background: some View {
        switch style {
        case .prompt: shape.fill(Theme.Palette.panel)
        case .textField: TextFieldBezel()
        }
    }

    @ViewBuilder private var border: some View {
        switch style {
        // The accent border shows the focus; there is no focus ring.
        case .prompt:
            shape.strokeBorder(
                isEditing ? AnyShapeStyle(Theme.Palette.accent) : AnyShapeStyle(Theme.Palette.line),
                lineWidth: Theme.Spacing.hairline
            )
        // The focus ring shows while it edits, as on the system text field.
        case .textField:
            FocusRingStroke(shape: shape, isShown: isEditing)
        }
    }
}

/// How a `PromptField` looks: the new-work prompt's box (concept
/// `textarea.prompt`), or a system text field's look, so that it matches the
/// text fields beside it (the Feedback sheet's description).
enum PromptFieldStyle {
    case prompt, textField

    var nsFont: NSFont {
        NSFont.systemFont(ofSize: self == .prompt ? Theme.Typography.promptSize : Theme.Typography.textFieldSize)
    }

    var font: Font { self == .prompt ? Theme.Typography.prompt : Theme.Typography.textField }
    var inset: EdgeInsets { self == .prompt ? Theme.Spacing.prompt : Theme.Spacing.textField }
    var cornerRadius: CGFloat { self == .prompt ? Theme.Radius.field : Theme.Radius.textField }
    /// Nil: the window's text colour, from the terminal's.
    var textColor: NSColor? { self == .prompt ? nil : Theme.Palette.textFieldText }

    var placeholderColor: AnyShapeStyle {
        self == .prompt ? AnyShapeStyle(Theme.Palette.muted) : AnyShapeStyle(Theme.Palette.textFieldPlaceholder)
    }
}

/// A system text field's bezel, drawn by AppKit at any height, behind a text
/// view that takes the typing: the same background and border as the text
/// fields beside it, in light and dark.
private struct TextFieldBezel: NSViewRepresentable {
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: "")
        field.isEditable = false
        field.isSelectable = false
        field.refusesFirstResponder = true
        field.isBezeled = true
        field.bezelStyle = .squareBezel
        field.setAccessibilityElement(false)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {}

    /// The size it is given, not the field's one-line height.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
