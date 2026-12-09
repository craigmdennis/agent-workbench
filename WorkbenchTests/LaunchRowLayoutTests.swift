import XCTest

@testable import Workbench

final class LaunchRowLayoutTests: XCTestCase {

    /// Two buttons on the first line and one on the second: the slot under
    /// the pointer, or the nearest one when the pointer is past every slot.
    func testDropIndexAcrossLines() {
        let slots = [
            CGRect(x: 0, y: 0, width: 80, height: 30),
            CGRect(x: 90, y: 0, width: 100, height: 30),
            CGRect(x: 0, y: 40, width: 120, height: 30),
        ]
        XCTAssertEqual(LaunchRowLayout.dropIndex(pointer: CGPoint(x: 95, y: 10), slots: slots), 1)
        XCTAssertEqual(LaunchRowLayout.dropIndex(pointer: CGPoint(x: 10, y: 50), slots: slots), 2)
        XCTAssertEqual(LaunchRowLayout.dropIndex(pointer: CGPoint(x: 500, y: 10), slots: slots), 1)
        XCTAssertEqual(LaunchRowLayout.dropIndex(pointer: CGPoint(x: 500, y: 60), slots: slots), 2)
        XCTAssertEqual(LaunchRowLayout.dropIndex(pointer: CGPoint(x: 10, y: 10), slots: []), 0)
    }

    func testReordered() {
        XCTAssertEqual(LaunchRowLayout.reordered(["a", "b", "c"], moving: "a", to: 2), ["b", "c", "a"])
        XCTAssertEqual(LaunchRowLayout.reordered(["a", "b", "c"], moving: "c", to: 0), ["c", "a", "b"])
        XCTAssertEqual(LaunchRowLayout.reordered(["a", "b", "c"], moving: "b", to: 1), ["a", "b", "c"])
    }

    /// The Return icon moves to the button that is first on screen, so the
    /// sizes a drag lays out move its width from the first button at the start.
    func testSizesMoveTheReturnIconWidth() {
        let captured = ["a": CGSize(width: 100, height: 30), "b": CGSize(width: 80, height: 30)]
        XCTAssertEqual(
            LaunchRowLayout.sizes(captured, shown: ["b", "a"], firstAtStart: "a", extra: 20),
            [CGSize(width: 100, height: 30), CGSize(width: 80, height: 30)]
        )
        XCTAssertEqual(
            LaunchRowLayout.sizes(captured, shown: ["a", "b"], firstAtStart: "a", extra: 20),
            [CGSize(width: 100, height: 30), CGSize(width: 80, height: 30)]
        )
    }

    /// The row starts a new line when the next button would pass the width.
    func testWrappingRowLines() {
        let sizes = [CGSize(width: 80, height: 30), CGSize(width: 100, height: 30), CGSize(width: 120, height: 30)]
        let frames = WrappingRow.frames(for: sizes, width: 200, spacing: 10)
        XCTAssertEqual(frames.map(\.origin), [CGPoint(x: 0, y: 0), CGPoint(x: 90, y: 0), CGPoint(x: 0, y: 40)])
        // A button wider than the row gets a line of its own.
        XCTAssertEqual(
            WrappingRow.frames(for: [CGSize(width: 300, height: 30)], width: 200, spacing: 10).first?.origin,
            .zero
        )
    }
}
