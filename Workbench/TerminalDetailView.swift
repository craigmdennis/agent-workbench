import AppKit
import SwiftUI

/// The content column: the title bar row, with the selected project's tabs,
/// over the selected tab's content.
struct TerminalDetailView: View {
    let model: AppModel
    /// The title bar row's height (`TabBarLayout.titleRowHeight`).
    let titleRowHeight: CGFloat

    private var project: Project? { model.store.selectedProject }

    private var showsTabs: Bool {
        project.map { !model.store.folderIsMissing($0) } ?? false
    }

    // The content runs under the title bar, padded by the row's height. The
    // row is an overlay so that it draws in front of the content: a background
    // in the content that touches the title bar's safe area extends up into
    // the row (`background(_:ignoresSafeAreaEdges: .all)`), and in a VStack it
    // drew over the tabs.
    var body: some View {
        content
            .padding(.top, titleRowHeight)
            .overlay(alignment: .top) {
                if let project, showsTabs {
                    TabBarView(project: project, model: model, height: titleRowHeight)
                } else {
                    TitleRow(height: titleRowHeight)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if let project {
            if showsTabs {
                TabContentView(project: project, model: model)
            } else {
                MissingFolderView(project: project, model: model)
            }
        } else {
            EmptyStateView(model: model)
        }
    }
}

/// Hides the line between the title bar and the content of the hosting
/// window: the title bar row draws its own hairline. In Debug, a
/// `-windowSize <width>x<height>` launch argument sets the window's size once
/// it shows, for screenshots at the concept's size.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ConfiguringView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class ConfiguringView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.titlebarSeparatorStyle = .none
            #if DEBUG
            let parts = (UserDefaults.standard.string(forKey: "windowSize") ?? "")
                .split(separator: "x").compactMap { Double($0) }
            if let path = UserDefaults.standard.string(forKey: "renderWindow") {
                // `-renderWindow <png>`: an offscreen render of the window once it
                // has drawn, for when a window capture cannot run (a locked Mac).
                // The Metal terminal does not render this way.
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                    // The layer tree, since `cacheDisplay` leaves a scroll view's content blank.
                    guard let layer = window.contentView?.superview?.layer else { return }
                    let scale = window.backingScaleFactor
                    let size = layer.bounds.size
                    guard
                        let context = CGContext(
                            data: nil,
                            width: Int(size.width * scale),
                            height: Int(size.height * scale),
                            bitsPerComponent: 8,
                            bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                        )
                    else { return }
                    context.scaleBy(x: scale, y: scale)
                    layer.render(in: context)
                    guard let image = context.makeImage() else { return }
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                        .write(to: URL(fileURLWithPath: path))
                }
            }
            guard parts.count == 2 else { return }
            // After SwiftUI restores the window's saved frame.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                window.setContentSize(NSSize(width: parts[0], height: parts[1]))
            }
            #endif
        }
    }
}

// MARK: - Empty state (no projects)

struct EmptyStateView: View {
    let model: AppModel

    var body: some View {
        PanelScrollView {
            ContentUnavailableView {
                Label {
                    Text(L10n.noProjectsTitle)
                } icon: {
                    Icon(.terminal)
                }
            } description: {
                Text(L10n.noProjectsBody)
            } actions: {
                FocusableButton(L10n.newProject) { model.newProject() }
            }
        }
    }
}

// MARK: - Selected tab's content (S1 to S7, S12 to S15, S17)

struct TabContentView: View {
    let project: Project
    let model: AppModel

    private var tab: WorkTab? { project.selectedTab }

    private var showsTerminal: Bool { tab.map(model.showsTerminal) ?? false }
    /// The height of the header a launching tab gets, from a hidden copy.
    @State private var headerHeight: CGFloat = 0
    /// Where the folder path starts in that header, from its top.
    @State private var headerPathTop: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            if !model.configErrors.isEmpty {
                ConfigErrorBanner(model: model)
            }
            if let error = model.hooksOffError {
                HooksOffBanner(error: error)
            }
            if !model.worktreeSkips.isEmpty {
                WorktreeSkipsBanner(skips: model.worktreeSkips)
            }
            // The new-work tab lies over the header's place and the terminal's. Its compact
            // layout has its line at the header's hairline, so when the terminal starts the
            // header takes its place with no fade and no move, and only the terminal fades in
            // (`AppModel.startSurface`).
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    if let tab, showsHeader(tab) {
                        TabHeaderView(tab: tab, model: model, reservedHeight: headerHeight)
                            .transition(.identity)
                    }
                    if let tab, model.resumeOffers[tab.id] != nil, model.phase(of: tab) == .running {
                        ResumeSessionBar(tab: tab, model: model)
                    }
                    ZStack {
                        terminalStack
                            .padding(.vertical, Theme.Size.terminalMargin)
                            .padding(.horizontal, Theme.Spacing.page.leading)
                        if let tab, !showsTerminal, !isStarting(tab) {
                            panel(for: tab)
                                .background(Theme.Palette.content)
                                .transition(.identity)
                        }
                    }
                }
                if let tab, isStarting(tab) {
                    panel(for: tab)
                        .background(Theme.Palette.content)
                        .transition(.identity)
                }
            }
            if let tab, model.phase(of: tab) == .exited {
                RestartShellBar(tab: tab, model: model)
            }
        }
        .background(alignment: .top) {
            if let tab, case .launching = model.phase(of: tab) {
                // The folder is not known yet; any path gives the header its height.
                TabHeaderView(tab: tab.withFolder(project.folderPath), model: model) { headerPathTop = $0 }
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height
                    } action: {
                        headerHeight = $0
                    }
                    .hidden()
                    .accessibilityHidden(true)
            }
        }
    }

    /// The new-work tab, before and while its work starts.
    private func isStarting(_ tab: WorkTab) -> Bool {
        switch model.phase(of: tab) {
        case .newWork, .launching: true
        default: false
        }
    }

    private func showsHeader(_ tab: WorkTab) -> Bool {
        switch model.phase(of: tab) {
        case .newWork, .launching, .document: false
        default: true
        }
    }

    @ViewBuilder
    private func panel(for tab: WorkTab) -> some View {
        switch model.phase(of: tab) {
        case .launching(let progress) where model.agentOpenedTabs.contains(tab.id):
            PanelScrollView(alignment: .topLeading) {
                LaunchProgressLine(progress: progress).padding(Theme.Spacing.page)
            }
        case .newWork, .launching:
            NewWorkTabView(
                project: project,
                tab: tab,
                model: model,
                headerHeight: headerHeight,
                headerPathTop: headerPathTop
            )
            .id(tab.id)
        case .missingFolder:
            MissingTabFolderView(tab: tab, model: model)
        case .commandNotFound(let command):
            CommandNotFoundView(tab: tab, command: command, model: model)
        case .failedToStart(let error):
            FailedTerminalView(tab: tab, error: error, model: model)
        case .document:
            MarkdownDocumentView(tab: tab, model: model).id(tab.id)
        case .running, .exited:
            EmptyView()
        }
    }

    /// Every tab's surface stays in the stack; only the selected tab's is shown.
    private var terminalStack: some View {
        ZStack {
            ForEach(model.store.allTabs) { other in
                if let surface = model.surfaces[other.id] {
                    let shown = other.id == tab?.id && showsTerminal
                    GeometryReader { geo in
                        SurfaceRepresentable(surface: surface)
                            .onAppear { surface.setSize(geo.size) }
                            .onChange(of: geo.size) { _, newSize in
                                surface.setSize(newSize)
                            }
                    }
                    .opacity(shown ? 1 : 0)
                    .allowsHitTesting(shown)
                    .accessibilityHidden(!shown)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Config error banner

struct ConfigErrorBanner: View {
    let model: AppModel

    var body: some View {
        ErrorBanner(title: L10n.configErrors(model.configErrors.count), lines: model.configErrors) {
            FocusableButton(L10n.openConfiguration) { model.openConfiguration() }
        }
    }
}

// MARK: - E1 agent hooks are off

/// Once per launch, when the hook socket could not start: what failed, what
/// it affects and what to do (spec "Warnings and errors"). Text only.
struct HooksOffBanner: View {
    let error: HookServerError

    private var title: String { error.detail.map(L10n.hooksOffTitle) ?? L10n.hooksOffTitleNoDetail }

    var body: some View {
        ErrorBanner(title: title, accessibilityTitle: L10n.errorAccessible(title), lines: [L10n.hooksOffBody]) {
            EmptyView()
        }
    }
}

// MARK: - Worktrees left in their old folder

/// At the launch that ran `WorktreeMigration`, when it left a worktree beside
/// the repository: each one and why. Text only; the migration does not run again.
struct WorktreeSkipsBanner: View {
    let skips: [WorktreeMigration.Skip]

    var body: some View {
        ErrorBanner(title: L10n.worktreeSkipsTitle, lines: skips.map(L10n.worktreeSkip) + [L10n.worktreeSkipsFix]) {
            EmptyView()
        }
    }
}

/// A red banner above the tab's content (rule 5): a title, the lines that
/// explain it, and any actions at the end.
private struct ErrorBanner<Actions: View>: View {
    let title: String
    var accessibilityTitle: String?
    let lines: [String]
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.m) {
            Icon(.warning).foregroundStyle(Theme.Palette.error)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(title)
                    .accessibilityLabel(accessibilityTitle ?? title)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.callout)
                        .textSelection(.enabled)
                }
            }
            .foregroundStyle(Theme.Palette.error)
            Spacer()
            actions
        }
        .padding(.horizontal, Theme.Spacing.ml)
        .padding(.vertical, Theme.Spacing.s)
        .background(Theme.Palette.errorBackground)
    }
}

// MARK: - S12 restart shell

struct RestartShellBar: View {
    let tab: WorkTab
    let model: AppModel

    var body: some View {
        HStack {
            FocusableButton(L10n.restartShell) { model.restartShell(tabID: tab.id) }
                .accessibilityLabel(L10n.restartShell)
        }
        .padding(Theme.Spacing.m)
        .frame(maxWidth: .infinity)
        .background(Theme.Palette.panel)
    }
}

// MARK: - C10 resume a relaunched Claude tab

/// Above a relaunched Claude tab's terminal: Claude's latest recap of the
/// session, and Resume, which types `claude --resume` into its shell, and the
/// bar goes (decision 60).
struct ResumeSessionBar: View {
    let tab: WorkTab
    let model: AppModel

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            VStack(alignment: .leading, spacing: Theme.Spacing.rowLines) {
                Text(L10n.resumeBarText)
                    .foregroundStyle(Theme.Palette.muted)
                if let recap = model.resumeOffers[tab.id]?.recap {
                    Text(recap)
                        .foregroundStyle(Theme.Palette.text)
                        .lineLimit(2)
                        .help(recap)
                }
            }
            Spacer()
            FocusableButton {
                model.resumeSession(tabID: tab.id)
            } label: {
                AgentLabel(agent: .claude, title: L10n.resume)
            }
            .help(L10n.resumeBarTooltip)
            .accessibilityLabel(L10n.resumeBarAccessible(tab.name))
        }
        .padding(.horizontal, Theme.Spacing.tabHeader.leading)
        .padding(.vertical, Theme.Spacing.m)
        .background(Theme.Palette.panel)
        .overlay(alignment: .bottom) { Hairline() }
    }
}

// MARK: - Project folder missing

struct MissingFolderView: View {
    let project: Project
    let model: AppModel

    var body: some View {
        MessagePanel(
            title: L10n.missingTitle(folder: project.folderName, parent: project.parentPath),
            message: L10n.missingBody
        ) {
            HStack(spacing: Theme.Spacing.l) {
                FocusableButton(L10n.locateFolder) { model.locateFolder(projectID: project.id) }
                FocusableButton(L10n.removeProject) { model.removeProject(id: project.id) }
            }
        }
    }
}

// MARK: - Could not start the terminal

struct FailedTerminalView: View {
    let tab: WorkTab
    let error: String
    let model: AppModel

    var body: some View {
        MessagePanel(symbol: .failure, title: message, titleFont: .body) {
            FocusableButton(L10n.tryAgain) { model.restartShell(tabID: tab.id) }
        }
    }

    private var message: String {
        error.isEmpty
            ? L10n.failedToStartNoError(folder: tab.folderName)
            : L10n.failedToStart(folder: tab.folderName, error: error)
    }
}
