import SwiftUI
import AppKit

struct TerminalDetailView: View {
    @ObservedObject var model: AppModel
    /// The sidebar is hidden, so the tabs start after the traffic lights and the sidebar toggle.
    var sidebarHidden = false

    /// The traffic lights and the sidebar toggle, which sit at the start of the title bar then.
    /// Measured on macOS 26: the toggle's glass platter ends at x = 144.
    private let windowControlsWidth: CGFloat = 144

    var body: some View {
        Group {
            if let selected = model.store.selectedProject {
                projectDetail(selected)
            } else {
                EmptyStateView(model: model)
            }
        }
        // The tab bar draws the title bar row itself, so the toolbar paints no background over it.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .background(TitlebarSeparator(hidden: toolbarTint != nil))
    }

    /// The terminal's background while a running or exited terminal shows, so
    /// the title bar and toolbar match it (decision 34 of slice 1); nil keeps the system look.
    private var toolbarTint: Color? {
        guard let tab = model.activeTab, model.showsTerminal(tab) else { return nil }
        return model.terminalBackground
    }

    @ViewBuilder
    private func projectDetail(_ project: Project) -> some View {
        if model.store.folderIsMissing(project) {
            MissingFolderView(project: project, model: model)
        } else {
            // The tab bar fills the title bar row: the content runs under the
            // title bar, and the bar takes the title bar's height. The bar is an
            // overlay so that it draws in front of the content: a background in
            // the content that touches the title bar's safe area extends up into
            // the row (`background(_:ignoresSafeAreaEdges: .all)`), and in a
            // VStack it drew over the tabs.
            GeometryReader { geo in
                let barHeight = max(geo.safeAreaInsets.top, 34)
                TabContentView(project: project, model: model)
                    .padding(.top, barHeight)
                    .overlay(alignment: .top) {
                        TabBarView(project: project, model: model, height: barHeight,
                                   leadingInset: sidebarHidden ? windowControlsWidth : 0)
                    }
                    .ignoresSafeArea(.container, edges: .top)
            }
        }
    }
}

/// Hides the line between the title bar and the content of the hosting window.
private struct TitlebarSeparator: NSViewRepresentable {
    let hidden: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            view.window?.titlebarSeparatorStyle = hidden ? .none : .automatic
        }
    }
}

// MARK: - Empty state (no projects)

struct EmptyStateView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "terminal")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(L10n.noProjectsTitle)
                .font(.title2)
            Text(L10n.noProjectsBody)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                model.newProject()
            } label: {
                Text(L10n.newProject)
            }
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Selected tab's content (S1 to S7, S12 to S15, S17)

struct TabContentView: View {
    let project: Project
    @ObservedObject var model: AppModel

    /// Space between the terminal and the sidebar and the window edges.
    private let terminalMargin: CGFloat = 8

    private var tab: WorkTab? { project.selectedTab }

    private var showsTerminal: Bool { tab.map(model.showsTerminal) ?? false }

    var body: some View {
        VStack(spacing: 0) {
            if !model.configErrors.isEmpty {
                ConfigErrorBanner(model: model)
            }
            if let tab, showsHeader(tab) {
                TabHeaderView(tab: tab, model: model)
                    .terminalChrome(model: model, active: showsTerminal)
            }
            ZStack {
                terminalStack
                    .padding(terminalMargin)
                    .background(showsTerminal ? (model.terminalBackground ?? Color(nsColor: .windowBackgroundColor)) : .clear,
                                ignoresSafeAreaEdges: .all)
                if let tab, !showsTerminal {
                    panel(for: tab)
                        .background(Color(nsColor: .windowBackgroundColor), ignoresSafeAreaEdges: .all)
                }
            }
            if let tab, model.phase(of: tab) == .exited {
                RestartShellBar(tab: tab, model: model)
            }
        }
    }

    private func showsHeader(_ tab: WorkTab) -> Bool {
        switch model.phase(of: tab) {
        case .newWork, .launching: false
        default: true
        }
    }

    @ViewBuilder
    private func panel(for tab: WorkTab) -> some View {
        switch model.phase(of: tab) {
        case .newWork, .launching:
            NewWorkTabView(project: project, tab: tab, model: model).id(tab.id)
        case .missingFolder:
            MissingTabFolderView(tab: tab, model: model)
        case .commandNotFound(let command):
            CommandNotFoundView(tab: tab, command: command, model: model)
        case .failedToStart(let error):
            FailedTerminalView(tab: tab, error: error, model: model)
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

extension View {
    /// The tab bar and header take the terminal's colours while a terminal
    /// shows, as slice 1's toolbar does, and the system colours otherwise.
    @ViewBuilder
    func terminalChrome(model: AppModel, active: Bool) -> some View {
        if active, let background = model.terminalBackground {
            if let scheme = model.terminalColorScheme {
                self.background(background).environment(\.colorScheme, scheme)
            } else {
                self.background(background)
            }
        } else {
            self.background(Color(nsColor: .windowBackgroundColor))
        }
    }
}

// MARK: - Config error banner

struct ConfigErrorBanner: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.configErrors(model.configErrors.count))
                    .foregroundStyle(.red)
                ForEach(Array(model.configErrors.enumerated()), id: \.offset) { _, message in
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }
            Spacer()
            Button(L10n.openConfiguration) {
                model.openConfiguration()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.red.opacity(0.12))
    }
}

// MARK: - S12 restart shell

struct RestartShellBar: View {
    let tab: WorkTab
    @ObservedObject var model: AppModel

    var body: some View {
        HStack {
            Button(L10n.restartShell) {
                model.restartShell(tabID: tab.id)
            }
            .accessibilityLabel(L10n.restartShell)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(Color(NSColor.controlBackgroundColor))
    }
}

// MARK: - Project folder missing

struct MissingFolderView: View {
    let project: Project
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.red)
            Text(L10n.missingTitle(folder: project.name, parent: project.parentPath))
                .font(.title3)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
            Text(L10n.missingBody)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button(L10n.locateFolder) {
                    model.locateFolder(projectID: project.id)
                }
                Button(L10n.removeProject) {
                    model.removeProject(id: project.id)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Could not start the terminal

struct FailedTerminalView: View {
    let tab: WorkTab
    let error: String
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.octagon.fill")
                .font(.system(size: 40))
                .foregroundStyle(.red)
            Text(message)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .frame(maxWidth: 420)
            Button(L10n.tryAgain) {
                model.restartShell(tabID: tab.id)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var message: String {
        error.isEmpty
            ? L10n.failedToStartNoError(folder: tab.folderName)
            : L10n.failedToStart(folder: tab.folderName, error: error)
    }
}
