import AppKit
import Testing

@testable import Workbench

struct ThemeTests {

    /// Each icon names a symbol this system's SF Symbols has (rule 8).
    @Test(arguments: Theme.Symbol.allCases)
    func `Symbol exists`(_ symbol: Theme.Symbol) {
        #expect(NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: nil) != nil)
    }
}
