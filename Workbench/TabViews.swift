import SwiftUI
import AppKit

// MARK: - Tab bar (S1, S8, S9, S10, S11)

/// The tab bar's sizes, outside the view so they can be tested.
enum TabBarLayout {
    static let maxTabWidth: CGFloat = 200
    static let plusWidth: CGFloat = 28
    static let spacing: CGFloat = 2
    static let edge: CGFloat = 6
    /// The traffic lights and the sidebar toggle at the start of the title bar.
    /// Measured on macOS 26: the toggle's glass platter ends at x = 144.
    static let windowControlsWidth: CGFloat = 144
    /// The bar's height when the title bar reports none.
    static let minHeight: CGFloat = 34
    static let tabHeight: CGFloat = 26
    static let tabPadding: CGFloat = 8
    /// Below this width a tab takes `Theme.Spacing.tight` padding, so the close button keeps its place.
    static let narrowTabWidth: CGFloat = 40
    static let plusHeight: CGFloat = 24
    static let iconButtonSize: CGFloat = 16

    /// Tabs share the bar equally up to 200 pt. With many open they shrink with
    /// no minimum, so the row never overflows and `plus` stays in the bar (decision 28).
    static func tabWidth(barWidth: CGFloat, leadingInset: CGFloat, count: Int) -> CGFloat {
        let tabs = CGFloat(max(count, 1))
        // `spacing` sits after each tab, the last one before `plus`.
        let free = barWidth - leadingInset - 2 * edge - plusWidth - spacing * tabs
        return max(0, min(maxTabWidth, free / tabs))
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
    @ObservedObject var model: AppModel
    var height = TabBarLayout.minHeight
    @FocusState private var focusedTab: UUID?

    private var activeTabID: UUID? { project.selectedTab?.id }

    private var showsTerminal: Bool {
        project.selectedTab.map(model.showsTerminal) ?? false
    }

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
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            // Empty parts of the row still move and zoom the window.
            .background(TitleBarDragArea())
        }
        .frame(height: height)
        .onChange(of: focusedTab) { _, id in model.focusedTabID = id }
        .terminalChrome(model: model, active: showsTerminal)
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
    @ObservedObject var model: AppModel
    let width: CGFloat
    var focusedTab: FocusState<UUID?>.Binding
    @State private var hovering = false
    @State private var draftName = ""
    @FocusState private var fieldFocused: Bool

    private var displayName: String { tab.isNewWork && tab.name.isEmpty ? L10n.newTab : tab.name }
    private var isRenaming: Bool { model.renamingTabID == tab.id }
    private var isLaunching: Bool {
        if case .launching = model.phase(of: tab) { return true }
        return false
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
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
                    .overlay(alignment: .bottom) { Rectangle().frame(height: Theme.Spacing.hairline) }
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
        .font(.callout)
        // Many open tabs leave little room: the close button keeps its place.
        .padding(.horizontal, width < TabBarLayout.narrowTabWidth ? Theme.Spacing.tight : TabBarLayout.tabPadding)
        .frame(width: width, height: TabBarLayout.tabHeight)
        .background(HoverFill(opacity: selected ? Theme.Fill.selected : hovering ? Theme.Fill.hover : 0))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.item))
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
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: Theme.Radius.item))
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

/// A borderless symbol button with a hover fill: `plus`, close and rename.
private struct IconButton: View {
    let symbol: Theme.Symbol
    let width: CGFloat
    let height: CGFloat
    let help: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(symbol).frame(width: width, height: height)
        }
        .buttonStyle(HoverButtonStyle())
        .help(help)
        .accessibilityLabel(label)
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
    @ObservedObject var model: AppModel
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

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            TextField(L10n.promptPlaceholder, text: promptBinding, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(3...8)
                .focused($promptFocused)
                .padding(Theme.Spacing.ml)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(Color(nsColor: .separatorColor)))
                .accessibilityLabel(L10n.promptLabel)

            location

            HStack(spacing: Theme.Spacing.l) {
                launchButton(.terminal)
                launchButton(.claude)
            }

            status
        }
        .disabled(launching != nil)
        .padding(Theme.Spacing.xxl)
        .frame(maxWidth: Theme.Size.formWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { DispatchQueue.main.async { promptFocused = true } }
    }

    private var promptBinding: Binding<String> {
        Binding(get: { draft.prompt }, set: { model.drafts[tab.id, default: NewWorkDraft()].prompt = $0 })
    }

    private var worktreeBinding: Binding<Bool> {
        Binding(get: { draft.createWorktree }, set: { model.drafts[tab.id, default: NewWorkDraft()].createWorktree = $0 })
    }

    // S2, S3, S4: where the work runs.
    @ViewBuilder
    private var location: some View {
        if isGit {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Toggle(L10n.createWorktree, isOn: worktreeBinding)
                    .toggleStyle(.checkbox)
                    .keyboardFocusable { worktreeBinding.wrappedValue.toggle() }
                if let other = otherMainCheckoutTab {
                    MainCheckoutWarning(otherName: other.name)
                } else {
                    Text(draft.createWorktree ? L10n.hintWorktree : L10n.hintMainCheckout)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.leading, Theme.Spacing.checkboxIndent)
                }
            }
        } else {
            Text(L10n.noGitLine)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func launchButton(_ agent: TabAgent) -> some View {
        FocusableButton {
            model.launch(tabID: tab.id, agent: agent)
        } label: {
            HStack(spacing: Theme.Spacing.s) {
                Image(agent.symbol)
                    .foregroundStyle(agent == .claude ? AnyShapeStyle(Theme.Palette.claude) : AnyShapeStyle(.primary))
                Text(agent.displayName)
            }
            .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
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
            .font(.callout)
            .foregroundStyle(.secondary)
        } else if let error = model.launchErrors[tab.id] {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(error.isEmpty ? L10n.worktreeErrorEmpty : L10n.worktreeError(error))
                    .foregroundStyle(Theme.Palette.error)
                    .textSelection(.enabled)
                Text(L10n.worktreeErrorBody)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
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
        .font(.callout)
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
                Text(L10n.mainInUseBody).foregroundStyle(.secondary)
            }
        }
        .padding(.leading, Theme.Spacing.checkboxIndent)
    }
}

// MARK: - Tab header (S6, S7, S14)

struct TabHeaderView: View {
    let tab: WorkTab
    @ObservedObject var model: AppModel

    private var path: String { tab.folderPath ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(spacing: Theme.Spacing.ml) {
                kindBadge
                if tab.kind != .mainCheckout, let branch = tab.branch {
                    HeaderBadge(symbol: .branch, text: branch, help: L10n.branchTooltip(branch),
                                accessibilityLabel: L10n.branchTooltip(branch))
                }
                if tab.agent == .claude {
                    HeaderBadge(symbol: .claude, text: L10n.agentClaude, help: L10n.agentTooltip(L10n.agentClaude),
                                accessibilityLabel: L10n.agentTooltip(L10n.agentClaude))
                }
                Text((path as NSString).abbreviatingWithTildeInPath)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(L10n.pathTooltip)
                    .accessibilityLabel(L10n.pathAccessible(path))
                Spacer(minLength: 0)
            }
            if let warning = model.fetchWarnings[tab.id] {
                WarningLabel(accessibilityLabel: L10n.fetchWarningAccessible(warning.remote, warning.defaultBranch)) {
                    Text(L10n.fetchWarning(warning.remote, warning.defaultBranch))
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var kindBadge: some View {
        switch tab.kind {
        case .worktree:
            HeaderBadge(symbol: .worktree, help: L10n.badgeWorktree, accessibilityLabel: L10n.badgeWorktree)
        case .mainCheckout:
            HeaderBadge(symbol: .branch, text: tab.branch ?? "", style: AnyShapeStyle(Theme.Palette.mainCheckout),
                        help: L10n.badgeMainTooltip, accessibilityLabel: L10n.badgeMainAccessible(tab.branch ?? ""))
        default:
            HeaderBadge(symbol: .folder, help: L10n.badgeFolder, accessibilityLabel: L10n.badgeFolder)
        }
    }
}

/// A symbol, with text when it names something, in the tab header (S6, S7).
private struct HeaderBadge: View {
    let symbol: Theme.Symbol
    var text: String?
    var style = AnyShapeStyle(.secondary)
    let help: String
    let accessibilityLabel: String

    var body: some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(symbol)
            if let text {
                Text(text).lineLimit(1).truncationMode(.middle)
            }
        }
        .font(.callout)
        .foregroundStyle(style)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }
}

// MARK: - S15 command not found

struct CommandNotFoundView: View {
    let tab: WorkTab
    let command: String
    @ObservedObject var model: AppModel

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
    @ObservedObject var model: AppModel

    var body: some View {
        MessagePanel(title: L10n.missingTitle(folder: tab.folderName, parent: tab.folderParentPath),
                     message: L10n.missingTabBody) {
            FocusableButton(L10n.closeTabButton) { model.closeTab(tabID: tab.id) }
                .accessibilityLabel(L10n.closeAccessible(tab.name))
        }
    }
}
