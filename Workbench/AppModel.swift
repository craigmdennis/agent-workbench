import Foundation
import SwiftUI
import AppKit
import GhosttyKit

/// What the detail column shows for a project, beyond the live terminal.
enum ProjectTerminalStatus: Equatable {
    case running
    case exited            // S9 — shell ended, output stays, "Restart Shell" below
    case missingFolder     // S11 — folder no longer exists on disk
    case failed(String)    // S13 — the terminal could not start, with the error
}

/// The seed used to construct an `AppModel` (from persistence or, in Debug,
/// from a `-state` fixture).
struct AppInitialState {
    var store: ProjectStore
    var restore: [UUID: RestoreSnapshot] = [:]
    var configErrorCount: UInt32 = 0
    var commands: [UUID: String] = [:]   // per-project command override (S9 fixtures)
    var failed: [UUID: String] = [:]     // project id -> error text (S13 fixtures)
    var presentPicker: Bool = false      // S2 fixture
    var duplicateToPresent: DuplicateAlert? = nil // S7 fixture

    static func fromPersistence() -> AppInitialState {
        AppInitialState(store: ProjectPersistence.loadStore(),
                        restore: ProjectPersistence.loadRestore())
    }
}

struct DuplicateAlert: Equatable, Identifiable {
    let id = UUID()
    let folder: String
    let otherProjectID: UUID
}

@MainActor
final class AppModel: ObservableObject, GhosttyRuntimeDelegate {
    @Published var store: ProjectStore
    @Published private(set) var runtime: GhosttyRuntime
    @Published var terminalStatus: [UUID: ProjectTerminalStatus] = [:]
    @Published var configErrorCount: UInt32 = 0
    @Published var duplicateAlert: DuplicateAlert?
    @Published var isPresentingPicker = false

    /// One surface per project, created once and kept alive for the app's life.
    private(set) var surfaces: [UUID: TerminalSurface] = [:]

    private var restore: [UUID: RestoreSnapshot] = [:]
    private let commands: [UUID: String]
    private let failedProjects: [UUID: String]
    private let presentPickerOnStart: Bool
    private let duplicateOnStart: DuplicateAlert?
    private var didStart = false

    nonisolated(unsafe) private var terminationObserver: NSObjectProtocol?

    init(initial: AppInitialState) {
        self.store = initial.store
        self.restore = initial.restore
        self.commands = initial.commands
        self.failedProjects = initial.failed
        self.presentPickerOnStart = initial.presentPicker
        self.duplicateOnStart = initial.duplicateToPresent
        self.runtime = GhosttyRuntime()
        self.runtime.delegate = self
        self.configErrorCount = initial.configErrorCount > 0 ? initial.configErrorCount : runtime.diagnosticsCount

        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveRestoreSnapshots() }
        }
    }

    /// Creates every project's surface. Called once the window is up, so the
    /// renderer's display link can be created (creating it before the window
    /// exists fails on macOS and leaves the terminal black).
    func start() {
        guard !didStart else { return }
        didStart = true

        for (projectID, error) in failedProjects {
            terminalStatus[projectID] = .failed(error)
        }

        for project in store.projects {
            if store.folderIsMissing(project) { terminalStatus[project.id] = .missingFolder }
            createSurface(for: project)
        }
        applySelection()

        if presentPickerOnStart {
            DispatchQueue.main.async { [weak self] in self?.presentPicker() }
        }
        if let duplicate = duplicateOnStart {
            DispatchQueue.main.async { [weak self] in self?.duplicateAlert = duplicate }
        }
    }

    deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
    }

    // MARK: - Surfaces

    private func createSurface(for project: Project) {
        if case .failed = terminalStatus[project.id] { return }
        guard terminalStatus[project.id] != .missingFolder else { return }
        guard runtime.readiness == .ready else {
            terminalStatus[project.id] = .failed("")
            return
        }

        let surfaceView = TerminalSurface(projectID: project.id, delegate: self)
        let command = commands[project.id]
        let surface = runtime.newSurface(
            view: surfaceView,
            workingDirectory: project.folderPath,
            command: command)
        guard let surface else {
            terminalStatus[project.id] = .failed("")
            return
        }
        surfaceView.ghosttySurface = surface
        surfaces[project.id] = surfaceView
        terminalStatus[project.id] = .running
    }

    private func freeSurface(for projectID: UUID) {
        guard let surfaceView = surfaces.removeValue(forKey: projectID) else { return }
        if let surface = surfaceView.ghosttySurface {
            ghostty_surface_free(surface)
        }
        surfaceView.ghosttySurface = nil
    }

    /// Sets occlusion and focus on every surface to match the selection.
    private func applySelection() {
        let selectedID = store.selectedProjectID
        for (projectID, surfaceView) in surfaces {
            let selected = projectID == selectedID
            surfaceView.setVisible(selected)
            surfaceView.setFocused(selected)
        }
    }

    // MARK: - Selection

    func select(projectID: UUID) {
        store.selectedProjectID = projectID
        applySelection()
        persist()
    }

    // MARK: - S2 / adding a project

    func newProject() {
        presentPicker()
    }

    private func presentPicker() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.message = L10n.pickerMessage
        panel.prompt = L10n.pickerAdd
        panel.directoryURL = URL(fileURLWithPath: NSString(string: "~/Projects").expandingTildeInPath)

        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self?.addProject(folderPath: url.path)
            }
        }
    }

    func addProject(folderPath: String) {
        // S7 — warn when the folder is already in another project.
        if let existing = store.project(withFolder: folderPath) {
            duplicateAlert = DuplicateAlert(folder: folderPath, otherProjectID: existing.id)
            return
        }
        let project = store.addProject(folderPath: folderPath)
        createSurface(for: project)
        applySelection()
        persist()
    }

    /// S7 — "Add Anyway" adds the duplicate project regardless.
    func addProjectAnyway() {
        guard let duplicate = duplicateAlert else { return }
        duplicateAlert = nil
        let project = store.addProject(folderPath: duplicate.folder)
        createSurface(for: project)
        applySelection()
        persist()
    }

    func cancelDuplicate() {
        duplicateAlert = nil
    }

    // MARK: - S14 / removing a project

    func removeProject(id: UUID) {
        freeSurface(for: id)
        terminalStatus.removeValue(forKey: id)
        store.removeProject(id: id)
        applySelection()
        persist()
    }

    // MARK: - S9 / restart shell

    func restartShell(projectID: UUID) {
        guard let project = store.projects.first(where: { $0.id == projectID }) else { return }
        freeSurface(for: projectID)
        terminalStatus[projectID] = .running
        createSurface(for: project)
        applySelection()
    }

    // MARK: - S11 / locate folder

    func locateFolder(projectID: UUID) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = L10n.pickerMessage
        panel.prompt = L10n.pickerAdd

        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self?.relocate(projectID: projectID, to: url.path)
            }
        }
    }

    private func relocate(projectID: UUID, to path: String) {
        guard let index = store.projects.firstIndex(where: { $0.id == projectID }) else { return }
        store.projects[index].folderPath = path
        terminalStatus[projectID] = .running
        createSurface(for: store.projects[index])
        applySelection()
        persist()
    }

    // MARK: - GhosttyRuntimeDelegate (S9)

    func ghosttyChildExited(projectID: UUID) {
        guard terminalStatus[projectID] == .running else { return }
        terminalStatus[projectID] = .exited
    }

    // MARK: - Restore (S10)

    func restoreSnapshot(for projectID: UUID) -> RestoreSnapshot? {
        restore[projectID]
    }

    private func saveRestoreSnapshots() {
        var snapshots: [UUID: RestoreSnapshot] = [:]
        for (projectID, surfaceView) in surfaces {
            guard let text = surfaceView.readViewportText(), !text.isEmpty else { continue }
            snapshots[projectID] = RestoreSnapshot(text: text, quitTime: Date())
        }
        try? ProjectPersistence.saveRestore(snapshots)
    }

    // MARK: - Persistence

    func persist() {
        try? ProjectPersistence.saveStore(store)
    }

    // MARK: - Edit actions (Copy / Paste / Select All)

    func performEditAction(_ action: String) {
        guard let id = store.selectedProjectID,
              let surfaceView = surfaces[id],
              let surface = surfaceView.ghosttySurface else { return }
        let length = UInt(action.lengthOfBytes(using: .utf8))
        action.withCString { cString in
            _ = ghostty_surface_binding_action(surface, cString, length)
        }
    }

    // MARK: - S12 / open configuration

    func openConfiguration() {
        // ghostty_config_open_path returns the path to the user's config file.
        let str = ghostty_config_open_path()
        guard str.len > 0, let ptr = str.ptr else { return }
        let path = String(cString: ptr)
        guard !path.isEmpty else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }
}
