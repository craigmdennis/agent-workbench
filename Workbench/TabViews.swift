import AppKit
import SwiftUI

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

    /// Tabs share the bar equally up to 200 pt. With many open they shrink with
    /// no minimum, so the row never overflows and `plus` stays in the bar (decision 28).
    static func tabWidth(barWidth: CGFloat, leadingInset: CGFloat, count: Int) -> CGFloat {
        let tabs = CGFloat(max(count, 1))
        // `spacing` sits after each tab, the last one before `plus`.
        let free = barWidth - leadingInset - 2 * edge - plusWidth - spacing * tabs
        return max(0, min(maxTabWidth, free / tabs))
    }

    /// The index a tab dragged from `from` by `translation` lands at, when
    /// each tab and the space after it is `step` wide (issue 3).
    static func dropIndex(from: Int, translation: CGFloat, step: CGFloat, count: Int) -> Int {
        guard step > 0 else { return from }
        return min(max(from + Int((translation / step).rounded()), 0), count - 1)
    }

    /// The index a row dragged from `from` by `translation` lands at, for rows
    /// of different heights with `gap` between them. The row passes a
    /// neighbour when it has moved past half of that neighbour.
    static func dropIndex(from: Int, translation: CGFloat, heights: [CGFloat], gap: CGFloat) -> Int {
        var to = from
        var passed: CGFloat = 0
        while translation > 0, to + 1 < heights.count, translation > passed + (heights[to + 1] + gap) / 2 {
            passed += heights[to + 1] + gap
            to += 1
        }
        while translation < 0, to > 0, -translation > passed + (heights[to - 1] + gap) / 2 {
            passed += heights[to - 1] + gap
            to -= 1
        }
        return to
    }

    /// How far a list scrolls in one frame while a dragged row's pointer is at
    /// `pointerY`: within `zone` of the `top` or `bottom` edge, faster nearer
    /// the edge, up to `maxStep`. Past the edge it scrolls at `maxStep`.
    static func autoScrollStep(
        pointerY: CGFloat,
        top: CGFloat,
        bottom: CGFloat,
        zone: CGFloat,
        maxStep: CGFloat
    ) -> CGFloat {
        if pointerY < top + zone { return -maxStep * min(1, (top + zone - pointerY) / zone) }
        if pointerY > bottom - zone { return maxStep * min(1, (pointerY - (bottom - zone)) / zone) }
        return 0
    }

    /// How far the tab at `index` slides aside while another tab is dragged
    /// from `from` to `to`: one step toward the gap the dragged tab left.
    static func slide(index: Int, from: Int, to: Int, step: CGFloat) -> CGFloat {
        if from < index && index <= to { return -step }
        if to <= index && index < from { return step }
        return 0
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
    /// The tab being dragged and how far the pointer has moved (issue 3).
    @State private var drag: (id: UUID, translation: CGFloat)?

    private var activeTabID: UUID? { project.selectedTab?.id }

    /// The dragged tab's start and landing indexes.
    private func dragIndexes(step: CGFloat) -> (from: Int, to: Int)? {
        guard let drag, let from = project.tabs.firstIndex(where: { $0.id == drag.id }) else { return nil }
        return (
            from,
            TabBarLayout.dropIndex(from: from, translation: drag.translation, step: step, count: project.tabs.count)
        )
    }

    /// Chrome's reorder: the dragged tab follows the pointer, the tabs it
    /// passes slide aside, and on release it settles into the gap.
    private func reorderGesture(_ tab: WorkTab, step: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { drag = (tab.id, $0.translation.width) }
            .onEnded { _ in
                let to = dragIndexes(step: step)?.to
                withAnimation(Self.motion) {
                    drag = nil
                    if let to { model.moveTab(tab.id, to: to) }
                }
            }
    }

    private func tabItem(_ tab: WorkTab, index: Int, width: CGFloat) -> some View {
        let step = width + TabBarLayout.spacing
        let dragged = tab.id == drag?.id
        let slide: CGFloat =
            dragIndexes(step: step).map {
                TabBarLayout.slide(index: index, from: $0.from, to: $0.to, step: step)
            } ?? 0
        let offset: CGFloat = dragged ? (drag?.translation ?? 0) : slide
        let canDrag = project.tabs.count > 1
        return TabItemView(
            tab: tab,
            selected: tab.id == activeTabID,
            model: model,
            width: width,
            canDrag: canDrag,
            isDragging: drag != nil,
            focusedTab: $focusedTab
        )
        // The dragged tab covers the tabs it passes.
        .background { if dragged { Rectangle().fill(Theme.Palette.content) } }
        .offset(x: offset)
        .animation(dragged ? nil : Self.motion, value: slide)
        // The only z-index on a tab: a second one inside `TabItemView` set
        // the order instead, so a tab dragged right went under the tabs after it.
        .zIndex(dragged ? 2 : focusedTab == tab.id ? 1 : 0)
        // A lone tab has nowhere to go: a drag on it moves the window (issue 12).
        .simultaneousGesture(reorderGesture(tab, step: step), including: canDrag ? .all : .subviews)
        .probeFrame("tab-\(tab.id.uuidString.prefix(4))")
    }

    static var motion: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : Theme.Motion.tabSlide
    }

    var body: some View {
        GeometryReader { geo in
            let inset = TabBarLayout.leadingInset(barMinX: geo.frame(in: .global).minX)
            let width = TabBarLayout.tabWidth(barWidth: geo.size.width, leadingInset: inset, count: project.tabs.count)
            HStack(spacing: TabBarLayout.spacing) {
                ForEach(Array(project.tabs.enumerated()), id: \.element.id) { index, tab in
                    tabItem(tab, index: index, width: width)
                }
                IconButton(
                    symbol: .add,
                    width: TabBarLayout.plusWidth,
                    height: TabBarLayout.plusHeight,
                    help: L10n.newTab,
                    label: L10n.newTab
                ) { model.addTab() }
                .keyboardFocusable(RoundedRectangle(cornerRadius: Theme.Radius.control)) { model.addTab() }
                .onTab(model.focusTerminal)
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
        .onChange(of: model.tabBarFocusRequested) { _, requested in
            guard requested else { return }
            focusedTab = project.tabs.first?.id
            model.tabBarFocusRequested = false
        }
        .background(Theme.Palette.content)
        .probeFrame("bar")
        #if DEBUG
        .background(TabBarProbe())
        #endif
    }
}

/// Moves the window when dragged and zooms it on a double-click, as the
/// title bar does. The title bar row covers the title bar, so it supplies both.
struct TitleBarDragArea: NSViewRepresentable {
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
    /// More than one tab is open, so a drag on this tab reorders the tabs.
    let canDrag: Bool
    /// A tab is being dragged: no tab shows its rename button (issue 12).
    let isDragging: Bool
    var focusedTab: FocusState<UUID?>.Binding
    @State private var hovering = false
    /// The window held still while the pointer is on this tab.
    @State private var heldWindow: NSWindow?

    private var displayName: String { tab.isNewWork && tab.name.isEmpty ? L10n.newTab : tab.name }
    private var isNarrow: Bool { width < TabBarLayout.narrowTabWidth }
    private var isRenaming: Bool { model.renamingTabID == tab.id }
    private var isLaunching: Bool {
        if case .launching = model.phase(of: tab) { return true }
        return false
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            if tab.isMarkdown {
                Icon(.document, scale: .small)
                    .frame(width: Theme.Size.statusBox, height: Theme.Size.statusBox)
                    .foregroundStyle(Theme.Palette.muted)
                    .accessibilityHidden(true)
            }
            // The agent's status leads the name (spec "Tab status").
            if let status = model.agentStatus[tab.id], let activity = status.activity {
                StatusIndicator(
                    activity: activity,
                    agent: status.agent,
                    since: status.since,
                    forcesStill: model.stillArcs
                )
            }
            if model.agentStatus[tab.id]?.isLooping == true {
                Icon(.loop, scale: .small)
                    .help(L10n.statusLoopTip)
                    .accessibilityLabel(L10n.statusLoopTip)
            }
            // The field takes the name's place exactly; the buttons stay (decision 49).
            Group {
                if isRenaming {
                    RenameField(name: tab.name, accessibilityLabel: L10n.renameTooltip) {
                        model.commitRename(tabID: tab.id, name: $0)
                    } cancel: {
                        model.cancelRename()
                    }
                } else {
                    Text(displayName)
                        .truncationMode(.tail)
                        .help(displayName)
                }
            }
            .lineLimit(1)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .probeFrame("title-\(tab.id.uuidString.prefix(4))")
            if hovering && !isDragging && tab.canRename {
                InlineIconButton(symbol: .rename, help: L10n.renameTooltip, label: L10n.renameAccessible(displayName)) {
                    model.beginRename(tabID: tab.id)
                }
            }
            // The close button shows at all times (decision 13), except while the
            // tab launches and where closing would change nothing (decision 35).
            if !isLaunching && model.canClose(tabID: tab.id) {
                InlineIconButton(symbol: .close, help: L10n.closeTooltip, label: L10n.closeAccessible(displayName)) {
                    model.requestClose(tabID: tab.id)
                }
                .probeFrame("close-\(tab.name)")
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
        .onHover { inside in
            hovering = inside
            holdWindow(inside && canDrag)
        }
        .onChange(of: canDrag) { _, can in holdWindow(hovering && can) }
        .onDisappear { holdWindow(false) }
        .onTapGesture {
            // A click selects the tab; the keyboard focus goes where selection puts it.
            focusedTab.wrappedValue = nil
            model.select(tabID: tab.id)
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.beginRename(tabID: tab.id) })
        // Each tab is one stop in the Tab order (rule 7): Return selects it,
        // Delete closes it, asking first when S11 does.
        // The tab fills the title bar row, so its ring draws just inside the
        // tab's frame, where neither the row nor a neighbour can cut it (decision 48).
        .focusRing(
            RoundedRectangle(cornerRadius: Theme.Radius.control).inset(by: Theme.Focus.outset),
            isFocusable: !isRenaming
        )
        .focused(focusedTab, equals: tab.id)
        // While the name is edited, these keys belong to the field.
        .onKeyPress(.return) {
            guard !isRenaming else { return .ignored }
            model.select(tabID: tab.id)
            return .handled
        }
        // The Delete key types U+007F on a Mac; SwiftUI's `.delete` is U+0008.
        .onKeyPress(keys: [.delete, KeyEquivalent("\u{7F}"), .deleteForward]) { _ in
            guard !isRenaming else { return .ignored }
            model.requestClose(tabID: tab.id)
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The tabs sit in the title bar, where a drag moves the window. While the
    /// pointer is on a tab the window does not move, so a drag reorders the
    /// tabs (issue 3). Empty parts of the row still move it.
    private func holdWindow(_ hold: Bool) {
        if hold {
            let number = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
            heldWindow = NSApp.window(withWindowNumber: number)
            heldWindow?.isMovable = false
        } else {
            heldWindow?.isMovable = true
            heldWindow = nil
        }
    }
}

// MARK: - New-work tab (S2 to S5, S13)

struct NewWorkTabView: View {
    let project: Project
    let tab: WorkTab
    let model: AppModel
    /// The height of the header the tab gets when its terminal starts, and where the folder path is in it.
    let headerHeight: CGFloat
    let headerPath: CGPoint
    @State private var promptEditing = false
    /// The move after the prompt's box is gone. Compact: the step slides up to where the header
    /// has the folder path, and the line under the buttons to the header's hairline, at its width.
    @State private var compact = false
    /// Settled: the launch buttons and the Closed work list are gone, before the line
    /// reaches the buttons.
    @State private var settled = false
    /// Grey shapes hold the place of the header's badges, from the end of the move.
    @State private var skeletons = false
    @State private var promptFrame = CGRect.zero
    @State private var buttonFrames: [Launcher: CGRect] = [:]
    /// The prompt's box on its way into a launch button.
    @State private var digitize: PromptDigitize?
    /// True once the box left, until the launch ends.
    @State private var promptSent = false
    /// The button that started the work: its border is lit until the launch ends.
    @State private var litLauncher: Launcher?
    @State private var launched: Launcher?
    @State private var promptTextView = PromptTextViewBox()
    @AppStorage(AppSettings.launchAnimation) private var launchAnimation = AppSettings.launchAnimationDefault

    nonisolated static let space = "newWork"

    private var isGit: Bool { model.isRepository(project) }
    /// A repository with no commits has no branch for a worktree to start from.
    private var canCreateWorktree: Bool { model.canCreateWorktree(project) }
    private var draft: NewWorkDraft { model.draft(for: tab.id) }
    private var launching: LaunchProgress? {
        if case .launching(let progress) = model.phase(of: tab) { return progress }
        return nil
    }
    /// S4: unchecked, and another tab of the project runs in the main checkout.
    private var otherMainCheckoutTab: WorkTab? {
        guard isGit, !draft.createWorktree else { return nil }
        return model.agentInMainCheckout(of: project.id, excluding: tab.id)
    }

    // Concept `.newwork`: the parts stack from the top left.
    // The tab scrolls as one, with the elastic bounce (decision 75).
    var body: some View {
        PanelScrollView(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: compact ? 0 : Theme.Spacing.section) {
                if !compact { prompt }

                // Compact: the step is where the header has the folder path, and this block
                // has the header's height, so the line is at the header's hairline.
                VStack(alignment: .leading, spacing: Theme.Spacing.section) {
                    // The step replaces the line while the work starts. The line keeps
                    // its place, so nothing under it moves.
                    ZStack(alignment: .leading) {
                        location
                            .opacity(launching == nil ? 1 : 0)
                            .accessibilityHidden(launching != nil)
                        if let launching {
                            LaunchProgressLine(progress: launching)
                        }
                    }
                    // Compact: the step moves right, to the path's place after the badges.
                    .padding(.leading, compact ? headerPath.x - Theme.Spacing.tabHeader.leading : 0)
                    .overlay(alignment: .topLeading) {
                        PillSkeletons(branch: isGit && draft.createWorktree, agent: launched == .claude)
                            .fixedSize()
                            .offset(y: Theme.Spacing.tabHeader.top - headerPath.y)
                            .opacity(skeletons ? 1 : 0)
                    }

                    if !compact { warnings }

                    // Return in the prompt starts the first button, which shows
                    // the Return key (issues 6 and 7). The user sets the order by dragging.
                    LaunchButtons(model: model, tabID: tab.id, tooltip: tooltip(for:), lit: litLauncher, launch: launch)
                    {
                        buttonFrames[$0] = $1
                    }
                    .opacity(settled ? 0 : 1)
                }
                .padding(.top, compact ? headerPath.y : 0)
                .frame(height: compact ? headerHeight - Theme.Spacing.hairline : nil, alignment: .topLeading)

                status

                ClosedWorkSection(
                    project: project,
                    newWorkTab: tab,
                    model: model,
                    lineOutset: compact ? Theme.Spacing.page.leading : 0,
                    listOpacity: settled ? 0 : 1
                )
            }
            .disabled(launching != nil)
            .overlay {
                if let digitize {
                    PromptDigitizeView(effect: digitize) { self.digitize = nil }
                }
            }
            .coordinateSpace(.named(Self.space))
            .padding(compact ? Theme.Spacing.page.top(0) : Theme.Spacing.page)
        }
        .onAppear { promptEditing = true }
        // The effect ended. Here and not in the effect's closure, which holds the
        // values from the frame the effect started in: the header's height was 0 then.
        .onChange(of: digitize == nil) {
            guard digitize == nil, promptSent, launching != nil else { return }
            litLauncher = launched
            guard headerHeight > 0 else { return }
            // One move for the line. The buttons fade faster than the line reaches them.
            withAnimation(Theme.Motion.launch) { compact = true }
            withAnimation(Theme.Motion.launchFade) { settled = true }
            // The shapes are fully in as the step stops.
            withAnimation(Theme.Motion.launchFade.delay(Theme.Motion.launchDuration - Theme.Motion.launchFadeDuration))
            {
                skeletons = true
            }
        }
        // A launch that failed shows the prompt again.
        .onChange(of: launching == nil) {
            if launching == nil {
                digitize = nil
                promptSent = false
                litLauncher = nil
                compact = false
                settled = false
                skeletons = false
            }
        }
    }

    private var prompt: some View {
        PromptField(
            text: promptBinding,
            isEditing: $promptEditing,
            accessibilityLabel: L10n.promptLabel,
            placeholder: L10n.promptPlaceholder,
            onTextView: { [promptTextView] in promptTextView.view = $0 }
        ) {
            launch(model.store.launchers.first ?? .terminal)
        }
        // `PromptDigitizeView` draws the box while it leaves, and nothing of it stays.
        .opacity(promptSent ? 0 : 1)
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .named(Self.space))
        } action: {
            promptFrame = $0
        }
        .probeFrame("prompt")
    }

    /// The warnings between the worktree option and the launch buttons.
    @ViewBuilder private var warnings: some View {
        // S4: another tab already runs in the main checkout.
        if isGit, let other = otherMainCheckoutTab {
            MainCheckoutWarning(otherName: other.name)
        }

        // Spec "Checkout warnings": the main checkout has uncommitted
        // files on a branch other than the default branch.
        if isGit, draft.createWorktree, let hint = model.newWorktreeHint(for: project) {
            Hint(hint)
        }
        if isGit, !draft.createWorktree, let notice = model.mainCheckoutNotice(for: project) {
            Notice(title: notice.title, message: notice.body)
        }

        // `gh` is missing or signed out, so no merge can be found.
        if isGit, let notice = model.gitHubNotice {
            CheckoutWarningView(
                title: notice.title,
                message: notice.body,
                run: model.logInButton(notice.logIn, projectID: project.id)
            )
        }
    }

    /// Starts the work, and sends the prompt's box into the launcher's button.
    private func launch(_ launcher: Launcher) {
        model.launch(tabID: tab.id, launcher: launcher)
        guard case .launching = model.phase(of: tab) else { return }
        launched = launcher
        // With no effect to wait for, the button is lit at once.
        litLauncher = launcher
        guard launchAnimation, let target = buttonFrames[launcher], let textView = promptTextView.view else { return }
        digitize = PromptDigitize(textView: textView, source: promptFrame, target: target, isEditing: promptEditing)
        promptSent = digitize != nil
        guard promptSent else { return }
        litLauncher = nil
        // The terminal waits for the effect and the move after it, so it never shows under them.
        model.holdTerminal(tabID: tab.id, for: PromptDigitize.duration + Theme.Motion.launchDuration)
    }

    private var promptBinding: Binding<String> {
        Binding(get: { draft.prompt }, set: { model.drafts[tab.id, default: NewWorkDraft()].prompt = $0 })
    }

    private var worktreeBinding: Binding<Bool> {
        Binding(
            get: { draft.createWorktree },
            set: { model.drafts[tab.id, default: NewWorkDraft()].createWorktree = $0 }
        )
    }

    // S2, S3, S4: where the work runs. Concept `.row`: the hint, or the
    // warning in its place, sits beside the checkbox.
    @ViewBuilder
    private var location: some View {
        if canCreateWorktree {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.ml) {
                Toggle(L10n.createWorktree, isOn: worktreeBinding)
                    .toggleStyle(.checkbox)
                    .keyboardFocusable(RoundedRectangle(cornerRadius: Theme.Radius.control)) {
                        worktreeBinding.wrappedValue.toggle()
                    }
                    .fixedSize()
                    .probeFrame("checkbox")
                Hint(draft.createWorktree ? L10n.hintWorktree : L10n.hintMainCheckout)
            }
        } else if isGit {
            Hint(L10n.noCommitsLine)
        } else {
            Hint(L10n.noGitLine)
        }
    }

    private func tooltip(for launcher: Launcher) -> String {
        Self.tooltip(
            for: launcher,
            isGit: isGit,
            canCreateWorktree: canCreateWorktree,
            createWorktree: draft.createWorktree
        )
    }

    /// A launch button's tooltip: where it starts the work. A repository with
    /// no commit gets no worktree, so its tooltips name the main checkout (1ec1c94).
    static func tooltip(for launcher: Launcher, isGit: Bool, canCreateWorktree: Bool, createWorktree: Bool) -> String {
        let place = isGit ? (canCreateWorktree && createWorktree ? 0 : 1) : 2
        switch (launcher, place) {
        case (.terminal, 0): return L10n.tipTerminalWorktree
        case (.claude, 0): return L10n.tipClaudeWorktree
        case (.terminal, 1): return L10n.tipTerminalMain
        case (.claude, 1): return L10n.tipClaudeMain
        case (.terminal, _): return L10n.tipTerminalFolder
        case (.claude, _): return L10n.tipClaudeFolder
        case (.custom(let line), _):
            let name = launcher.displayName
            let tip =
                place == 0
                ? L10n.tipAgentWorktree(name) : place == 1 ? L10n.tipAgentMain(name) : L10n.tipAgentFolder(name)
            return "\(tip)\n\(line)"
        }
    }

    // S13 error.
    @ViewBuilder
    private var status: some View {
        if launching == nil, let failure = model.launchErrors[tab.id] {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(failure.noCommits ? L10n.worktreeNoCommits : L10n.worktreeErrorTitle)
                    .foregroundStyle(Theme.Palette.error)
                if !failure.message.isEmpty {
                    Text(failure.message)
                        .font(Theme.Typography.hint)
                        .foregroundStyle(Theme.Palette.muted)
                        .textSelection(.enabled)
                }
                Hint(failure.noCommits ? L10n.worktreeNoCommitsBody : L10n.worktreeErrorBody)
            }
        }
    }
}

/// Holds the prompt's system text view without keeping it alive.
@MainActor final class PromptTextViewBox {
    weak var view: NSTextView?
}

/// S5 progress: a spinner and the launch's current step, in place of the
/// new-work tab's checkbox line. A tab an agent opened shows this line alone
/// while it launches.
struct LaunchProgressLine: View {
    let progress: LaunchProgress

    var body: some View {
        // The spinner takes a checkbox's box and its gap to the label (measured on
        // macOS 27), so the step's text starts where the checkbox's label does.
        HStack(spacing: Theme.Spacing.s) {
            ProgressView().controlSize(.small).frame(width: 15, height: 15)
            switch progress {
            case .naming:
                Text(L10n.progressNaming)
            case .fetching(let remote):
                Text(L10n.progressFetching(remote))
            case .worktree:
                Text(L10n.progressWorktree)
                    .accessibilityLabel(L10n.progressWorktreeAccessible)
            case .starting(let agent):
                Text(L10n.progressStarting(agent))
            }
        }
        .font(Theme.Typography.hint)
        .foregroundStyle(Theme.Palette.muted)
    }
}

extension EdgeInsets {
    /// These insets with another top.
    fileprivate func top(_ top: CGFloat) -> EdgeInsets {
        EdgeInsets(top: top, leading: leading, bottom: bottom, trailing: trailing)
    }
}

// MARK: - Tab header (S6, S7, S14)

/// Concept `.thead`: the badges and the folder on one line. The
/// folder and branch are the ones the agent works in now (spec "Current
/// folder and branch"), with the folder it moved from under the path.
/// Grey shapes in the place of the header's badges while work starts. Hidden badges give the sizes.
struct PillSkeletons: View {
    let branch: Bool
    let agent: Bool
    /// The seconds the lighter band takes to cross the shapes.
    private static let period: TimeInterval = 1.2

    var body: some View {
        shapes
            // A lighter band crosses the shapes from left to right while the work loads. The
            // clock places it: a repeating animation stops when the shapes change width.
            .overlay {
                TimelineView(.animation) { context in
                    let turn = context.date.timeIntervalSinceReferenceDate / Self.period
                    GeometryReader { geometry in
                        Rectangle()
                            .fill(Theme.Palette.text)
                            .mask(
                                LinearGradient(
                                    colors: [.clear, .black, .clear],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .offset(x: (2 * (turn - turn.rounded(.down)) - 1) * geometry.size.width)
                    }
                }
            }
            .mask(shapes)
            .opacity(0.4)
            .accessibilityHidden(true)
    }

    private var shapes: some View {
        HStack(spacing: Theme.Spacing.ml) {
            shape(Pill(symbol: .worktree, help: "", accessibilityLabel: ""))
            if branch { shape(Pill(symbol: .branch, text: "branch-name", help: "", accessibilityLabel: "")) }
            if agent { shape(Pill(symbol: .claude, text: L10n.agentClaude, help: "", accessibilityLabel: "")) }
        }
    }

    private func shape(_ pill: Pill) -> some View {
        // A bar as tall as the badge's capitals, centred in the badge's frame.
        pill.hidden().overlay(Capsule().fill(Theme.Palette.muted).frame(height: 9))
    }
}

struct TabHeaderView: View {
    let tab: WorkTab
    let model: AppModel
    /// The height the new-work tab kept for this header, until the notices show.
    var reservedHeight: CGFloat = 0
    /// Receives where the folder path starts, from the header's top left corner.
    var onPathOrigin: (CGPoint) -> Void = { _ in }
    /// False at first in a header that follows a launch: the path shows at once, where
    /// the launch's step was, then the badges fade in, then the notices.
    @State private var badgesShown: Bool
    @State private var noticesShown: Bool

    nonisolated private static let space = "tabHeader"

    init(
        tab: WorkTab,
        model: AppModel,
        reservedHeight: CGFloat = 0,
        onPathOrigin: @escaping (CGPoint) -> Void = { _ in }
    ) {
        self.tab = tab
        self.model = model
        self.reservedHeight = reservedHeight
        self.onPathOrigin = onPathOrigin
        let shown = !model.headerReveals.contains(tab.id)
        _badgesShown = State(initialValue: shown)
        _noticesShown = State(initialValue: shown)
    }

    private var path: String { tab.liveFolderPath ?? "" }

    /// The folder's path after the Finder symbol, which opens the folder in Finder. A long path
    /// loses the middle of its parent folders first, and the middle of the folder's name last.
    private var folderButton: some View {
        let shown = (path as NSString).abbreviatingWithTildeInPath
        let name = (shown as NSString).lastPathComponent
        let parents = shown.hasSuffix(name) ? String(shown.dropLast(name.count)) : ""
        return Button {
            // A program in the terminal sets this path (OSC 7), so the click follows the link
            // rules: only a folder opens, and anything else, such as an app, shows in Finder.
            switch GhosttyRuntime.linkAction(path) {
            case .open(let url) where (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true:
                NSWorkspace.shared.open(url)
            case .open(let url), .preview(let url), .reveal(let url):
                NSWorkspace.shared.activateFileViewerSelecting([url])
            case .ignore:
                break
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Icon(.finder, scale: .small)
                HStack(spacing: 0) {
                    Text(parents).truncationMode(.middle)
                    Text(parents.isEmpty ? shown : name).truncationMode(.middle).layoutPriority(1)
                }
                .lineLimit(1)
            }
            .font(Theme.Typography.path)
        }
        .buttonStyle(HoverButtonStyle())
        // The badges keep their width; the path takes the rest of the row.
        .layoutPriority(-1)
        .help(L10n.pathTooltip)
        .accessibilityLabel(L10n.pathAccessible(path))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.ml) {
            HStack(spacing: Theme.Spacing.ml) {
                ZStack(alignment: .leading) {
                    HStack(spacing: Theme.Spacing.ml) {
                        KindBadge(kind: KindBadge.Kind(tab.liveKind), branch: tab.liveBranch)
                        if tab.liveKind != .mainCheckout, let branch = tab.liveBranch {
                            Pill(
                                symbol: .branch,
                                text: branch,
                                help: L10n.branchTooltip(branch),
                                accessibilityLabel: L10n.branchTooltip(branch)
                            )
                        }
                        if tab.agent == .claude {
                            Pill(
                                symbol: .claude,
                                text: L10n.agentClaude,
                                help: L10n.agentTooltip(L10n.agentClaude),
                                accessibilityLabel: L10n.agentTooltip(L10n.agentClaude)
                            )
                        }
                    }
                    .opacity(badgesShown ? 1 : 0)
                    // The same shapes the new-work tab showed, until the badges are in.
                    if !badgesShown {
                        PillSkeletons(
                            branch: tab.liveKind != .mainCheckout && tab.liveBranch != nil,
                            agent: tab.agent == .claude
                        )
                        .transition(.opacity)
                    }
                }
                folderButton
                    .onGeometryChange(for: CGPoint.self) {
                        $0.frame(in: .named(Self.space)).origin
                    } action: {
                        onPathOrigin($0)
                    }
            }
            if let start = tab.movedFrom {
                Text(L10n.movedFrom((start as NSString).abbreviatingWithTildeInPath))
                    .font(Theme.Typography.path)
                    .foregroundStyle(Theme.Palette.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if noticesShown { notices }
        }
        .padding(Theme.Spacing.tabHeader)
        .frame(maxWidth: .infinity, minHeight: noticesShown ? nil : reservedHeight, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
        .overlay(alignment: .bottom) { Hairline() }
        .onAppear {
            guard !badgesShown else { return }
            model.headerReveals.remove(tab.id)
            withAnimation(Theme.Motion.launch) { badgesShown = true }
            withAnimation(Theme.Motion.launch.delay(Theme.Motion.launchDuration)) { noticesShown = true }
        }
    }

    /// The warnings under the path.
    @ViewBuilder private var notices: some View {
        if let warning = model.fetchWarnings[tab.id] {
            Notice(
                title: L10n.fetchWarning(warning.remote, warning.defaultBranch),
                accessibilityLabel: L10n.fetchWarningAccessible(warning.remote, warning.defaultBranch)
            )
        }
        if let text = model.checkoutWarning(for: tab) {
            checkoutWarning(text)
        }
        // `gh` is missing or signed out, so this checkout's merge warning cannot show.
        if let notice = model.gitHubNotice(for: tab) {
            let folder = ((model.checkoutState(of: tab)?.path ?? path) as NSString).lastPathComponent
            CheckoutWarningView(
                title: notice.title,
                message: notice.body,
                run: model.logInButton(notice.logIn, projectID: model.store.project(containingTab: tab.id)?.id),
                dismiss: CheckoutWarningView.Dismiss(folderName: folder) {
                    model.dismissGitHubNotice(tabID: tab.id)
                }
            )
        }
    }

    private func checkoutWarning(_ text: CheckoutWarningText) -> some View {
        let folder = (model.checkoutState(of: tab)?.path ?? path) as NSString
        return CheckoutWarningView(
            title: text.title,
            message: text.body,
            fix: model.fixAgent(for: tab).map { agent in
                CheckoutWarningView.Fix(
                    agent: agent,
                    folderName: folder.lastPathComponent,
                    help: L10n.fixTooltip(agent: agent.name, prompt: text.prompt),
                    isWaiting: model.fixWaits(tabID: tab.id),
                    isPasted: model.fixIsPasted(tabID: tab.id)
                ) {
                    model.pasteFix(tabID: tab.id)
                }
            },
            dismiss: CheckoutWarningView.Dismiss(folderName: folder.lastPathComponent) {
                model.dismissWarning(key: CheckoutWarningKey.tab(tab.id), folder: tab.liveFolderPath)
            }
        )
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
        MessagePanel(
            title: L10n.missingTitle(folder: tab.folderName, parent: tab.folderParentPath),
            message: L10n.missingTabBody
        ) {
            FocusableButton(L10n.closeTabButton) { model.closeTab(tabID: tab.id) }
                .accessibilityLabel(L10n.closeAccessible(tab.name))
        }
    }
}
