import Foundation
import Testing

@testable import Workbench

/// Rule 12: every relative time names its event, and a future date reads as now.
struct RelativeTimeTests {
    private let yesterday = Date.now.addingTimeInterval(-86_400)
    private let session = ClaudeSession(id: "s", lastRun: Date.now.addingTimeInterval(-86_400), firstPrompt: nil)

    @Test func `A session row names Claude's last run`() {
        let item = ClosedWorkItem(kind: .worktree, name: "a", branch: "a", session: session, lastCommit: .distantPast)
        #expect(item.timeText == "last ran yesterday")
        #expect(item.timeAccessibilityLabel == "Claude last ran yesterday")
    }

    @Test func `A row with no session names its last commit`() {
        let item = ClosedWorkItem(kind: .branch, name: "b", branch: "b", lastCommit: yesterday)
        #expect(item.timeText == "Committed yesterday")
        #expect(item.timeAccessibilityLabel == "Last committed yesterday")
    }

    @Test func `A row with no date shows no time`() {
        let item = ClosedWorkItem(kind: .branch, name: "c", branch: "c")
        #expect(item.timeText == nil)
        #expect(item.timeAccessibilityLabel == nil)
    }

    @Test func `A future date reads as now`() {
        let future = Date.now.addingTimeInterval(3 * 3_600)
        #expect(L10n.committed(future) == L10n.committed(.now))
        #expect(L10n.lastRan(future) == L10n.lastRan(.now))
    }
}
