import SwiftUI
import AppKit

// MARK: - Tab bar (S1, S8, S9, S10, S11)

/// The tab bar's sizes, outside the view so they can be tested.
enum TabBarLayout {
    static let maxTabWidth: CGFloat = 200
    /// Concept `.tabplus`.
    static let plusWidth: CGFloat = 32
    /// Concept `.tablist` gap.
    static let spacing: CGFloat = 2
    /// Concept `.tabs` padding.
    static let edge: CGFloat = 8
    /// The traffic lights and the sidebar toggle at the start of the title bar.
    /// Measured on macOS 26 with the compact toolbar: the toggle ends at x = 123.
    static let windowControlsWidth: CGFloat = 123
    /// The bar's height when the title bar reports none.
    static let minHeight: CGFloat = 34
    /// Concept `.tab` padding: 12 before the name, 10 after the close button.
    static let tabLeading: CGFloat = 12
    static let tabTrailing: CGFloat = 10
    /// Below this width a tab takes `Theme.Spacing.tight` padding, so the close button keeps its place.
    static let narrowTabWidth: CGFloat = 40
    static let plusHeight: CGFloat = 28
    static let iconButtonSize: CGFloat = 16

    /// Tabs share the bar equally up to 200 pt. With many open they shrink with
    /// no minimum, so the row never overflows and `plus` stays in the bar (decision 28).
    static func tabWidth(barWidth: CGFloat, leadingInset: CGFloat, count: Int) -> CGFloat {
        let tabs = CGFloat(max(count, 1))
        // `spacing` sits after each tab, the last one before `plus`.
        let free = barWidth - leadingInset - 2 * edge - plusWidth - spacing * tabs
        return max(0, min(maxTabWidth, free / tabs))
    }

    /// The title bar row's height: the title bar's, or `minHeight` when it reports none.
    static func titleRowHeight(safeAreaTop: CGFloat) -> CGFloat {
        max(safeAreaTop, minHeight)
    }

    /// Clears the window controls while the bar's left edge is under them. It
    /// follows the bar's position on every frame of the sidebar's slide, so the
    /// tabs move one way only, with the sidebar (decision 29).
    static func leadingInset(barMinX: CGFloat) -> CGFloat {
        max(0, windowControlsWidth - barMinX)
    }
}

/// The tab bar sits in the window's title bar row, above the content column
/// (decision 15). `height` is the title bar's height. The bar never scrolls.
struct TabBarView: View {
    let project: Project
    @Bindable var model: AppModel
    var height = TabBarLayout.minHeight
    @FocusState private var focusedTab: UUID?

    private var activeTabID: UUID? { project.selectedTab?.id }

    var body: some View {
        GeometryReader { geo in
            let inset = TabBarLayout.leadingInset(barMinX: geo.frame(in: .global).minX)
            let width = TabBarLayout.tabWidth(barWidth: geo.size.width, leadingInset: inset, count: project.tabs.count)
            HStack(spacing: TabBarLayout.spacing) {
                ForEach(project.tabs) { tab in
                    TabItemView(tab: tab, selected: tab.id == activeTabID, model: model,
                                width: width, focusedTab: $focusedTab)
                        .probeFrame("tab-\(tab.id.uuidString.prefix(4))")
                }
                IconButton(symbol: .add, width: TabBarLayout.plusWidth, height: TabBarLayout.plusHeight,
                           help: L10n.newTab, label: L10n.newTab) { model.addTab() }
                    .keyboardFocusable { model.addTab() }
                    .probeFrame("plus")
            }
            .padding(.leading, TabBarLayout.edge + inset)
            .padding(.trailing, TabBarLayout.edge)
            // The selected tab's line sits on the bar's hairline (concept `.tabs`).
            .padding(.bottom, Theme.Spacing.hairline)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            // Empty parts of the row still move and zoom the window.
            .background(TitleBarDragArea())
        }
        .frame(height: height)
        .overlay(alignment: .bottom) { Hairline() }
        .onChange(of: focusedTab) { _, id in model.focusedTabID = id }
        .background(Theme.Palette.content)
        .probeFrame("bar")
        #if DEBUG
        .background(TabBarProbe())
        #endif
        .alert(item: $model.closeAlert) { alert in
            Alert(
                title: Text(L10n.closeAlertTitle),
                message: Text(L10n.closeAlertBody),
                primaryButton: .default(Text(L10n.closeAlertClose)) { model.closeTab(tabID: alert.tabID) },
                secondaryButton: .cancel(Text(L10n.cancel)))
        }
    }
}

/// Moves the window when dragged and zooms it on a double-click, as the
/// title bar does. The tab row covers the title bar, so it supplies both.
private struct TitleBarDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            guard event.clickCount == 2 else {
                window?.performDrag(with: event)
                return
            }
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window?.performMiniaturize(nil)
            case "None": break
            default: window?.performZoom(nil)
            }
        }
    }
}

private struct TabItemView: View {
    let tab: WorkTab
    let selected: Bool
    let model: AppModel
    let width: CGFloat
    var focusedTab: FocusState<UUID?>.Binding
    @State private var hovering = false
    @State private var draftName = ""
    @FocusState private var fieldFocused: Bool

    private var displayName: String { tab.isNewWork && tab.name.isEmpty ? L10n.newTab : tab.name }
    private var isNarrow: Bool { width < TabBarLayout.narrowTabWidth }
    private var isRenaming: Bool { model.renamingTabID == tab.id }
    private var isLaunching: Bool {
        if case .launching = model.phase(of: tab) { return true }
        return false
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            if isRenaming {
                TextField("", text: $draftName)
                    .textFieldStyle(.plain)
                    .focused($fieldFocused)
                    .onSubmit { model.commitRename(tabID: tab.id, name: draftName) }
                    .onExitCommand { model.cancelRename() }
                    .onChange(of: fieldFocused) { _, focused in
                        if !focused, model.renamingTabID == tab.id {
                            model.commitRename(tabID: tab.id, name: draftName)
                        }
                    }
                    .editLine(true)
                    .onAppear {
                        draftName = tab.name
                        DispatchQueue.main.async { fieldFocused = true }
                    }
            } else {
                Text(displayName)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .probeFrame("title-\(tab.id.uuidString.prefix(4))")
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .help(displayName)
            }
            if !isRenaming {
                if hovering && !tab.isNewWork {
                    tabButton(.rename, help: L10n.renameTooltip, label: L10n.renameAccessible(displayName)) {
                        model.beginRename(tabID: tab.id)
                    }
                }
                // The close button shows at all times (decision 13), except while the
                // tab launches and where closing would change nothing (decision 35).
                if !isLaunching && model.canClose(tabID: tab.id) {
                    tabButton(.close, help: L10n.closeTooltip, label: L10n.closeAccessible(displayName)) {
                        model.requestClose(tabID: tab.id)
                    }
                }
            }
        }
        .font(Theme.Typography.body)
        // Concept `.tab`: muted text that takes the text colour under the
        // pointer (rule 6) and when selected, with the accent line under the
        // selected tab.
        .foregroundStyle(selected || hovering ? Theme.Palette.text : Theme.Palette.muted)
        // Many open tabs leave little room: the close button keeps its place.
        .padding(.leading, isNarrow ? Theme.Spacing.tight : TabBarLayout.tabLeading)
        .padding(.trailing, isNarrow ? Theme.Spacing.tight : TabBarLayout.tabTrailing)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(selected ? Theme.Palette.accent : .clear)
                .frame(height: Theme.Size.selectionLine)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            // A click selects the tab; the keyboard focus goes where selection puts it.
            focusedTab.wrappedValue = nil
            model.select(tabID: tab.id)
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.beginRename(tabID: tab.id) })
        // Each tab is one stop in the Tab order (rule 7): Return selects it,
        // Delete closes it, asking first when S11 does.
        .focusable(!isRenaming)
        .focused(focusedTab, equals: tab.id)
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: Theme.Radius.control))
        .onKeyPress(.return) {
            model.select(tabID: tab.id)
            return .handled
        }
        // The Delete key types U+007F on a Mac; SwiftUI's `.delete` is U+0008.
        .onKeyPress(keys: [.delete, KeyEquivalent("\u{7F}"), .deleteForward]) { _ in
            model.requestClose(tabID: tab.id)
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The tab's close and rename buttons. The tab is the Tab stop, so they are not.
    private func tabButton(_ symbol: Theme.Symbol, help: String, label: String,
                           action: @escaping () -> Void) -> some View {
        IconButton(symbol: symbol, width: TabBarLayout.iconButtonSize, height: TabBarLayout.iconButtonSize,
                   help: help, label: label, action: action)
            .focusable(false)
    }
}

private extension TabAgent {
    var symbol: Theme.Symbol {
        switch self {
        case .terminal: .terminal
        case .claude: .claude
        }
    }
}

// MARK: - New-work tab (S2 to S5, S13)

struct NewWorkTabView: View {
    let project: Project
    let tab: WorkTab
    let model: AppModel
    @FocusState private var promptFocused: Bool

    private var isGit: Bool { model.isRepository(project) }
    private var draft: NewWorkDraft { model.draft(for: tab.id) }
    private var launching: LaunchProgress? {
        if case .launching(let progress) = model.phase(of: tab) { return progress }
        return nil
    }
    /// S4: unchecked, and another tab of the project runs in the main checkout.
    private var otherMainCheckoutTab: WorkTab? {
        guard isGit, !draft.createWorktree else { return nil }
        return model.store.mainCheckoutTab(in: project.id, excluding: tab.id)
    }

    // Concept `.newwork`: the parts stack from the top left.
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.section) {
            PromptField(text: promptBinding, focused: $promptFocused)

            location

            // Rule 2: the agents are one group of equal weight, with no primary button.
            HStack(spacing: Theme.Spacing.m) {
                launchButton(.terminal)
                launchButton(.claude)
            }

            status
        }
        .disabled(launching != nil)
        .padding(Theme.Spacing.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { DispatchQueue.main.async { promptFocused = true } }
    }

    private var promptBinding: Binding<String> {
        Binding(get: { draft.prompt }, set: { model.drafts[tab.id, default: NewWorkDraft()].prompt = $0 })
    }

    private var worktreeBinding: Binding<Bool> {
        Binding(get: { draft.createWorktree }, set: { model.drafts[tab.id, default: NewWorkDraft()].createWorktree = $0 })
    }

    // S2, S3, S4: where the work runs. Concept `.row`: the hint, or the
    // warning in its place, sits beside the checkbox.
    @ViewBuilder
    private var location: some View {
        if isGit {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.ml) {
                Toggle(L10n.createWorktree, isOn: worktreeBinding)
                    .toggleStyle(.checkbox)
                    .keyboardFocusable { worktreeBinding.wrappedValue.toggle() }
                    .fixedSize()
                if let other = otherMainCheckoutTab {
                    MainCheckoutWarning(otherName: other.name)
                } else {
                    Hint(draft.createWorktree ? L10n.hintWorktree : L10n.hintMainCheckout)
                }
            }
        } else {
            Hint(L10n.noGitLine)
        }
    }

    private func launchButton(_ agent: TabAgent) -> some View {
        FocusableButton {
            model.launch(tabID: tab.id, agent: agent)
        } label: {
            HStack(spacing: Theme.Spacing.iconGap) {
                Image(agent.symbol)
                    .foregroundStyle(agent == .claude ? AnyShapeStyle(Theme.Palette.claude)
                                                      : AnyShapeStyle(Theme.Palette.text))
                Text(agent.displayName)
            }
        }
        .buttonStyle(OutlinedButtonStyle())
        .help(tooltip(for: agent))
        .accessibilityLabel(agent == .terminal ? L10n.startTerminalLabel : L10n.startClaudeLabel)
    }

    private func tooltip(for agent: TabAgent) -> String {
        switch (agent, isGit ? (draft.createWorktree ? 0 : 1) : 2) {
        case (.terminal, 0): L10n.tipTerminalWorktree
        case (.claude, 0): L10n.tipClaudeWorktree
        case (.terminal, 1): L10n.tipTerminalMain
        case (.claude, 1): L10n.tipClaudeMain
        case (.terminal, _): L10n.tipTerminalFolder
        case (.claude, _): L10n.tipClaudeFolder
        }
    }

    // S5 progress, S13 error.
    @ViewBuilder
    private var status: some View {
        if let launching {
            HStack(spacing: Theme.Spacing.m) {
                ProgressView().controlSize(.small)
                switch launching {
                case .worktree(let remote):
                    Text(L10n.progressWorktree(remote))
                        .accessibilityLabel(L10n.progressWorktreeAccessible)
                case .starting(let agent):
                    Text(L10n.progressStarting(agent))
                }
            }
            .font(Theme.Typography.hint)
            .foregroundStyle(Theme.Palette.muted)
        } else if let error = model.launchErrors[tab.id] {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(error.isEmpty ? L10n.worktreeErrorEmpty : L10n.worktreeError(error))
                    .foregroundStyle(Theme.Palette.error)
                    .textSelection(.enabled)
                Hint(L10n.worktreeErrorBody)
            }
        }
    }
}

/// Concept `textarea.prompt`: a box in the panel colour with a hairline
/// border, several lines tall, the placeholder at its top left, and an accent
/// border while it is edited. A click anywhere in the box edits the prompt.
private struct PromptField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.field) }

    var body: some View {
        TextField(text: $text, prompt: Text(L10n.promptPlaceholder).foregroundStyle(Theme.Palette.muted),
                  axis: .vertical) {
            Text(L10n.promptLabel)
        }
        .textFieldStyle(.plain)
        .font(Theme.Typography.prompt)
        .foregroundStyle(Theme.Palette.text)
        .lineLimit(1...Theme.Size.promptMaxLines)
        .focused(focused)
        // The accent border shows the focus.
        .focusEffectDisabled()
        .padding(Theme.Spacing.prompt)
        .frame(maxWidth: .infinity, minHeight: Theme.Size.promptMinHeight, alignment: .topLeading)
        .background(shape.fill(Theme.Palette.panel))
        .overlay(shape.strokeBorder(focused.wrappedValue ? AnyShapeStyle(Theme.Palette.accent)
                                                         : AnyShapeStyle(Theme.Palette.line),
                                    lineWidth: Theme.Spacing.hairline))
        .contentShape(shape)
        .onTapGesture { focused.wrappedValue = true }
    }
}

/// A muted line that explains the control beside or above it (concept `.hint`).
private struct Hint: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.Typography.hint)
            .foregroundStyle(Theme.Palette.muted)
    }
}

/// A button with a hairline outline on the panel colour, whose outline takes
/// the accent under the pointer (rule 6, concept `.launch button`).
private struct OutlinedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        OutlinedBody(configuration: configuration)
    }

    private struct OutlinedBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.button) }

        var body: some View {
            configuration.label
                .font(Theme.Typography.emphasis)
                .foregroundStyle(Theme.Palette.text)
                .padding(Theme.Spacing.button)
                .background(shape.fill(Theme.Palette.panel))
                .background(shape.fill(Theme.Palette.text.opacity(configuration.isPressed ? Theme.Fill.pressed : 0)))
                .overlay(shape.strokeBorder(hovering && isEnabled ? AnyShapeStyle(Theme.Palette.accent)
                                                                  : AnyShapeStyle(Theme.Palette.line),
                                            lineWidth: Theme.Spacing.hairline))
                .contentShape(.focusEffect, shape)
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

/// A warning is yellow and carries a symbol, so colour is not the only signal.
private struct WarningLabel<Content: View>: View {
    let accessibilityLabel: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
            Image(.warning).foregroundStyle(Theme.Palette.warning)
            content
        }
        .font(Theme.Typography.hint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct MainCheckoutWarning: View {
    let otherName: String

    var body: some View {
        WarningLabel(accessibilityLabel: "\(L10n.mainInUseAccessible(otherName)). \(L10n.mainInUseBody)") {
            VStack(alignment: .leading, spacing: Theme.Spacing.hairline) {
                Text(L10n.mainInUseTitle(otherName)).bold()
                Text(L10n.mainInUseBody).foregroundStyle(Theme.Palette.muted)
            }
        }
    }
}

private extension View {
    /// The accent line under the tab name while it is edited (concept `.tab .tabin`).
    func editLine(_ shown: Bool) -> some View {
        padding(.bottom, Theme.Spacing.xxs)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(shown ? Theme.Palette.accent : .clear)
                    .frame(height: Theme.Size.editLine)
            }
    }
}

// MARK: - Tab header (S6, S7, S14)

/// Concept `.thead`: the badges on one line, the folder under them.
struct TabHeaderView: View {
    let tab: WorkTab
    let model: AppModel

    private var path: String { tab.folderPath ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.ml) {
            HStack(spacing: Theme.Spacing.ml) {
                kindBadge
                if tab.kind != .mainCheckout, let branch = tab.branch {
                    Pill(symbol: .branch, text: branch, help: L10n.branchTooltip(branch),
                         accessibilityLabel: L10n.branchTooltip(branch))
                }
                if tab.agent == .claude {
                    Pill(symbol: .claude, text: L10n.agentClaude, help: L10n.agentTooltip(L10n.agentClaude),
                         accessibilityLabel: L10n.agentTooltip(L10n.agentClaude))
                }
            }
            Text((path as NSString).abbreviatingWithTildeInPath)
                .font(Theme.Typography.path)
                .foregroundStyle(Theme.Palette.muted)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(L10n.pathTooltip)
                .accessibilityLabel(L10n.pathAccessible(path))
            if let warning = model.fetchWarnings[tab.id] {
                WarningLabel(accessibilityLabel: L10n.fetchWarningAccessible(warning.remote, warning.defaultBranch)) {
                    Text(L10n.fetchWarning(warning.remote, warning.defaultBranch))
                }
            }
        }
        .padding(Theme.Spacing.header)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Hairline() }
    }

    @ViewBuilder
    private var kindBadge: some View {
        switch tab.kind {
        case .worktree:
            Pill(symbol: .worktree, help: L10n.badgeWorktree, accessibilityLabel: L10n.badgeWorktree)
        case .mainCheckout:
            Pill(symbol: .branch, text: tab.branch ?? "", tint: Theme.Palette.mainCheckout,
                 help: L10n.badgeMainTooltip, accessibilityLabel: L10n.badgeMainAccessible(tab.branch ?? ""))
        default:
            Pill(symbol: .folder, help: L10n.badgeFolder, accessibilityLabel: L10n.badgeFolder)
        }
    }
}

/// A badge in a capsule outline (concept `.badge`): a symbol, with text when
/// it names something. A symbol alone sits in a circle (concept `.kicon.solo`).
/// The tint colours the text and the outline, as the main checkout's orange does.
private struct Pill: View {
    let symbol: Theme.Symbol
    var text: String?
    var tint: Color?
    let help: String
    let accessibilityLabel: String

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(symbol)
            if let text {
                Text(text).lineLimit(1).truncationMode(.middle)
            }
        }
        .font(Theme.Typography.badge)
        .foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(Theme.Palette.muted))
        .padding(text == nil ? EdgeInsets() : Theme.Spacing.pill)
        .frame(minWidth: Theme.Size.pill, minHeight: Theme.Size.pill)
        .overlay(Capsule().strokeBorder(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(Theme.Palette.line),
                                        lineWidth: Theme.Spacing.hairline))
        .fixedSize(horizontal: false, vertical: true)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }
}

// MARK: - S15 command not found

struct CommandNotFoundView: View {
    let tab: WorkTab
    let command: String
    let model: AppModel

    var body: some View {
        MessagePanel(title: L10n.commandNotFound(command), message: L10n.commandNotFoundBody) {
            FocusableButton(L10n.tryAgain) { model.retryAgent(tabID: tab.id) }
                .accessibilityLabel(L10n.tryAgainAccessible(command))
        }
    }
}

// MARK: - S17 tab folder missing

struct MissingTabFolderView: View {
    let tab: WorkTab
    let model: AppModel

    var body: some View {
        MessagePanel(title: L10n.missingTitle(folder: tab.folderName, parent: tab.folderParentPath),
                     message: L10n.missingTabBody) {
            FocusableButton(L10n.closeTabButton) { model.closeTab(tabID: tab.id) }
                .accessibilityLabel(L10n.closeAccessible(tab.name))
        }
    }
}
