import Foundation

/// Loads and saves the project store as JSON in Application Support.
enum ProjectPersistence {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Workbench", isDirectory: true)
    }

    static var projectsURL: URL {
        directory.appendingPathComponent("projects.json")
    }

    static func loadStore() -> ProjectStore {
        guard let data = try? Data(contentsOf: projectsURL),
              let store = try? JSONDecoder().decode(ProjectStore.self, from: data) else {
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
