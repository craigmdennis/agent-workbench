import XCTest
@testable import Workbench

final class ProjectStoreTests: XCTestCase {

    func testAddProjectAppendsAndSelects() {
        var store = ProjectStore()
        let project = store.addProject(folderPath: "/tmp/alpha")
        XCTAssertEqual(store.projects.count, 1)
        XCTAssertEqual(store.selectedProjectID, project.id)
        XCTAssertEqual(project.name, "alpha")
    }

    func testMovingAProjectPutsItAtTheIndex() {
        var store = ProjectStore()
        let ids = ["a", "b", "c"].map { store.addProject(folderPath: "/tmp/\($0)").id }
        store.moveProject(ids[0], to: 2)
        XCTAssertEqual(store.projects.map(\.name), ["b", "c", "a"])
        store.moveProject(ids[0], to: -5)   // before the start: first
        XCTAssertEqual(store.projects.map(\.name), ["a", "b", "c"])
        store.moveProject(UUID(), to: 0)    // an unknown project changes nothing
        XCTAssertEqual(store.projects.map(\.name), ["a", "b", "c"])
    }

    func testOrderPreservedAcrossAdds() {
        var store = ProjectStore()
        store.addProject(folderPath: "/tmp/alpha")
        store.addProject(folderPath: "/tmp/beta")
        store.addProject(folderPath: "/tmp/gamma")
        XCTAssertEqual(store.projects.map(\.name), ["alpha", "beta", "gamma"])
    }

    func testRemoveSelectedProjectSelectsNext() {
        var store = ProjectStore()
        store.addProject(folderPath: "/tmp/alpha")
        let beta = store.addProject(folderPath: "/tmp/beta")
        store.addProject(folderPath: "/tmp/gamma")
        store.selectedProjectID = beta.id

        XCTAssertTrue(store.removeProject(id: beta.id))
        XCTAssertEqual(store.projects.map(\.name), ["alpha", "gamma"])
        XCTAssertEqual(store.selectedProjectID, store.projects[1].id)
    }

    func testRemoveLastProjectClearsSelection() {
        var store = ProjectStore()
        let only = store.addProject(folderPath: "/tmp/alpha")
        XCTAssertTrue(store.removeProject(id: only.id))
        XCTAssertTrue(store.projects.isEmpty)
        XCTAssertNil(store.selectedProjectID)
    }

    func testRemoveUnknownProjectReturnsFalse() {
        var store = ProjectStore()
        store.addProject(folderPath: "/tmp/alpha")
        XCTAssertFalse(store.removeProject(id: UUID()))
        XCTAssertEqual(store.projects.count, 1)
    }

    func testCodableRoundTrip() throws {
        var store = ProjectStore()
        store.addProject(folderPath: "/tmp/alpha")
        store.addProject(folderPath: "/tmp/beta")
        store.selectedProjectID = store.projects[0].id

        let data = try JSONEncoder().encode(store)
        let decoded = try JSONDecoder().decode(ProjectStore.self, from: data)
        XCTAssertEqual(decoded, store)
    }
}
