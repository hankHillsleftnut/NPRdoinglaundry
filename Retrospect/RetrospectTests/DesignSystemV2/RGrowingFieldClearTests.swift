@testable import Retrospect
import Testing

/// F513: a send empties the composer's words from outside, and the field must redraw empty (it is given a
/// fresh identity then). Typing and deleting a character never do that.
@MainActor
struct RGrowingFieldClearTests {
    @Test("a send that empties the draft is an outside clear")
    func sendClears() {
        #expect(RGrowingField.clearedFromOutside(old: "is really, really important", new: ""))
    }

    @Test("deleting the last character, typing, or an empty field is not")
    func typingDoesNot() {
        #expect(!RGrowingField.clearedFromOutside(old: "a", new: ""))
        #expect(!RGrowingField.clearedFromOutside(old: "ab", new: "a"))
        #expect(!RGrowingField.clearedFromOutside(old: "", new: "a"))
        #expect(!RGrowingField.clearedFromOutside(old: "", new: ""))
    }
}
