import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel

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
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
        } detail: {
            TerminalDetailView(model: model)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .title)
        .frame(minWidth: 480, minHeight: 320)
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

struct SidebarView: View {
    @ObservedObject var model: AppModel
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            List(selection: projectSelection) {
                ForEach(model.store.projects) { project in
                    ProjectRowView(project: project, model: model)
                        .tag(project.id)
                        .contextMenu {
                            Button(role: .destructive) {
                                model.removeProject(id: project.id)
                            } label: {
                                Text(L10n.removeProject)
                            }
                        }
                }
            }
            .listStyle(.sidebar)
            .focused($listFocused)
            // Command-Shift-E. A hidden sidebar reports itself visible when its
            // slide ends; the list can take focus from then.
            .onChange(of: model.sidebarFocusRequested) { focusListIfRequested() }
            .onChange(of: model.columnVisibility) { focusListIfRequested() }

            Divider()

            Button {
                model.newProject()
            } label: {
                Label(L10n.newProject, systemImage: "plus")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)
            }
            .buttonStyle(HoverButtonStyle())
            .keyboardFocusable { model.newProject() }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
    }

    private func focusListIfRequested() {
        guard model.sidebarFocusRequested, model.sidebarVisible else { return }
        DispatchQueue.main.async {
            listFocused = true
            model.sidebarFocusRequested = false
        }
    }

    private var projectSelection: Binding<UUID?> {
        Binding(
            get: { model.store.selectedProjectID },
            set: { id in
                if let id { model.select(projectID: id) }
            })
    }
}

struct ProjectRowView: View {
    let project: Project
    @ObservedObject var model: AppModel

    private var isMissing: Bool {
        model.store.folderIsMissing(project)
    }

    private var showsParent: Bool {
        model.store.sharesName(with: project)
    }

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isMissing ? "exclamationmark.triangle.fill" : "folder")
                .foregroundStyle(isMissing ? .red : .secondary)
                .help(isMissing ? L10n.missingTooltip(folder: project.name) : "")
                .accessibilityLabel(isMissing ? L10n.missingTooltip(folder: project.name) : "Folder")

            VStack(alignment: .leading, spacing: 1) {
                Text(project.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(project.name)
                if showsParent {
                    Text(project.parentPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        // The selected row has the list's own highlight; the others take a fill
        // under the pointer, as the list's selection would sit (rule 6).
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.primary.opacity(hovering && model.store.selectedProjectID != project.id ? 0.07 : 0))
                .padding(.horizontal, -6)
                .padding(.vertical, -2))
    }
}
