import Foundation

/// A project: one folder with one Ghostty terminal.
struct Project: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var folderPath: String

    init(id: UUID = UUID(), folderPath: String) {
        self.id = id
        self.folderPath = folderPath
    }

    /// The project's name is the folder's name (S4).
    var name: String {
        (folderPath as NSString).lastPathComponent
    }

    /// The folder that contains the project's folder (S8, S11).
    var parentPath: String {
        (folderPath as NSString).deletingLastPathComponent
    }

    /// Whether the folder still exists on disk (S11).
    var folderExists: Bool {
        FileManager.default.fileExists(atPath: folderPath)
    }
}

/// The persisted state: the ordered projects and the selection.
struct ProjectStore: Codable, Equatable, Sendable {
    var projects: [Project] = []
    var selectedProjectID: UUID?

    var selectedProject: Project? {
        projects.first { $0.id == selectedProjectID }
    }

    // MARK: - Adding and removing

    /// Adds a project for `folderPath`, selects it, and returns it.
    @discardableResult
    mutating func addProject(folderPath: String) -> Project {
        let project = Project(folderPath: folderPath)
        projects.append(project)
        selectedProjectID = project.id
        return project
    }

    /// Removes the project with `id`. The next project becomes selected, or
    /// nothing when none remain (S14). The folder stays on disk.
    @discardableResult
    mutating func removeProject(id: UUID) -> Bool {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return false }
        projects.remove(at: index)
        if selectedProjectID == id {
            if projects.isEmpty {
                selectedProjectID = nil
            } else {
                selectedProjectID = projects[min(index, projects.count - 1)].id
            }
        }
        return true
    }

    // MARK: - Validation (S7, S8, S11)

    /// S7 — the project whose folder path equals `path`, if any.
    func project(withFolder path: String) -> Project? {
        projects.first { $0.folderPath == path }
    }

    /// S8 — whether `project` shares its folder name with another project.
    func sharesName(with project: Project) -> Bool {
        projects.contains { $0.id != project.id && $0.name == project.name }
    }

    /// S11 — whether `project`'s folder is missing from disk.
    func folderIsMissing(_ project: Project) -> Bool {
        !project.folderExists
    }
}
