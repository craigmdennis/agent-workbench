import Foundation
import Testing

@testable import Workbench

/// Decision 53: a click on an empty area ends editing.
struct EditingClickTests {
    private let field = NSObject()
    private let otherField = NSObject()

    @Test func `A click outside the field that kept the focus ends the edit`() {
        #expect(EditingClick.endsEditing(editedBefore: field, editedAfter: field, clickInEditRegion: false))
    }

    @Test func `A click inside the field or its region keeps editing`() {
        #expect(!EditingClick.endsEditing(editedBefore: field, editedAfter: field, clickInEditRegion: true))
    }

    @Test func `A click that moved the focus leaves it where it went`() {
        // Another field, or the terminal (no field edits after the click).
        #expect(!EditingClick.endsEditing(editedBefore: field, editedAfter: otherField, clickInEditRegion: false))
        #expect(!EditingClick.endsEditing(editedBefore: field, editedAfter: nil, clickInEditRegion: false))
    }

    @Test func `A field that started editing with the click keeps editing`() {
        #expect(!EditingClick.endsEditing(editedBefore: nil, editedAfter: field, clickInEditRegion: false))
    }
}
