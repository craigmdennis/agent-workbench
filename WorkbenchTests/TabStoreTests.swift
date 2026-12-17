import XCTest

@testable import Workbench

final class TabStoreTests: XCTestCase {

    private func storeWithTabs(_ names: [String]) -> (ProjectStore, UUID) {
        var store = ProjectStore()
        let project = store.addProject(folderPath: "/tmp/alpha")
        store.projects[0].tabs = names.map {
            WorkTab(name: $0, folderPath: "/tmp/\($0)", agent: .terminal, kind: .worktree)
        }
        store.projects[0].selectedTabID = store.projects[0].tabs.last?.id
        return (store, project.id)
    }

    // MARK: - Drag to reorder (issue 3)

    func testMovingATabPutsItAtTheIndex() {
        var (store, _) = storeWithTabs(["a", "b", "c", "d"])
        let ids = store.projects[0].tabs.map(\.id)
        store.moveTab(ids[0], to: 2)
        XCTAssertEqual(store.projects[0].tabs.map(\.name), ["b", "c", "a", "d"])
        store.moveTab(ids[3], to: 0)
        XCTAssertEqual(store.projects[0].tabs.map(\.name), ["d", "b", "c", "a"])
        store.moveTab(ids[3], to: 99)  // past the end: last
        XCTAssertEqual(store.projects[0].tabs.map(\.name), ["b", "c", "a", "d"])
        store.moveTab(UUID(), to: 0)  // a tab in no project changes nothing
        XCTAssertEqual(store.projects[0].tabs.map(\.name), ["b", "c", "a", "d"])
    }

    // MARK: - Tab shortcuts

    private func selected(_ index: Int, of count: Int) -> Project {
        var project = Project(folderPath: "/tmp/alpha", tabs: (1...count).map { WorkTab(name: "t\($0)") })
        project.selectedTabID = project.tabs[index].id
        return project
    }

    func testPreviousAndNextWrapAtTheEnds() {
        XCTAssertEqual(selected(0, of: 3).tab(for: .previous)?.name, "t3")
        XCTAssertEqual(selected(2, of: 3).tab(for: .next)?.name, "t1")
        XCTAssertEqual(selected(1, of: 3).tab(for: .previous)?.name, "t1")
        XCTAssertEqual(selected(1, of: 3).tab(for: .next)?.name, "t3")
        XCTAssertEqual(selected(0, of: 1).tab(for: .next)?.name, "t1")
    }

    func testNumberSelectsThatTabAndPastTheLastSelectsNothing() {
        let project = selected(0, of: 3)
        XCTAssertEqual(project.tab(for: .number(2))?.name, "t2")
        XCTAssertEqual(project.tab(for: .number(3))?.name, "t3")
        XCTAssertNil(project.tab(for: .number(4)))
        XCTAssertNil(project.tab(for: .number(0)))
    }

    func testNineIsTheLastTab() {
        XCTAssertEqual(selected(0, of: 3).tab(for: .shortcut(9))?.name, "t3")
        XCTAssertEqual(selected(0, of: 12).tab(for: .shortcut(9))?.name, "t12")
        XCTAssertEqual(selected(0, of: 12).tab(for: .shortcut(8))?.name, "t8")
        XCTAssertNil(selected(0, of: 3).tab(for: .shortcut(8)))
    }

    func testNewProjectStartsWithOneNewWorkTab() {
        var store = ProjectStore()
        let project = store.addProject(folderPath: "/tmp/alpha")
        XCTAssertEqual(project.tabs.count, 1)
        XCTAssertTrue(project.tabs[0].isNewWork)
        XCTAssertEqual(store.projects[0].selectedTab?.id, store.projects[0].tabs[0].id)
    }

    func testPlusAddsAndSelectsNewWorkTabAtTheEnd() {
        var (store, id) = storeWithTabs(["a", "b"])
        let tab = store.addNewWorkTab(to: id)!
        XCTAssertEqual(store.projects[0].tabs.map(\.id).last, tab.id)
        XCTAssertEqual(store.projects[0].selectedTabID, tab.id)
        XCTAssertEqual(store.projects[0].tabs.count, 3)
    }

    func testClosingSelectedTabSelectsTheOneToItsLeft() {
        var (store, _) = storeWithTabs(["a", "b", "c"])
        let b = store.projects[0].tabs[1].id
        store.selectTab(b, in: store.projects[0].id)
        store.closeTab(b)
        XCTAssertEqual(store.projects[0].tabs.map(\.name), ["a", "c"])
        XCTAssertEqual(store.projects[0].selectedTab?.name, "a")
    }

    func testClosingFirstSelectedTabSelectsTheNewFirst() {
        var (store, _) = storeWithTabs(["a", "b"])
        let a = store.projects[0].tabs[0].id
        store.selectTab(a, in: store.projects[0].id)
        store.closeTab(a)
        XCTAssertEqual(store.projects[0].selectedTab?.name, "b")
    }

    func testClosingAnotherTabKeepsSelection() {
        var (store, _) = storeWithTabs(["a", "b", "c"])
        let selected = store.projects[0].selectedTabID
        store.closeTab(store.projects[0].tabs[0].id)
        XCTAssertEqual(store.projects[0].selectedTabID, selected)
    }

    func testClosingTheLastTabLeavesANewWorkTab() {
        var (store, _) = storeWithTabs(["a"])
        store.closeTab(store.projects[0].tabs[0].id)
        XCTAssertEqual(store.projects[0].tabs.count, 1)
        XCTAssertTrue(store.projects[0].tabs[0].isNewWork)
        XCTAssertEqual(store.projects[0].selectedTabID, store.projects[0].tabs[0].id)
    }

    func testOnlyNewWorkTabCannotClose() {
        var (store, id) = storeWithTabs([])
        store.ensureTabs()
        let newWork = store.projects[0].tabs[0].id
        XCTAssertFalse(store.projects[0].canClose(newWork))
        store.addNewWorkTab(to: id)
        XCTAssertTrue(store.projects[0].canClose(newWork))
    }

    func testLastRunningTabCanClose() {
        let (store, _) = storeWithTabs(["a"])
        XCTAssertTrue(store.projects[0].canClose(store.projects[0].tabs[0].id))
    }

    func testEnsureTabsGivesATabToProjectsWithNone() {
        var store = ProjectStore(projects: [Project(folderPath: "/tmp/a"), Project(folderPath: "/tmp/b")])
        store.ensureTabs()
        XCTAssertEqual(store.projects.map(\.tabs.count), [1, 1])
    }

    func testMainCheckoutWarningFindsOtherTabInMainCheckout() {
        var (store, id) = storeWithTabs(["a"])
        let new = store.addNewWorkTab(to: id)!
        XCTAssertNil(store.mainCheckoutTab(in: id, excluding: new.id))
        store.updateTab(store.projects[0].tabs[0].id) { $0.kind = .mainCheckout }
        XCTAssertEqual(store.mainCheckoutTab(in: id, excluding: new.id)?.name, "a")
        XCTAssertNil(store.mainCheckoutTab(in: id, excluding: store.projects[0].tabs[0].id))
    }

    func testTabsRoundTripThroughJSONInOrderWithSelection() throws {
        var (store, _) = storeWithTabs(["a", "b", "c"])
        store.updateTab(store.projects[0].tabs[1].id) {
            $0.agent = .claude
            $0.branch = "b"
            $0.kind = .mainCheckout
        }
        store.selectTab(store.projects[0].tabs[1].id, in: store.projects[0].id)
        let decoded = try JSONDecoder().decode(ProjectStore.self, from: JSONEncoder().encode(store))
        XCTAssertEqual(decoded, store)
        XCTAssertEqual(decoded.projects[0].tabs.map(\.name), ["a", "b", "c"])
        XCTAssertEqual(decoded.projects[0].selectedTab?.agent, .claude)
    }

    // MARK: - Markdown tabs

    func testMarkdownTabRoundTripsThroughJSON() throws {
        var (store, id) = storeWithTabs(["a"])
        store.openMarkdownTab(file: "/tmp/docs/plan.md", in: id)
        let decoded = try JSONDecoder().decode(ProjectStore.self, from: JSONEncoder().encode(store))
        XCTAssertEqual(decoded, store)
        XCTAssertEqual(decoded.projects[0].selectedTab?.isMarkdown, true)
    }

    func testStoreWithAMarkdownTabDecodesWithoutTheKey() throws {
        // The keys a build before Markdown tabs reads.
        struct OldTab: Decodable {
            let id: UUID
            let name: String
            let folderPath: String?
            let agent: TabAgent
        }
        struct OldProject: Decodable { let tabs: [OldTab] }
        struct OldStore: Decodable { let projects: [OldProject] }
        var store = ProjectStore()
        let id = store.addProject(folderPath: "/tmp/alpha").id
        store.projects[0].tabs = []
        store.openMarkdownTab(file: "/tmp/docs/plan.md", in: id)
        let old = try JSONDecoder().decode(OldStore.self, from: JSONEncoder().encode(store))
        XCTAssertEqual(old.projects[0].tabs.count, 1)
        XCTAssertEqual(old.projects[0].tabs[0].agent, .terminal)
    }

    func testProjectContainingPathPicksTheDeepestFolder() {
        var store = ProjectStore()
        store.addProject(folderPath: "/tmp/a")
        store.addProject(folderPath: "/tmp/a/b")
        XCTAssertEqual(store.project(containingPath: "/tmp/a/b/c.md")?.folderPath, "/tmp/a/b")
        XCTAssertEqual(store.project(containingPath: "/tmp/a/x.md")?.folderPath, "/tmp/a")
        XCTAssertNil(store.project(containingPath: "/tmp/ab/x.md"))
        XCTAssertEqual(store.project(containingPath: "/tmp/a")?.folderPath, "/tmp/a")
    }

    func testOpeningAMarkdownFileAppendsAndSelectsATab() throws {
        var (store, id) = storeWithTabs(["a"])
        let tab = try XCTUnwrap(store.openMarkdownTab(file: "/tmp/docs/plan.md", in: id))
        XCTAssertEqual(store.projects[0].tabs.map(\.name), ["a", "plan.md"])
        XCTAssertEqual(store.projects[0].selectedTabID, tab.id)
        XCTAssertEqual(tab.folderPath, "/tmp/docs")
        XCTAssertEqual(tab.markdownFile, "/tmp/docs/plan.md")
        XCTAssertNil(tab.kind)
        XCTAssertNil(tab.branch)
        XCTAssertNil(store.openMarkdownTab(file: "/tmp/docs/plan.md", in: UUID()))
    }

    func testOpeningTheSameFileTwiceSelectsTheOpenTab() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("md-\(UUID().uuidString)")
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("md-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: folder)
        }
        try Data("# Plan\n".utf8).write(to: folder.appendingPathComponent("plan.md"))
        var (store, id) = storeWithTabs(["a"])
        let first = try XCTUnwrap(store.openMarkdownTab(file: folder.appendingPathComponent("plan.md").path, in: id))
        store.selectTab(store.projects[0].tabs[0].id, in: id)
        let second = store.openMarkdownTab(file: link.appendingPathComponent("plan.md").path, in: id)
        XCTAssertEqual(second?.id, first.id)
        XCTAssertEqual(store.projects[0].tabs.count, 2)
        XCTAssertEqual(store.projects[0].selectedTabID, first.id)
    }

    func testSliceOneStoreDecodesWithNoTabs() throws {
        let id = UUID()
        let json =
            #"{"projects":[{"id":"\#(id.uuidString)","folderPath":"/tmp/alpha"}],"selectedProjectID":"\#(id.uuidString)"}"#
        var store = try JSONDecoder().decode(ProjectStore.self, from: Data(json.utf8))
        XCTAssertTrue(store.projects[0].tabs.isEmpty)
        store.ensureTabs()
        XCTAssertEqual(store.projects[0].tabs.count, 1)
    }

    func testPersistenceSavesAndLoadsTabs() throws {
        let (store, _) = storeWithTabs(["a", "b"])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try JSONEncoder().encode(store).write(to: url)
        let loaded = try JSONDecoder().decode(ProjectStore.self, from: Data(contentsOf: url))
        XCTAssertEqual(loaded.projects[0].tabs.count, 2)
    }
}
