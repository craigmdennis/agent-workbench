import Foundation

/// Loads and saves the project store as JSON in Application Support.
enum ProjectPersistence {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        #if DEBUG
        // Workbench Beta, the Debug build, keeps its projects apart from the app in /Applications.
        return base.appendingPathComponent("Workbench Beta", isDirectory: true)
        #else
        return base.appendingPathComponent("Workbench", isDirectory: true)
        #endif
    }

    static var projectsURL: URL {
        directory.appendingPathComponent("projects.json")
    }

    /// The store of the other build: Workbench for Workbench Beta, and the reverse.
    static var otherBuildProjectsURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        #if DEBUG
        return base.appendingPathComponent("Workbench/projects.json")
        #else
        return base.appendingPathComponent("Workbench Beta/projects.json")
        #endif
    }

    /// Every folder a store names: its projects', its tabs' and its stored
    /// Closed work rows'. None when the store cannot be read.
    static func folders(inStoreAt url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url),
            let store = try? JSONDecoder().decode(ProjectStore.self, from: data)
        else { return [] }
        return store.projects.flatMap { project in
            [project.folderPath] + project.tabs.compactMap(\.folderPath) + project.closedTabs.map(\.folderPath)
        }
    }

    static func loadStore() -> ProjectStore {
        guard let data = try? Data(contentsOf: projectsURL),
            let store = try? JSONDecoder().decode(ProjectStore.self, from: data)
        else {
            return ProjectStore()
        }
        return store
    }

    static func saveStore(_ store: ProjectStore) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(store)
        try data.write(to: projectsURL, options: .atomic)
    }
}
