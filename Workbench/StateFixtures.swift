#if DEBUG
import Foundation

/// Each state in `states.md` opens with `-state <ID>`. The argument is read
/// through `UserDefaults` (macOS parses `-state S3` launch arguments into the
/// `state` key). Debug builds only; the fixtures and the argument are absent
/// from Release.
enum Fixture: String, CaseIterable {
    case s1, s2, s3, s4, s5, s6, s7, s8, s9, s10, s11, s12, s13, s14

    static func fromLaunchArguments() -> Fixture? {
        guard let state = UserDefaults.standard.string(forKey: "state") else { return nil }
        return Fixture(rawValue: state.lowercased())
    }
}

/// Builds the `AppInitialState` for each fixture, using folders created in a
/// dedicated temporary directory (no real data from this Mac).
enum FixtureFactory {

    static let root: URL = {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkbenchFixtures", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    static func makeInitialState(for fixture: Fixture) -> AppInitialState {
        switch fixture {
        case .s1, .s3:
            return AppInitialState(store: ProjectStore())

        case .s2:
            return AppInitialState(store: ProjectStore(), presentPicker: true)

        case .s4:
            return AppInitialState(store: storeWithProjects([makeFolder("alpha")]))

        case .s5:
            return AppInitialState(store: storeWithProjects([
                makeFolder("alpha"), makeFolder("beta"), makeFolder("gamma"),
            ]))

        case .s6:
            let longName = "a-very-long-project-name-that-will-not-fit-" + "in-the-sidebar-row"
            return AppInitialState(store: storeWithProjects([makeFolder(longName)]))

        case .s7:
            let folder = makeFolder("alpha")
            let store = storeWithProjects([folder])
            let alert = DuplicateAlert(folder: folder.path, otherProjectID: store.projects[0].id)
            return AppInitialState(store: store, duplicateToPresent: alert)

        case .s8:
            return AppInitialState(store: storeWithProjects([
                makeFolder("app", in: "Work"),
                makeFolder("app", in: "Other"),
            ]))

        case .s9:
            let folder = makeFolder("alpha")
            let store = storeWithProjects([folder])
            let command = "/bin/bash -lc 'printf \"hello from Workbench\\nsecond line\\n\"'"
            return AppInitialState(store: store, commands: [store.projects[0].id: command])

        case .s10:
            let folder = makeFolder("alpha")
            let store = storeWithProjects([folder])
            let restore: [UUID: RestoreSnapshot] = [
                store.projects[0].id: RestoreSnapshot(
                    text: "last login: Sat Nov 14 22:39:40 on ttys000\n~/Projects/alpha % git status\nOn branch main\nnothing to commit, working tree clean",
                    quitTime: Date()),
            ]
            return AppInitialState(store: store, restore: restore)

        case .s11:
            let missing = root.appendingPathComponent("missing-folder").path
            var store = ProjectStore()
            _ = store.addProject(folderPath: missing)
            return AppInitialState(store: store)

        case .s12:
            return AppInitialState(store: storeWithProjects([makeFolder("alpha")]), configErrorCount: 1)

        case .s13:
            let folder = makeFolder("alpha")
            let store = storeWithProjects([folder])
            return AppInitialState(
                store: store,
                failed: [store.projects[0].id: "ghostty_surface_new failed"])

        case .s14:
            return AppInitialState(store: storeWithProjects([makeFolder("alpha"), makeFolder("beta")]))
        }
    }

    private static func storeWithProjects(_ folders: [URL]) -> ProjectStore {
        var store = ProjectStore()
        for folder in folders {
            _ = store.addProject(folderPath: folder.path)
        }
        return store
    }

    private static func makeFolder(_ name: String, in parent: String = "") -> URL {
        let directory = parent.isEmpty ? root : root.appendingPathComponent(parent, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let folder = directory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
#endif
