import XCTest

@testable import Workbench

final class TabBarLayoutTests: XCTestCase {

    /// The row's width: the edges, the inset, each tab with the space after it, and `plus`.
    private func rowWidth(barWidth: CGFloat, inset: CGFloat, count: Int) -> CGFloat {
        let tab = TabBarLayout.tabWidth(barWidth: barWidth, leadingInset: inset, count: count)
        return 2 * TabBarLayout.edge + inset + CGFloat(count) * (tab + TabBarLayout.spacing) + TabBarLayout.plusWidth
    }

    /// Issue 3: a dragged tab lands one place over per step, past half a step, within the ends.
    func testDropIndexRoundsTheDragToWholeTabs() {
        XCTAssertEqual(TabBarLayout.dropIndex(from: 1, translation: 40, step: 100, count: 4), 1)
        XCTAssertEqual(TabBarLayout.dropIndex(from: 1, translation: 60, step: 100, count: 4), 2)
        XCTAssertEqual(TabBarLayout.dropIndex(from: 1, translation: -60, step: 100, count: 4), 0)
        XCTAssertEqual(TabBarLayout.dropIndex(from: 1, translation: 900, step: 100, count: 4), 3)
        XCTAssertEqual(TabBarLayout.dropIndex(from: 1, translation: -900, step: 100, count: 4), 0)
        XCTAssertEqual(TabBarLayout.dropIndex(from: 1, translation: 60, step: 0, count: 4), 1)
    }

    /// A dragged project row passes a neighbour once past half of that neighbour's height and the gap.
    func testDropIndexForRowsOfDifferentHeights() {
        let heights: [CGFloat] = [30, 50, 30, 30]
        XCTAssertEqual(TabBarLayout.dropIndex(from: 0, translation: 26, heights: heights, gap: 4), 0)
        XCTAssertEqual(TabBarLayout.dropIndex(from: 0, translation: 28, heights: heights, gap: 4), 1)
        XCTAssertEqual(TabBarLayout.dropIndex(from: 0, translation: 72, heights: heights, gap: 4), 2)
        XCTAssertEqual(TabBarLayout.dropIndex(from: 0, translation: 900, heights: heights, gap: 4), 3)
        XCTAssertEqual(TabBarLayout.dropIndex(from: 2, translation: -26, heights: heights, gap: 4), 2)
        XCTAssertEqual(TabBarLayout.dropIndex(from: 2, translation: -28, heights: heights, gap: 4), 1)
        XCTAssertEqual(TabBarLayout.dropIndex(from: 2, translation: -900, heights: heights, gap: 4), 0)
    }

    /// A dragged row near the list's edge scrolls the list toward that edge, faster nearer it.
    func testAutoScrollStepNearTheEdges() {
        func step(_ y: CGFloat) -> CGFloat {
            TabBarLayout.autoScrollStep(pointerY: y, top: 100, bottom: 500, zone: 40, maxStep: 12)
        }
        XCTAssertEqual(step(300), 0)
        XCTAssertEqual(step(140), 0)
        XCTAssertEqual(step(120), -6)
        XCTAssertEqual(step(100), -12)
        XCTAssertEqual(step(20), -12)  // above the list: full speed
        XCTAssertEqual(step(480), 6)
        XCTAssertEqual(step(900), 12)
    }

    /// Issue 3: the tabs between the start and the landing place slide one step toward the gap.
    func testPassedTabsSlideTowardTheGap() {
        let right = (0..<4).map { TabBarLayout.slide(index: $0, from: 0, to: 2, step: 100) }
        XCTAssertEqual(right, [0, -100, -100, 0])
        let left = (0..<4).map { TabBarLayout.slide(index: $0, from: 3, to: 1, step: 100) }
        XCTAssertEqual(left, [0, 100, 100, 0])
    }

    func testFewTabsTakeTheMaximumWidth() {
        XCTAssertEqual(TabBarLayout.tabWidth(barWidth: 1284, leadingInset: 0, count: 3), 200)
    }

    /// Decision 28: many tabs shrink below the old 80 pt minimum and never overflow, so `plus` stays in the bar.
    func testManyTabsShrinkToFitTheBar() {
        for (bar, inset) in [(CGFloat(1284), CGFloat(0)), (1512, 144), (260, 0), (480, 144)] {
            for count in [1, 3, 20, 60] {
                let width = TabBarLayout.tabWidth(barWidth: bar, leadingInset: inset, count: count)
                XCTAssertGreaterThanOrEqual(width, 0)
                XCTAssertLessThanOrEqual(width, TabBarLayout.maxTabWidth)
                XCTAssertLessThanOrEqual(
                    rowWidth(barWidth: bar, inset: inset, count: count),
                    bar + 0.001,
                    "\(count) tabs overflow a \(bar) pt bar"
                )
            }
        }
        XCTAssertLessThan(TabBarLayout.tabWidth(barWidth: 1284, leadingInset: 0, count: 20), 80)
    }

    func testABarTooNarrowForAnyTabGivesZeroWidth() {
        XCTAssertEqual(TabBarLayout.tabWidth(barWidth: 30, leadingInset: 144, count: 5), 0)
    }

    /// Decision 29: while the sidebar slides, the first tab moves one way only and stops after the window controls.
    func testInsetFollowsTheSlideWithoutOvershoot() {
        XCTAssertEqual(TabBarLayout.leadingInset(barMinX: 228), 0)
        XCTAssertEqual(TabBarLayout.leadingInset(barMinX: 100), 23)
        XCTAssertEqual(TabBarLayout.leadingInset(barMinX: 0), 123)
        var previous = CGFloat.infinity
        for barMinX in stride(from: CGFloat(228), through: 0, by: -1) {
            let firstTab = barMinX + TabBarLayout.edge + TabBarLayout.leadingInset(barMinX: barMinX)
            XCTAssertLessThanOrEqual(firstTab, previous)
            XCTAssertGreaterThanOrEqual(firstTab, TabBarLayout.windowControlsWidth + TabBarLayout.edge)
            previous = firstTab
        }
    }
}
