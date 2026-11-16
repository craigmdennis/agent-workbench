import SwiftUI
import AppKit

// MARK: - Tab bar (S1, S8, S9, S10, S11)

/// The tab bar sits in the window's title bar row, above the content column
/// (decision 15). `height` is the title bar's height; `leadingInset` clears the
/// traffic lights and the sidebar toggle while the sidebar is hidden.
struct TabBarView: View {
    let project: Project
    @ObservedObject var model: AppModel
    var height: CGFloat = 34
    var leadingInset: CGFloat = 0

    private let maxTabWidth: CGFloat = 200
    private let minTabWidth: CGFloat = 80
    private let plusWidth: CGFloat = 28
    private let spacing: CGFloat = 2

    private var activeTabID: UUID? { project.selectedTab?.id }

    private var showsTerminal: Bool {
        project.selectedTab.map(model.showsTerminal) ?? false
    }

    var body: some View {
        GeometryReader { geo in
            // Tabs share the width equally, up to a maximum.
            let count = CGFloat(max(project.tabs.count, 1))
            let share = (geo.size.width - leadingInset - plusWidth - spacing * (count + 1) - 12) / count
            let width = min(maxTabWidth, max(minTabWidth, share))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: spacing) {
                    ForEach(project.tabs) { tab in
                        TabItemView(tab: tab, selected: tab.id == activeTabID, model: model)
                            .frame(width: width)
                            .probeFrame("tab-\(tab.id.uuidString.prefix(4))")
                    }
                    Button { model.addTab() } label: {
                        Image(systemName: "plus").frame(width: plusWidth, height: 24)
                    }
                    .buttonStyle(.plain)
                    .help(L10n.newTab)
                    .accessibilityLabel(L10n.newTab)
                    .probeFrame("plus")
                }
                .padding(.leading, 6 + leadingInset)
                .padding(.trailing, 6)
                .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .leading)
                // Empty parts of the row still move and zoom the window.
                .background(TitleBarDragArea())
            }
            // The row is inside the title bar's safe area, and the scroll view
            // would otherwise inset its content by it and draw a scroll-edge
            // effect over the bar's top edge.
            .contentMargins(0, for: .scrollContent)
            .scrollEdgeEffectHidden(true, for: .all)
        }
        .frame(height: height)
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

struct TabItemView: View {
    let tab: WorkTab
    let selected: Bool
    @ObservedObject var model: AppModel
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
        HStack(spacing: 4) {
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
                    .overlay(alignment: .bottom) { Rectangle().frame(height: 1) }
                    .onAppear {
                        draftName = tab.name
                        DispatchQueue.main.async { fieldFocused = true }
                    }
            } else {
                Text(displayName)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(displayName)
            }
            if !isRenaming {
                if hovering && !tab.isNewWork {
                    Button { model.beginRename(tabID: tab.id) } label: {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(.plain)
                    .help(L10n.renameTooltip)
                    .accessibilityLabel(L10n.renameAccessible(displayName))
                }
                // The close button shows at all times (decision 13), except while the tab launches.
                if !isLaunching {
                    Button { model.requestClose(tabID: tab.id) } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .help(L10n.closeTooltip)
                    .accessibilityLabel(L10n.closeAccessible(displayName))
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.primary.opacity(selected ? 0.14 : hovering ? 0.07 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.select(tabID: tab.id) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.beginRename(tabID: tab.id) })
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
        VStack(alignment: .leading, spacing: 16) {
            TextField(L10n.promptPlaceholder, text: promptBinding, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(3...8)
                .focused($promptFocused)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor)))
                .accessibilityLabel(L10n.promptLabel)

            location

            HStack(spacing: 12) {
                launchButton(.terminal)
                launchButton(.claude)
            }

            status
        }
        .disabled(launching != nil)
        .padding(24)
        .frame(maxWidth: 520)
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
            VStack(alignment: .leading, spacing: 4) {
                Toggle(L10n.createWorktree, isOn: worktreeBinding)
                    .toggleStyle(.checkbox)
                if let other = otherMainCheckoutTab {
                    MainCheckoutWarning(otherName: other.name)
                } else {
                    Text(draft.createWorktree ? L10n.hintWorktree : L10n.hintMainCheckout)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 20)
                }
            }
        } else {
            Text(L10n.noGitLine)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func launchButton(_ agent: TabAgent) -> some View {
        Button {
            model.launch(tabID: tab.id, agent: agent)
        } label: {
            HStack(spacing: 6) {
                switch agent {
                case .terminal:
                    Image(systemName: "terminal")
                case .claude:
                    SymbolIcon(shape: Symbols.claude, size: 14)
                        .foregroundStyle(Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255))
                }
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
            HStack(spacing: 8) {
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
            VStack(alignment: .leading, spacing: 4) {
                Text(error.isEmpty ? L10n.worktreeErrorEmpty : L10n.worktreeError(error))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                Text(L10n.worktreeErrorBody)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A warning is yellow and carries a symbol, so colour is not the only signal.
struct MainCheckoutWarning: View {
    let otherName: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.mainInUseTitle(otherName)).bold()
                Text(L10n.mainInUseBody).foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.leading, 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(L10n.mainInUseAccessible(otherName)). \(L10n.mainInUseBody)")
    }
}

// MARK: - Tab header (S6, S7, S14)

struct TabHeaderView: View {
    let tab: WorkTab
    @ObservedObject var model: AppModel

    private var path: String { tab.folderPath ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                kindBadge
                if tab.kind != .mainCheckout, let branch = tab.branch { branchBadge(branch) }
                if tab.agent == .claude { agentBadge }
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
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text(L10n.fetchWarning(warning.remote, warning.defaultBranch))
                }
                .font(.callout)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.fetchWarningAccessible(warning.remote, warning.defaultBranch))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var kindBadge: some View {
        switch tab.kind {
        case .worktree:
            SymbolIcon(shape: Symbols.worktree, size: 13).foregroundStyle(.secondary)
                .help(L10n.badgeWorktree).accessibilityLabel(L10n.badgeWorktree)
        case .mainCheckout:
            HStack(spacing: 4) {
                SymbolIcon(shape: Symbols.gitBranch)
                Text(tab.branch ?? "")
            }
            .font(.callout)
            .foregroundStyle(.orange)
            .help(L10n.badgeMainTooltip)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.badgeMainAccessible(tab.branch ?? ""))
        default:
            Image(systemName: "folder").foregroundStyle(.secondary)
                .help(L10n.badgeFolder).accessibilityLabel(L10n.badgeFolder)
        }
    }

    private func branchBadge(_ branch: String) -> some View {
        HStack(spacing: 4) {
            SymbolIcon(shape: Symbols.gitBranch)
            Text(branch).lineLimit(1).truncationMode(.middle)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .help(L10n.branchTooltip(branch))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.branchTooltip(branch))
    }

    private var agentBadge: some View {
        HStack(spacing: 4) {
            SymbolIcon(shape: Symbols.claude)
            Text(L10n.agentClaude)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .help(L10n.agentTooltip(L10n.agentClaude))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.agentTooltip(L10n.agentClaude))
    }
}

// MARK: - S15 command not found

struct CommandNotFoundView: View {
    let tab: WorkTab
    let command: String
    @ObservedObject var model: AppModel

    var body: some View {
        TabErrorView(title: L10n.commandNotFound(command), message: L10n.commandNotFoundBody) {
            Button(L10n.tryAgain) { model.retryAgent(tabID: tab.id) }
                .accessibilityLabel(L10n.tryAgainAccessible(command))
        }
    }
}

// MARK: - S17 tab folder missing

struct MissingTabFolderView: View {
    let tab: WorkTab
    @ObservedObject var model: AppModel

    var body: some View {
        TabErrorView(title: L10n.missingTitle(folder: tab.folderName, parent: tab.folderParentPath),
                     message: L10n.missingTabBody) {
            Button(L10n.closeTabButton) { model.closeTab(tabID: tab.id) }
                .accessibilityLabel(L10n.closeAccessible(tab.name))
        }
    }
}

/// A red error in place of the terminal: it states the error and offers one action.
struct TabErrorView<Action: View>: View {
    let title: String
    let message: String
    @ViewBuilder let action: Action

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.red)
            Text(title)
                .font(.title3)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            action
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if DEBUG
/// Debug only: frames of the tab bar's parts in window coordinates (top left).
@MainActor enum ProbeFrames { static var frames: [String: CGRect] = [:] }

extension View {
    func probeFrame(_ name: String) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ProbeFrames.frames[name] = $0 }
    }
}
#else
extension View { func probeFrame(_ name: String) -> some View { self } }
#endif

#if DEBUG
/// Debug only: with `-probeLog <path>`, writes the tab bar's frame in window
/// coordinates and the view that a click on its first tab reaches.
struct TabBarProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        guard let path = UserDefaults.standard.string(forKey: "probeLog") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            guard let window = view.window, let frame = view.superview.map({ $0.convert($0.bounds, to: nil) }),
                  let root = window.contentView?.superview else { return }
            let point = NSPoint(x: frame.minX + 60, y: frame.midY)
            let hit = root.hitTest(root.convert(point, from: nil))
            var chain: [String] = []
            var v = hit
            while let c = v { chain.append(String(describing: type(of: c))); v = c.superview }
            let parts = ProbeFrames.frames.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
            var scrolls: [String] = []
            func walk(_ v: NSView) {
                if let sv = v as? NSScrollView, sv.convert(sv.bounds, to: nil).height < 60 {
                    scrolls.append("scroll frame=\(sv.convert(sv.bounds, to: nil)) insets=\(sv.contentInsets) visible=\(sv.documentVisibleRect) doc=\(sv.documentView?.frame ?? .zero) flipped=\(sv.documentView?.isFlipped ?? false)")
                }
                v.subviews.forEach(walk)
            }
            if let top = window.contentView?.superview { walk(top) }
            let text = parts + "\n" + scrolls.joined(separator: "\n") + "\nwindow=\(window.frame.size) tabBarFrame(window coords)=\(frame) contentLayoutRect=\(window.contentLayoutRect) point=\(point)\nhit chain=\(chain.joined(separator: " < "))\n"
            try? text.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
}
#endif
