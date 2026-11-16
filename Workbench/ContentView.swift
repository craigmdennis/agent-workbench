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

    var body: some View {
        NavigationSplitView(columnVisibility: $model.columnVisibility) {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: Theme.Size.sidebarMin, ideal: Theme.Size.sidebarIdeal,
                                                max: Theme.Size.sidebarMax)
        } detail: {
            TerminalDetailView(model: model)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .title)
        .frame(minWidth: Theme.Size.windowMinWidth, minHeight: Theme.Size.windowMinHeight)
        .preferredColorScheme(forcedColorScheme)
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

/// The projects column (concept `.side`): one row per project, then "New Project".
struct SidebarView: View {
    let model: AppModel
    @FocusState private var focusedProject: UUID?

    var body: some View {
        VStack(spacing: 0) {
            // A List with no selection: the rows draw the concept's selection
            // themselves. The List's table keeps the sidebar in the window's
            // key view loop; with a ScrollView, Tab cycled inside the sidebar
            // and never reached the tabs (rule 7).
            List {
                ForEach(model.store.projects) { project in
                    row(project)
                        .listRowBackground(Color.clear)
                        .listRowInsets(Theme.Spacing.rowGap)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            // Up and Down move the selection, as in a list (rule 7).
            .onKeyPress(.upArrow) { moveSelection(by: -1) }
            .onKeyPress(.downArrow) { moveSelection(by: 1) }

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
            .padding(.horizontal, Theme.Spacing.sidebar.leading)
            .padding(.bottom, Theme.Spacing.sidebar.bottom)
        }
        .onChange(of: focusedProject) { _, id in model.focusedProjectID = id }
        // Command-Shift-E. A hidden sidebar reports itself visible when its
        // slide ends; the selected row can take focus from then.
        .onChange(of: model.sidebarFocusRequested) { focusSelectedIfRequested() }
        .onChange(of: model.columnVisibility) { focusSelectedIfRequested() }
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
