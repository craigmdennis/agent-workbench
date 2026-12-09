import Foundation
import Testing

@testable import Workbench

/// Decision 46: a project's name in Workbench can differ from its folder's.
struct ProjectRenameTests {

    @Test func `A project shows its folder name until renamed`() {
        var store = ProjectStore()
        let project = store.addProject(folderPath: "/tmp/alpha")
        #expect(project.name == "alpha")

        store.renameProject(id: project.id, to: "  Website  ")
        #expect(store.projects[0].name == "Website")
        #expect(store.projects[0].folderName == "alpha")
    }

    @Test(arguments: ["", "   ", "alpha"])
    func `An empty name or the folder's own name goes back to the folder name`(_ name: String) {
        var store = ProjectStore()
        let project = store.addProject(folderPath: "/tmp/alpha")
        store.renameProject(id: project.id, to: "Website")

        store.renameProject(id: project.id, to: name)
        #expect(store.projects[0].customName == nil)
        #expect(store.projects[0].name == "alpha")
    }

    @Test func `Renaming never touches the folder`() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = parent.appendingPathComponent("alpha")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }

        var store = ProjectStore()
        let project = store.addProject(folderPath: folder.path)
        store.renameProject(id: project.id, to: "Website")

        #expect(store.projects[0].folderPath == folder.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.path) == ["alpha"])
        #expect(store.projects[0].folderExists)
    }

    @Test func `A store saved before renaming keeps the folder names`() throws {
        let id = UUID()
        let json = #"{"projects":[{"id":"\#(id.uuidString)","folderPath":"/tmp/alpha","tabs":[]}]}"#
        let store = try JSONDecoder().decode(ProjectStore.self, from: Data(json.utf8))
        #expect(store.projects[0].customName == nil)
        #expect(store.projects[0].name == "alpha")
    }

    @Test func `The name survives saving`() throws {
        var store = ProjectStore()
        let project = store.addProject(folderPath: "/tmp/alpha")
        store.renameProject(id: project.id, to: "Website")
        let decoded = try JSONDecoder().decode(ProjectStore.self, from: JSONEncoder().encode(store))
        #expect(decoded.projects[0].name == "Website")
    }
}
