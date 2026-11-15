import Foundation

/// The last visible screen saved at quit (S10).
struct RestoreSnapshot: Codable, Equatable, Sendable {
    var text: String
    var quitTime: Date
}

/// One restored screen, keyed by project id.
struct RestoreRecord: Codable, Equatable, Sendable {
    var projectID: UUID
    var text: String
    var quitTime: Date
}

/// Loads and saves the project store and the restore snapshots as JSON in
/// Application Support.
enum ProjectPersistence {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Workbench", isDirectory: true)
    }

    static var projectsURL: URL {
        directory.appendingPathComponent("projects.json")
    }

    static var restoreURL: URL {
        directory.appendingPathComponent("restore.json")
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

    static func loadRestore() -> [UUID: RestoreSnapshot] {
        guard let data = try? Data(contentsOf: restoreURL),
              let records = try? JSONDecoder().decode([RestoreRecord].self, from: data) else {
            return [:]
        }
        var snapshots: [UUID: RestoreSnapshot] = [:]
        for record in records {
            snapshots[record.projectID] = RestoreSnapshot(text: record.text, quitTime: record.quitTime)
        }
        return snapshots
    }

    static func saveRestore(_ snapshots: [UUID: RestoreSnapshot]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let records = snapshots.map { RestoreRecord(projectID: $0.key, text: $0.value.text, quitTime: $0.value.quitTime) }
        let data = try JSONEncoder().encode(records)
        try data.write(to: restoreURL, options: .atomic)
    }
}
