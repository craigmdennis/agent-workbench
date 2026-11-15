import XCTest
import SwiftUI
@testable import Workbench

final class SymbolsTests: XCTestCase {

    /// Each custom symbol's path parses to a shape that fills its own grid, not a fragment of it.
    func testCustomSymbolsFillTheirGrid() {
        for (shape, grid) in [(Symbols.worktree, 16.0), (Symbols.gitBranch, 16.0), (Symbols.claude, 24.0)] {
            let box = shape.path(in: CGRect(x: 0, y: 0, width: grid, height: grid)).boundingRect
            XCTAssertGreaterThan(box.width, grid * 0.7)
            XCTAssertGreaterThan(box.height, grid * 0.7)
            XCTAssertGreaterThanOrEqual(box.minX, -0.01)
            XCTAssertLessThanOrEqual(box.maxX, grid + 0.01)
            XCTAssertLessThanOrEqual(box.maxY, grid + 0.01)
        }
    }
}
