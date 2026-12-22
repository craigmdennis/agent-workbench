import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow

    /// Screenshot capture forces light or dark appearance with a
    /// `-appearance` launch argument. Debug only.
    private var forcedColorScheme: ColorScheme? {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "appearance") {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
        #else
        return nil
        #endif
    }

    // The sidebar and the content column share the title bar row; both run
    // under the title bar and draw the row's hairline at its height. The
    // sidebar is a flat column in the sidebar colour (concept `.side`), not
    // the system's glass sidebar of `NavigationSplitView`.
    var body: some View {
        GeometryReader { geo in
            let titleRowHeight = TabBarLayout.titleRowHeight(safeAreaTop: geo.safeAreaInsets.top)
            HStack(spacing: 0) {
                // The sidebar stays in the window while hidden, at no width: a
                // sidebar added back to the window missed the Tab order (rule 7).
                SidebarView(model: model, titleRowHeight: titleRowHeight)
                    .frame(width: model.sidebarVisible ? Theme.Size.sidebarWidth : 0, alignment: .trailing)
                    .clipped()
                    .disabled(!model.sidebarVisible)
                    .accessibilityHidden(!model.sidebarVisible)
                TerminalDetailView(model: model, titleRowHeight: titleRowHeight)
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .background(Theme.Palette.content)
        .focusRingsFollowKeyboard()
        .toolbar {
            ToolbarItem(placement: .navigation) {
                let label = model.sidebarVisible ? L10n.hideSidebar : L10n.showSidebar
                IconButton(
                    symbol: .sidebar,
                    width: TabBarLayout.plusWidth,
                    height: TabBarLayout.plusHeight,
                    help: label,
                    label: label
                ) { model.toggleSidebar() }
                .probeFrame("toggle")
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .toolbar(removing: .title)
        // The title bar row draws its own background and hairline.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .background(WindowConfigurator())
        .frame(minWidth: Theme.Size.windowMinWidth, minHeight: Theme.Size.windowMinHeight)
        // Inside the chrome colours, which the sheet's description box reads.
        .sheet(item: $model.feedbackDraft) { FeedbackSheet(draft: $0) }
        .sheet(isPresented: $model.settingsShown) { SettingsSheet() }
        .sheet(item: $model.signIn, onDismiss: model.cancelSignIn) { _ in SignInSheet(model: model) }
        .environment(\.chrome, model.chrome)
        // The window takes the terminal's light or dark; with no readable
        // Ghostty colours it follows the system.
        .preferredColorScheme(model.chrome.scheme ?? forcedColorScheme)
        .onAppear {
            AppDelegate.openWindow = openWindow
            model.start()
        }
        .alert(item: $model.duplicateAlert) { alert in
            duplicateAlert(alert)
        }
    }

    private func duplicateAlert(_ alert: DuplicateAlert) -> Alert {
        let folderName = (alert.folder as NSString).lastPathComponent
        let otherName = model.store.projects.first(where: { $0.id == alert.otherProjectID })?.name ?? ""
        return Alert(
            title: Text(L10n.duplicateTitle(folder: folderName, other: otherName)),
            message: Text(L10n.duplicateBody),
            primaryButton: .default(Text(L10n.addAnyway)) {
                model.addProjectAnyway()
            },
            secondaryButton: .cancel(Text(L10n.cancel)) {
                model.cancelDuplicate()
            }
        )
    }
}

/// The projects column (concept `.side`): the title bar row, the "Projects"
/// label, one row per project, then "New Project", and "Feedback" pinned to
/// the bottom (feedback S1).
struct SidebarView: View {
    let model: AppModel
    let titleRowHeight: CGFloat
    @FocusState private var focusedProject: UUID?
    /// The project being dragged, how far the pointer has moved, where the
    /// pointer is, and the list's scroll offset when the drag began.
    @State private var drag: (id: UUID, translation: CGFloat, pointerY: CGFloat, scrollStart: CGFloat)?
    @State private var scroll = ScrollPosition()
    @State private var scrollOffset: CGFloat = 0
    @State private var scrollRange: ClosedRange<CGFloat> = 0...0
    /// The list's frame in the window, for the pointer's distance from its edges.
    @State private var listFrame: CGRect = .zero
    /// Each row's height: a row with its folder's parent is taller.
    @State private var rowHeights: [UUID: CGFloat] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TitleRow(height: titleRowHeight)
            SectionLabel(L10n.projectsLabel)
                .padding(Theme.Spacing.sectionLabel)
                // The rows' focus-ring room comes out of the gap under the label.
                .padding(.bottom, -Theme.Focus.outset)
                .padding(.top, Theme.Spacing.sidebar.top)
                .padding(.horizontal, Theme.Spacing.sidebar.leading)
            // The rows draw the concept's selection themselves. In one hosting
            // view with the tabs, a stack of focusable rows keeps the window's
            // Tab order (rule 7).
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.rowGap) {
                    ForEach(model.store.projects) { project in
                        row(project)
                    }
                    newProjectButton
                }
                .padding(.horizontal, Theme.Spacing.sidebar.leading)
                // Room for the first row's focus ring inside the scroll view's clip (decision 48).
                .padding(.top, Theme.Focus.outset)
                .padding(.bottom, Theme.Spacing.sidebar.bottom)
            }
            .scrollIndicators(.automatic)
            .scrollPosition($scroll)
            .onScrollGeometryChange(for: CGFloat.self) {
                $0.contentOffset.y
            } action: {
                scrollOffset = $1
            }
            .onScrollGeometryChange(for: ClosedRange<CGFloat>.self) { g in
                -g.contentInsets
                    .top...max(
                        -g.contentInsets.top,
                        g.contentSize.height + g.contentInsets.bottom - g.containerSize.height
                    )
            } action: {
                scrollRange = $1
            }
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                listFrame = $0
            }
            // While a dragged row is near the list's top or bottom edge, the list scrolls.
            .task(id: drag != nil) { await autoScroll() }
            // Up and Down move the selection, as in a list (rule 7).
            .onKeyPress(.upArrow) { moveSelection(by: -1) }
            .onKeyPress(.downArrow) { moveSelection(by: 1) }
            // Below the scroll view, so it stays in the corner however many projects there are.
            SidebarFooterButton(symbol: .feedback, title: L10n.feedbackButton, action: model.presentFeedback)
                .padding(.horizontal, Theme.Spacing.sidebar.leading)
            AccountRow(model: model)
                .onTab(model.focusTabBar)
                .padding(.horizontal, Theme.Spacing.sidebar.leading)
                .padding(.bottom, Theme.Spacing.sidebar.bottom)
        }
        .frame(width: Theme.Size.sidebarWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.Palette.sidebar)
        .overlay(alignment: .trailing) { Hairline(axis: .vertical) }
        .onChange(of: focusedProject) { _, id in model.focusedProjectID = id }
        // Command-Shift-E, also when it shows the sidebar.
        .onChange(of: model.sidebarFocusRequested) { focusSelectedIfRequested() }
        .onAppear { focusSelectedIfRequested() }
    }

    /// Concept `.footbtn`, under the last project. Tab goes on to Feedback.
    private var newProjectButton: some View {
        SidebarFooterButton(symbol: .add, title: L10n.newProject, action: model.newProject)
    }

    /// How far the dragged row has moved in the list: the pointer's movement
    /// and the scrolling since the drag began.
    private var dragTravel: CGFloat {
        guard let drag else { return 0 }
        return drag.translation + scrollOffset - drag.scrollStart
    }

    /// Scrolls the list once a frame while the drag lasts and the pointer is
    /// near an edge.
    private func autoScroll() async {
        while drag != nil, !Task.isCancelled {
            if let drag {
                let step = TabBarLayout.autoScrollStep(
                    pointerY: drag.pointerY,
                    top: listFrame.minY,
                    bottom: listFrame.maxY,
                    zone: 40,
                    maxStep: 12
                )
                let y = min(max(scrollOffset + step, scrollRange.lowerBound), scrollRange.upperBound)
                if y != scrollOffset { scroll.scrollTo(y: y) }
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    /// The dragged project's start and landing indexes, and how far the rows
    /// it passes slide: its own height and the gap after it.
    private func dragIndexes() -> (from: Int, to: Int, step: CGFloat)? {
        let projects = model.store.projects
        guard let drag, let from = projects.firstIndex(where: { $0.id == drag.id }) else { return nil }
        let heights = projects.map { rowHeights[$0.id] ?? 0 }
        let to = TabBarLayout.dropIndex(
            from: from,
            translation: dragTravel,
            heights: heights,
            gap: Theme.Spacing.rowGap
        )
        return (from, to, heights[from] + Theme.Spacing.rowGap)
    }

    /// The tab bar's reorder, vertical: the dragged row follows the pointer,
    /// the rows it passes slide aside, and on release it settles into the gap.
    private func reorderGesture(_ project: Project) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged {
                let start = drag?.id == project.id ? drag!.scrollStart : scrollOffset
                drag = (project.id, $0.translation.height, $0.location.y, start)
            }
            .onEnded { _ in
                let to = dragIndexes()?.to
                withAnimation(TabBarView.motion) {
                    drag = nil
                    if let to { model.moveProject(project.id, to: to) }
                }
            }
    }

    /// Each row is a Tab stop; a click, Return or Space selects it (rule 7).
    /// A double-click edits its name (decision 46). A drag moves it.
    private func row(_ project: Project) -> some View {
        let renaming = model.renamingProjectID == project.id
        let dragged = project.id == drag?.id
        let slide: CGFloat =
            dragIndexes().map { d in
                model.store.projects.firstIndex(where: { $0.id == project.id }).map {
                    TabBarLayout.slide(index: $0, from: d.from, to: d.to, step: d.step)
                } ?? 0
            } ?? 0
        let canDrag = model.store.projects.count > 1 && !renaming
        return ProjectRowView(
            project: project,
            selected: project.id == model.store.selectedProjectID,
            renaming: renaming,
            model: model
        )
        .onTapGesture { model.select(projectID: project.id) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.beginRename(projectID: project.id) })
        .focusRing(RoundedRectangle(cornerRadius: Theme.Radius.row), isFocusable: !renaming)
        .focused($focusedProject, equals: project.id)
        // The dragged row covers the rows it passes.
        .background {
            if dragged { RoundedRectangle(cornerRadius: Theme.Radius.row).fill(Theme.Palette.sidebar) }
        }
        .offset(y: dragged ? dragTravel : slide)
        .animation(dragged ? nil : TabBarView.motion, value: slide)
        .zIndex(dragged ? 2 : focusedProject == project.id ? 1 : 0)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: {
            rowHeights[project.id] = $0
        }
        .simultaneousGesture(reorderGesture(project), including: canDrag ? .all : .subviews)
        .probeFrame("row-\(project.id.uuidString.prefix(4))")
        // While the name is edited, Return and Space belong to the field.
        .onKeyPress(keys: [.return, .space]) { _ in
            guard !renaming else { return .ignored }
            model.select(projectID: project.id)
            return .handled
        }
        .contextMenu {
            Button(L10n.renameProjectMenu) { model.beginRename(projectID: project.id) }
            Button(role: .destructive) {
                model.removeProject(id: project.id)
            } label: {
                Text(L10n.removeProject)
            }
        }
    }

    private func moveSelection(by offset: Int) -> KeyPress.Result {
        let projects = model.store.projects
        guard let current = focusedProject ?? model.store.selectedProjectID,
            let index = projects.firstIndex(where: { $0.id == current }),
            projects.indices.contains(index + offset)
        else { return .ignored }
        let next = projects[index + offset].id
        focusedProject = next
        model.select(projectID: next)
        return .handled
    }

    private func focusSelectedIfRequested() {
        guard model.sidebarFocusRequested, model.sidebarVisible else { return }
        DispatchQueue.main.async {
            focusedProject = model.store.selectedProjectID
            model.sidebarFocusRequested = false
        }
    }
}

/// Concept `.footbtn`: a symbol and a title, the width of the sidebar, with
/// a fill under the pointer (rule 6), and a Tab stop (rule 7). New Project
/// and Feedback.
struct SidebarFooterButton: View {
    let symbol: Theme.Symbol
    let title: String
    /// An image in a circle in place of the symbol, which shows until it loads.
    var avatar: URL? = nil
    let action: () -> Void

    var body: some View {
        FocusableButton(focusShape: RoundedRectangle(cornerRadius: Theme.Radius.row), action: action) {
            HStack(spacing: Theme.Spacing.s) {
                Group {
                    if let avatar {
                        AsyncImage(url: avatar) {
                            $0.resizable().scaledToFill()
                        } placeholder: {
                            Icon(symbol)
                        }
                        .frame(width: Theme.Size.avatar, height: Theme.Size.avatar)
                        .clipShape(Circle())
                    } else {
                        Icon(symbol)
                    }
                }
                .accessibilityHidden(true)
                Text(title)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.row)
        }
        .buttonStyle(HoverButtonStyle(fills: true, cornerRadius: Theme.Radius.row))
    }
}

/// Concept `.proj`: the name, the folder's parent in SF Mono when two
/// projects share a name, and the red warning when the folder is missing.
/// The selected row takes the panel colour with a hairline; the others take
/// a fill under the pointer (rule 6). A double-click or "Rename Project" makes
/// the name a field (decisions 46, 83); the row has no rename button.
struct ProjectRowView: View {
    let project: Project
    let selected: Bool
    let renaming: Bool
    let model: AppModel
    @State private var hovering = false

    private var isMissing: Bool {
        model.store.folderIsMissing(project)
    }

    private var showsParent: Bool {
        model.store.sharesName(with: project)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.row) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            HStack(spacing: Theme.Spacing.m) {
                Group {
                    if renaming {
                        RenameField(name: project.name, accessibilityLabel: L10n.renameProjectTooltip) {
                            model.commitRename(projectID: project.id, name: $0)
                        } cancel: {
                            model.cancelProjectRename()
                        }
                    } else {
                        Text(project.name)
                            .truncationMode(.middle)
                    }
                }
                .font(Theme.Typography.emphasis)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .probeFrame("project-\(project.id.uuidString.prefix(4))")
                // One arc, however many of the project's tabs are working.
                if let status = project.tabs.lazy.compactMap({ model.agentStatus[$0.id] }).first(where: {
                    $0.activity == .working
                }) {
                    StatusIndicator(
                        activity: .working,
                        agent: status.agent,
                        since: status.since,
                        forcesStill: model.stillArcs
                    )
                }
                // One loop symbol, however many of the project's tabs run a loop.
                if project.tabs.contains(where: { model.agentStatus[$0.id]?.isLooping == true }) {
                    Icon(.loop, scale: .small)
                        .help(L10n.statusLoopTip)
                        .accessibilityLabel(L10n.statusLoopTip)
                }
                if isMissing {
                    Icon(.warning)
                        .foregroundStyle(Theme.Palette.error)
                        .help(L10n.missingTooltip(folder: project.folderName))
                        .accessibilityLabel(L10n.missingTooltip(folder: project.folderName))
                }
            }
            if showsParent {
                Text(project.parentPath)
                    .font(Theme.Typography.rowDetail)
                    .foregroundStyle(Theme.Palette.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(Theme.Spacing.row)
        .background {
            if selected {
                shape.fill(Theme.Palette.panel)
                    .overlay(shape.strokeBorder(Theme.Palette.line, lineWidth: Theme.Spacing.hairline))
            } else {
                HoverFill(opacity: hovering ? Theme.Fill.hover : 0)
            }
        }
        .contentShape(shape)
        .onHover { hovering = $0 }
        // The folder on disk, which a renamed project no longer shows.
        .help((project.folderPath as NSString).abbreviatingWithTildeInPath)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
