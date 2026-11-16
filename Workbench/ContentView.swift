import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel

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
                if model.sidebarVisible {
                    SidebarView(model: model, titleRowHeight: titleRowHeight)
                        .transition(.move(edge: .leading))
                }
                TerminalDetailView(model: model, titleRowHeight: titleRowHeight)
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .background(Theme.Palette.content)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                let label = model.sidebarVisible ? L10n.hideSidebar : L10n.showSidebar
                IconButton(symbol: .sidebar, width: TabBarLayout.plusWidth, height: TabBarLayout.plusHeight,
                           help: label, label: label) { model.toggleSidebar() }
                    .probeFrame("toggle")
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .toolbar(removing: .title)
        // The title bar row draws its own background and hairline.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .background(WindowConfigurator())
        .frame(minWidth: Theme.Size.windowMinWidth, minHeight: Theme.Size.windowMinHeight)
        .environment(\.chrome, model.chrome)
        // The window takes the terminal's light or dark; with no readable
        // Ghostty colours it follows the system.
        .preferredColorScheme(model.chrome.scheme ?? forcedColorScheme)
        .onAppear { model.start() }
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
            })
    }
}

/// The projects column (concept `.side`): the title bar row, the "Projects"
/// label, one row per project, then "New Project".
struct SidebarView: View {
    let model: AppModel
    let titleRowHeight: CGFloat
    @FocusState private var focusedProject: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TitleRow(height: titleRowHeight)
            Text(L10n.projectsLabel)
                .font(Theme.Typography.sectionLabel)
                .tracking(Theme.Typography.sectionLabelTracking)
                .textCase(.uppercase)
                .foregroundStyle(Theme.Palette.muted)
                .padding(Theme.Spacing.sectionLabel)
                .padding(.top, Theme.Spacing.sidebar.top)
                .padding(.horizontal, Theme.Spacing.sidebar.leading)
                .accessibilityAddTraits(.isHeader)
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
                .padding(.bottom, Theme.Spacing.sidebar.bottom)
            }
            .scrollIndicators(.automatic)
            // Up and Down move the selection, as in a list (rule 7).
            .onKeyPress(.upArrow) { moveSelection(by: -1) }
            .onKeyPress(.downArrow) { moveSelection(by: 1) }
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

    /// Concept `.footbtn`, under the last project.
    private var newProjectButton: some View {
        FocusableButton {
            model.newProject()
        } label: {
            HStack(spacing: Theme.Spacing.s) {
                Image(.add)
                Text(L10n.newProject)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.row)
        }
        .buttonStyle(HoverButtonStyle(fills: true, cornerRadius: Theme.Radius.row))
    }

    /// Each row is a Tab stop; a click, Return or Space selects it (rule 7).
    private func row(_ project: Project) -> some View {
        ProjectRowView(project: project, selected: project.id == model.store.selectedProjectID, model: model)
            .onTapGesture { model.select(projectID: project.id) }
            .focusable()
            .focused($focusedProject, equals: project.id)
            .contentShape(.focusEffect, RoundedRectangle(cornerRadius: Theme.Radius.row))
            .onKeyPress(keys: [.return, .space]) { _ in
                model.select(projectID: project.id)
                return .handled
            }
            .contextMenu {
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
              projects.indices.contains(index + offset) else { return .ignored }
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

/// Concept `.proj`: the name, the folder's parent in SF Mono when two
/// projects share a name, and the red warning when the folder is missing.
/// The selected row takes the panel colour with a hairline; the others take
/// a fill under the pointer (rule 6).
struct ProjectRowView: View {
    let project: Project
    let selected: Bool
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
                Text(project.name)
                    .font(Theme.Typography.emphasis)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(project.name)
                if isMissing {
                    Image(.warning)
                        .foregroundStyle(Theme.Palette.error)
                        .help(L10n.missingTooltip(folder: project.name))
                        .accessibilityLabel(L10n.missingTooltip(folder: project.name))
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
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
