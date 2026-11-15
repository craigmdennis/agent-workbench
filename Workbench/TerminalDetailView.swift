import SwiftUI

struct TerminalDetailView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            if let selected = model.store.selectedProject {
                projectDetail(selected)
            } else {
                EmptyStateView(model: model)
            }
        }
    }

    @ViewBuilder
    private func projectDetail(_ project: Project) -> some View {
        switch model.terminalStatus[project.id] ?? .running {
        case .missingFolder:
            MissingFolderView(project: project, model: model)
        case .failed(let error):
            FailedTerminalView(project: project, error: error, model: model)
        case .running, .exited:
            TerminalContentView(project: project, model: model)
        }
    }
}

// MARK: - Empty state (S1)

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

// MARK: - Running / exited terminal (S4, S5, S6, S9, S10, S12)

struct TerminalContentView: View {
    let project: Project
    @ObservedObject var model: AppModel

    private var status: ProjectTerminalStatus {
        model.terminalStatus[project.id] ?? .running
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.configErrorCount > 0 {
                ConfigErrorBanner(model: model)
            }

            if let snapshot = model.restoreSnapshot(for: project.id) {
                RestoredScreenView(snapshot: snapshot)
            }

            terminalStack

            if status == .exited {
                RestartShellBar(project: project, model: model)
            }
        }
    }

    private var terminalStack: some View {
        ZStack {
            ForEach(model.store.projects) { other in
                if let surface = model.surfaces[other.id] {
                    GeometryReader { geo in
                        SurfaceRepresentable(surface: surface)
                            .onAppear { surface.setSize(geo.size) }
                            .onChange(of: geo.size) { _, newSize in
                                surface.setSize(newSize)
                            }
                    }
                    .opacity(other.id == project.id ? 1 : 0)
                    .allowsHitTesting(other.id == project.id)
                    .accessibilityHidden(other.id != project.id)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - S12 config error banner

struct ConfigErrorBanner: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(L10n.configErrors(Int(model.configErrorCount)))
                .foregroundStyle(.yellow)
            Spacer()
            Button(L10n.openConfiguration) {
                model.openConfiguration()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.yellow.opacity(0.12))
    }
}

// MARK: - S9 restart shell

struct RestartShellBar: View {
    let project: Project
    @ObservedObject var model: AppModel

    var body: some View {
        HStack {
            Button(L10n.restartShell) {
                model.restartShell(projectID: project.id)
            }
            .accessibilityLabel(L10n.restartShell)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(Color(NSColor.controlBackgroundColor))
    }
}

// MARK: - S10 restored screen

struct RestoredScreenView: View {
    let snapshot: RestoreSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ScrollView {
                Text(snapshot.text)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.disabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 140)

            Text(L10n.restoredFrom(quitTimeString))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(NSColor.controlBackgroundColor))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.restoredFrom(quitTimeString))
    }

    private var quitTimeString: String {
        snapshot.quitTime.formatted(date: .complete, time: .shortened)
    }
}

// MARK: - S11 missing folder

struct MissingFolderView: View {
    let project: Project
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.yellow)
            Text(L10n.missingTitle(folder: project.name, parent: project.parentPath))
                .font(.title3)
                .foregroundStyle(.yellow)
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

// MARK: - S13 failed terminal

struct FailedTerminalView: View {
    let project: Project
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
                model.restartShell(projectID: project.id)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var message: String {
        error.isEmpty
            ? L10n.failedToStartNoError(folder: project.name)
            : L10n.failedToStart(folder: project.name, error: error)
    }
}
