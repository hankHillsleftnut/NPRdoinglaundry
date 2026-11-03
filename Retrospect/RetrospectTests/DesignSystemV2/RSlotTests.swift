@testable import Retrospect
import Testing

@MainActor
struct RSlotTests {
    @Test("slot identifiers have exactly one prefix")
    func identifier() {
        #expect(RSlot.identifier("journal.thread") == "slot.journal.thread")
        #expect(RSlot.identifier("slot.journal.thread") == "slot.journal.thread")
    }
}
